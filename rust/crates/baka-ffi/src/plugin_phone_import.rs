//! Temporary, bounded LAN handoff. URLs and tokens must never enter diagnostics.
use super::{BakaEngine, plugin_lifecycle::Lease};
use serde_json::{Value, json};
use std::{
    io::{Read, Write},
    net::{Ipv4Addr, TcpListener, TcpStream},
    sync::{
        Arc, Mutex,
        atomic::{AtomicBool, Ordering},
    },
    thread::{self, JoinHandle},
    time::{Duration, Instant},
};

const LIFE: Duration = Duration::from_secs(300);
const TICK: Duration = Duration::from_millis(50);
const MAX_BODY: usize = 8192;
const PAGE: &str = include_str!("plugin_phone_import.html");

#[derive(Default)]
pub(super) struct Owner {
    session: Option<Session>,
}
struct Session {
    id: String,
    addresses: Vec<(String, String)>,
    shared: Arc<Shared>,
    listener: Option<JoinHandle<()>>,
}
struct Shared {
    token: String,
    hosts: Vec<String>,
    expires: Instant,
    lease: Lease,
    stopped: AtomicBool,
    ended: AtomicBool,
    state: Mutex<State>,
}
#[derive(Default)]
struct State {
    pending: Option<Value>,
    attempts: Vec<Instant>,
}
/// A session-local cancellation handle for download/inspection futures. It
/// retains no engine reference and never revokes unrelated plugin contexts.
#[derive(Clone)]
pub(super) struct Cancellation(Arc<Shared>);
impl Cancellation {
    pub(super) fn is_active(&self) -> bool {
        self.0.live()
    }
    pub(super) async fn cancelled(&self) {
        while self.is_active() {
            tokio::time::sleep(TICK).await;
        }
    }
    /// Call inside the retained workspace lease's publication closure. The
    /// session state lock also serializes stop, so no result can publish after
    /// stop has returned. Never acquire the workspace lease from this closure.
    pub(super) fn publish<T>(
        &self,
        action: impl FnOnce() -> Result<T, String>,
    ) -> Result<T, String> {
        let _state = self.0.state.lock().unwrap_or_else(|p| p.into_inner());
        if !self.0.locally_live() {
            return Err("phone_import_session_closed".into());
        }
        action()
    }
}
pub(super) fn for_request(
    engine: &BakaEngine,
    input: &Value,
) -> Result<Option<Cancellation>, String> {
    input
        .get("phoneSessionId")
        .map(|value| {
            cancellation(
                engine,
                value.as_str().ok_or("phone_import_invalid_session")?,
            )
        })
        .transpose()
}
pub(super) fn cancellation(engine: &BakaEngine, id: &str) -> Result<Cancellation, String> {
    let owner = engine
        .plugin_phone_import
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let session = owner
        .session
        .as_ref()
        .ok_or("phone_import_session_missing")?;
    if session.id != id || !session.shared.live() {
        return Err("phone_import_session_expired".into());
    }
    Ok(Cancellation(session.shared.clone()))
}
impl Shared {
    fn locally_live(&self) -> bool {
        !self.stopped.load(Ordering::Acquire)
            && !self.ended.load(Ordering::Acquire)
            && Instant::now() < self.expires
    }
    fn live(&self) -> bool {
        self.locally_live() && self.lease.publish(|| Ok(())).is_ok()
    }
    fn stop(&self) {
        let mut state = self.state.lock().unwrap_or_else(|p| p.into_inner());
        self.stopped.store(true, Ordering::Release);
        state.pending = None;
    }
}
impl Drop for Session {
    fn drop(&mut self) {
        self.shared.stop();
        if let Some(worker) = self.listener.take() {
            let _ = worker.join();
        }
    }
}
fn random_id() -> Result<String, String> {
    let mut bytes = [0u8; 32];
    getrandom::fill(&mut bytes).map_err(|_| "phone_import_entropy_failed")?;
    Ok(bytes.iter().map(|b| format!("{b:02x}")).collect())
}
fn eligible(name: &str, ip: Ipv4Addr) -> bool {
    let name = name.to_ascii_lowercase();
    ip.is_private()
        && !ip.is_loopback()
        && ![
            "tun",
            "tap",
            "vpn",
            "wg",
            "tailscale",
            "zerotier",
            "rmnet",
            "ccmni",
            "pdp_ip",
            "wwan",
            "cellular",
            "docker",
            "veth",
            "vethernet",
            "virbr",
        ]
        .iter()
        .any(|part| name.contains(part))
}
fn addresses() -> Result<Vec<(String, Ipv4Addr)>, String> {
    let mut found = Vec::new();
    for iface in if_addrs::get_if_addrs().map_err(|_| "phone_import_interfaces_failed")? {
        if !iface.is_oper_up() || iface.is_p2p() {
            continue;
        }
        if let std::net::IpAddr::V4(ip) = iface.ip() {
            if eligible(&iface.name, ip) && !found.iter().any(|(_, old)| *old == ip) {
                found.push((iface.name, ip));
            }
        }
    }
    if found.is_empty() {
        return Err("phone_import_no_private_address".into());
    }
    Ok(found)
}
impl Session {
    fn start(
        lease: Lease,
        addresses: Vec<(String, Ipv4Addr)>,
        lifetime: Duration,
    ) -> Result<Self, String> {
        let token = random_id()?;
        let mut sockets = Vec::new();
        let mut hosts = Vec::new();
        let mut urls = Vec::new();
        let mut port = 0;
        // Bind only discovered LAN addresses, never the wildcard interface.
        // A disconnected secondary interface need not discard a working one.
        for (name, ip) in addresses {
            let Ok(socket) = TcpListener::bind((ip, port)) else {
                continue;
            };
            if socket.set_nonblocking(true).is_err() {
                continue;
            }
            port = socket
                .local_addr()
                .map_err(|_| "phone_import_bind_failed")?
                .port();
            let host = format!("{ip}:{port}");
            urls.push((name, format!("http://{host}/#{token}")));
            hosts.push(host);
            sockets.push(socket);
        }
        if sockets.is_empty() {
            return Err("phone_import_bind_failed".into());
        }
        let shared = Arc::new(Shared {
            token,
            hosts,
            expires: Instant::now() + lifetime,
            lease,
            stopped: AtomicBool::new(false),
            ended: AtomicBool::new(false),
            state: Mutex::default(),
        });
        let id = random_id()?;
        let worker_shared = shared.clone();
        let listener = thread::Builder::new()
            .name("phone-import".into())
            .spawn(move || {
                let mut workers: Vec<JoinHandle<()>> = Vec::new();
                'listen: while worker_shared.live() {
                    let mut index = 0;
                    while index < workers.len() {
                        if workers[index].is_finished() {
                            let _ = workers.swap_remove(index).join();
                        } else {
                            index += 1;
                        }
                    }
                    let mut accepted = false;
                    for socket in &sockets {
                        match socket.accept() {
                            Ok((stream, _)) if workers.len() < 8 => {
                                accepted = true;
                                let shared = worker_shared.clone();
                                // Bounded worker count; sockets poll cancellation every 50 ms.
                                if let Ok(worker) = thread::Builder::new()
                                    .name("phone-request".into())
                                    .spawn(move || serve(stream, shared))
                                {
                                    workers.push(worker);
                                }
                            }
                            Ok(_) => {
                                accepted = true;
                            }
                            Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => {}
                            Err(_) => break 'listen,
                        }
                    }
                    if !accepted {
                        thread::sleep(TICK);
                    }
                }
                worker_shared.ended.store(true, Ordering::Release);
                drop(sockets);
                for worker in workers {
                    let _ = worker.join();
                }
                worker_shared
                    .state
                    .lock()
                    .unwrap_or_else(|p| p.into_inner())
                    .pending = None;
            })
            .map_err(|_| "phone_import_listener_failed")?;
        Ok(Self {
            id,
            addresses: urls,
            shared,
            listener: Some(listener),
        })
    }
    fn snapshot(&self) -> Value {
        let stopped = self.shared.stopped.load(Ordering::Acquire);
        let live = self.shared.locally_live();
        let state = self.shared.state.lock().unwrap_or_else(|p| p.into_inner());
        let pending = if live { state.pending.clone() } else { None };
        let addresses: Vec<_> = if live {
            self.addresses
                .iter()
                .map(|(name, url)| json!({"name":name,"url":url}))
                .collect()
        } else {
            vec![]
        };
        json!({"sessionId":self.id,"addresses":addresses,
            "expiresInSeconds": if live {self.shared.expires.saturating_duration_since(Instant::now()).as_secs()} else {0},
            "state":if stopped {"stopped"} else if !live {"expired"} else if pending.is_some() {"pending"} else {"waiting"},"pending":pending})
    }
}
pub(super) fn command(engine: &BakaEngine, input: &Value) -> Result<Value, String> {
    let op = input["op"]
        .as_str()
        .ok_or("phone_import_invalid_operation")?;
    if !matches!(op, "start" | "stop" | "status" | "reject") {
        return Err("phone_import_invalid_operation".into());
    }
    // Stop remains available after workspace revocation, but can only target its own session.
    let lease = if op == "stop" {
        None
    } else {
        Some(super::plugin_registry_lease(engine, input)?)
    };
    let mut owner = engine
        .plugin_phone_import
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    if op == "start" {
        let lease = lease.unwrap();
        let mut next = Some(Session::start(lease.clone(), addresses()?, LIFE)?);
        // Never join the old listener while holding the lifecycle publication lock.
        let (result, old) = lease.publish(|| {
            let session = next.take().unwrap();
            let result = session.snapshot();
            Ok((result, owner.session.replace(session)))
        })?;
        drop(old);
        return Ok(result);
    }
    let session = owner
        .session
        .as_mut()
        .ok_or("phone_import_session_missing")?;
    if input["sessionId"].as_str() != Some(&session.id) {
        return Err("phone_import_session_mismatch".into());
    }
    if op == "stop" {
        session.shared.stop();
        if let Some(worker) = session.listener.take() {
            let _ = worker.join();
        }
        return Ok(session.snapshot());
    }
    // Check retained generation too; a fresh permit cannot revive an old receiver.
    if !session.shared.live() {
        session.shared.ended.store(true, Ordering::Release);
        return lease.unwrap().publish(|| Ok(session.snapshot()));
    }
    lease.unwrap().publish(|| {
        match op {
            "status" => {}
            "reject" => {
                let mut state = session
                    .shared
                    .state
                    .lock()
                    .unwrap_or_else(|p| p.into_inner());
                if state
                    .pending
                    .as_ref()
                    .and_then(|v| v["submissionId"].as_str())
                    != input["submissionId"].as_str()
                    || input["submissionId"].as_str().is_none()
                {
                    return Err("phone_import_submission_mismatch".into());
                }
                state.pending = None;
            }
            _ => return Err("phone_import_invalid_operation".into()),
        }
        Ok(session.snapshot())
    })
}

trait Connection: Read + Write {
    fn finish_response(&mut self) {}
}
impl Connection for TcpStream {
    fn finish_response(&mut self) {
        // Send FIN before draining bounded unread request bytes. Dropping a socket
        // with unread data can send RST on Windows and discard the HTTP response.
        let _ = self.shutdown(std::net::Shutdown::Write);
        let mut drained = 0;
        let mut buffer = [0; 1024];
        while drained < 16384 {
            match self.read(&mut buffer) {
                Ok(0) | Err(_) => break,
                Ok(count) => drained += count,
            }
        }
    }
}
fn respond(stream: &mut impl Connection, code: u16, body: &str, html: bool) {
    let kind = if html {
        "text/html; charset=utf-8"
    } else {
        "text/plain; charset=utf-8"
    };
    let response = format!(
        "HTTP/1.1 {code} Response\r\nContent-Type: {kind}\r\nContent-Length: {}\r\nConnection: close\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nX-Content-Type-Options: nosniff\r\nContent-Security-Policy: default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; connect-src 'self'; form-action 'self'; frame-ancestors 'none'; base-uri 'none'\r\n\r\n{body}",
        body.len()
    );
    let _ = stream.write_all(response.as_bytes());
    stream.finish_response();
}
fn serve(mut stream: TcpStream, shared: Arc<Shared>) {
    // Accept only the bound destination, including when the client forges Host.
    let Ok(local) = stream.local_addr() else {
        return;
    };
    if !shared
        .hosts
        .iter()
        .any(|allowed| allowed == &local.to_string())
    {
        return;
    }
    // Winsock accept can inherit the listener's nonblocking mode.
    if stream.set_nonblocking(false).is_err() {
        return;
    }
    let _ = stream.set_nodelay(true);
    let _ = stream.set_read_timeout(Some(TICK));
    let _ = stream.set_write_timeout(Some(TICK));
    handle(&mut stream, &shared, local);
}
fn handle(stream: &mut impl Connection, shared: &Shared, local: std::net::SocketAddr) {
    let deadline = Instant::now() + Duration::from_secs(2);
    let mut bytes = Vec::new();
    let header_end = loop {
        if !shared.live() || Instant::now() >= deadline {
            return;
        }
        if let Some(at) = bytes.windows(4).position(|w| w == b"\r\n\r\n") {
            if at + 4 > 8192 {
                respond(stream, 431, "Request too large", false);
                return;
            }
            break at + 4;
        }
        if bytes.len() >= 8192 {
            respond(stream, 431, "Request too large", false);
            return;
        }
        if !read_chunk(stream, &mut bytes) {
            return;
        }
    };
    let Ok(headers) = std::str::from_utf8(&bytes[..header_end]) else {
        return;
    };
    let mut lines = headers.split("\r\n");
    let request = lines.next().unwrap_or("");
    let mut fields = std::collections::HashMap::new();
    for line in lines.filter(|line| !line.is_empty()) {
        let Some((key, value)) = line.split_once(':') else {
            respond(stream, 400, "Invalid request", false);
            return;
        };
        if key.is_empty()
            || !key.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-')
            || value.bytes().any(|b| b.is_ascii_control() && b != b'\t')
        {
            respond(stream, 400, "Invalid request", false);
            return;
        }
        if fields
            .insert(key.to_ascii_lowercase(), value.trim())
            .is_some()
        {
            respond(stream, 400, "Invalid request", false);
            return;
        }
    }
    let host = fields.get("host").copied().unwrap_or("");
    if host != local.to_string() {
        respond(stream, 403, "Denied", false);
        return;
    }
    if request == "GET / HTTP/1.1" {
        respond(stream, 200, PAGE, true);
        return;
    }
    if request != "POST /submit HTTP/1.1" {
        respond(stream, 404, "Not found", false);
        return;
    }
    let limited = {
        let mut state = shared.state.lock().unwrap_or_else(|p| p.into_inner());
        state
            .attempts
            .retain(|at| at.elapsed() < Duration::from_secs(60));
        if state.attempts.len() >= 30 {
            true
        } else {
            state.attempts.push(Instant::now());
            false
        }
    };
    if limited {
        respond(stream, 429, "Please wait", false);
        return;
    }
    if fields.get("origin").copied() != Some(format!("http://{host}").as_str())
        || fields.get("x-baka-token").copied() != Some(shared.token.as_str())
        || fields
            .get("content-type")
            .copied()
            .map(|v| v.split(';').next().unwrap_or("").trim())
            != Some("application/json")
        || fields.contains_key("transfer-encoding")
    {
        respond(stream, 403, "Denied", false);
        return;
    }
    let Some(length) = fields
        .get("content-length")
        .filter(|v| !v.is_empty() && v.bytes().all(|b| b.is_ascii_digit()))
        .and_then(|v| v.parse::<usize>().ok())
    else {
        respond(stream, 400, "Invalid body", false);
        return;
    };
    if length > MAX_BODY {
        respond(stream, 413, "Request too large", false);
        return;
    }
    while bytes.len() < header_end + length {
        if !shared.live() || Instant::now() >= deadline {
            return;
        }
        if !read_chunk(stream, &mut bytes) {
            return;
        }
    }
    let Ok(value) = serde_json::from_slice::<Value>(&bytes[header_end..header_end + length]) else {
        respond(stream, 400, "Invalid link", false);
        return;
    };
    let Some(url) = value["url"].as_str() else {
        respond(stream, 400, "Invalid link", false);
        return;
    };
    let Ok(parsed) = reqwest::Url::parse(url) else {
        respond(stream, 400, "Invalid link", false);
        return;
    };
    let authority = url
        .split_once("://")
        .map(|(_, tail)| tail.split(['/', '?', '#']).next().unwrap_or(""));
    if !matches!(parsed.scheme(), "http" | "https")
        || parsed.host_str().is_none()
        || !parsed.username().is_empty()
        || parsed.password().is_some()
        || url.chars().any(char::is_control)
        || authority.is_none_or(|value| value.contains('@'))
        || url.trim() != url
    {
        respond(stream, 400, "Invalid link", false);
        return;
    }
    let Ok(id) = random_id() else {
        return;
    };
    let result = shared
        .lease
        .publish(|| {
            let mut state = shared.state.lock().unwrap_or_else(|p| p.into_inner());
            if !shared.locally_live() {
                return Ok(410);
            }
            if state.pending.is_some() {
                return Ok(409);
            }
            state.pending = Some(json!({"submissionId":id,"host":parsed.host_str(),"url":url}));
            Ok(200)
        })
        .unwrap_or(410);
    respond(
        stream,
        result,
        if result == 200 { "Sent" } else { "Unavailable" },
        false,
    );
}
fn read_chunk(stream: &mut impl Read, bytes: &mut Vec<u8>) -> bool {
    let mut buffer = [0u8; 1024];
    match stream.read(&mut buffer) {
        Ok(0) => false,
        Ok(n) => {
            bytes.extend_from_slice(&buffer[..n]);
            true
        }
        Err(e) => matches!(
            e.kind(),
            std::io::ErrorKind::WouldBlock
                | std::io::ErrorKind::TimedOut
                | std::io::ErrorKind::Interrupted
        ),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::plugin_lifecycle;
    use std::{ffi::CString, sync::mpsc};

    struct Engine(*mut BakaEngine);
    impl Engine {
        fn new() -> Self {
            let config = CString::new("{}").unwrap();
            let engine = unsafe { crate::baka_engine_new(config.as_ptr()) };
            assert!(!engine.is_null());
            Self(engine)
        }
        fn get(&self) -> &BakaEngine {
            unsafe { &*self.0 }
        }
        fn session(&self, lifetime: Duration) -> String {
            let session = Session::start(
                self.get().plugin_lifecycle.capture().unwrap(),
                vec![("test".into(), Ipv4Addr::LOCALHOST)],
                lifetime,
            )
            .unwrap();
            let id = session.id.clone();
            self.get()
                .plugin_phone_import
                .lock()
                .unwrap()
                .session
                .replace(session);
            id
        }
    }
    impl Drop for Engine {
        fn drop(&mut self) {
            unsafe {
                crate::baka_engine_free(self.0);
            }
        }
    }

    fn fixture(lifetime: Duration) -> (Arc<plugin_lifecycle::Owner>, Session) {
        let owner = Arc::new(plugin_lifecycle::Owner::default());
        let session = Session::start(
            owner.capture().unwrap(),
            vec![("test".into(), Ipv4Addr::new(127, 0, 0, 2))],
            lifetime,
        )
        .unwrap();
        (owner, session)
    }
    fn connect(session: &Session) -> TcpStream {
        let stream = TcpStream::connect(&session.shared.hosts[0]).unwrap();
        stream.set_nodelay(true).unwrap();
        stream
            .set_read_timeout(Some(Duration::from_secs(3)))
            .unwrap();
        stream
    }
    // Malformed HTTP must reach our handler unchanged. Host-side HTTP filters
    // may rewrite framing or reject requests before they reach a real socket.
    struct MemoryConnection {
        input: std::io::Cursor<Vec<u8>>,
        output: Vec<u8>,
    }
    impl Read for MemoryConnection {
        fn read(&mut self, bytes: &mut [u8]) -> std::io::Result<usize> {
            self.input.read(bytes)
        }
    }
    impl Write for MemoryConnection {
        fn write(&mut self, bytes: &[u8]) -> std::io::Result<usize> {
            self.output.write(bytes)
        }
        fn flush(&mut self) -> std::io::Result<()> {
            Ok(())
        }
    }
    impl Connection for MemoryConnection {}
    fn browser_post(session: &Session, body: &str) -> u16 {
        tokio::runtime::Runtime::new().unwrap().block_on(async {
            let client = baka_plugin_host::http_client_builder()
                .no_proxy()
                .timeout(Duration::from_secs(4))
                .build()
                .unwrap();
            let origin = format!("http://{}", session.shared.hosts[0]);
            let response = client
                .post(format!("{origin}/submit"))
                .header("Origin", origin)
                .header("X-Baka-Token", &session.shared.token)
                .header("Content-Type", "application/json")
                .body(body.to_owned())
                .send()
                .await
                .unwrap();
            let status = response.status().as_u16();
            response.bytes().await.unwrap();
            status
        })
    }
    fn request(
        session: &Session,
        method: &str,
        path: &str,
        host: &str,
        origin: Option<&str>,
        token: &str,
        body: &str,
        extra: &str,
    ) -> String {
        let origin = origin
            .map(|s| format!("Origin: {s}\r\n"))
            .unwrap_or_default();
        let input = format!(
            "{method} {path} HTTP/1.1\r\nHost: {host}\r\n{origin}X-Baka-Token: {token}\r\nContent-Type: application/json\r\nContent-Length: {}\r\n{extra}\r\n{body}",
            body.len()
        );
        let mut stream = MemoryConnection {
            input: std::io::Cursor::new(input.into_bytes()),
            output: Vec::new(),
        };
        handle(
            &mut stream,
            &session.shared,
            session.shared.hosts[0].parse().unwrap(),
        );
        String::from_utf8(stream.output).unwrap()
    }

    fn post(session: &Session, body: &str) -> String {
        request(
            session,
            "POST",
            "/submit",
            &session.shared.hosts[0],
            Some(&format!("http://{}", session.shared.hosts[0])),
            &session.shared.token,
            body,
            "",
        )
    }
    fn code(response: &str, expected: u16) {
        assert!(
            response.starts_with(&format!("HTTP/1.1 {expected} ")),
            "expected HTTP {expected}, got {}",
            response.lines().next().unwrap_or("empty response")
        );
    }

    #[test]
    fn plugin_phone_import_address_filter() {
        for name in ["wlan0", "en0", "Ethernet"] {
            assert!(eligible(name, Ipv4Addr::new(192, 168, 1, 2)));
        }
        for name in [
            "tun0",
            "Tailscale",
            "rmnet_data0",
            "pdp_ip0",
            "vEthernet (Default Switch)",
            "WireGuard VPN",
        ] {
            assert!(!eligible(name, Ipv4Addr::new(10, 0, 0, 2)));
        }
        for ip in [
            Ipv4Addr::LOCALHOST,
            Ipv4Addr::new(8, 8, 8, 8),
            Ipv4Addr::new(169, 254, 0, 2),
            Ipv4Addr::UNSPECIFIED,
        ] {
            assert!(!eligible("wlan0", ip));
        }
    }
    #[test]
    fn plugin_phone_import_http_security_and_pending() {
        let (_, session) = fixture(LIFE);
        let host = &session.shared.hosts[0];
        let origin = format!("http://{host}");
        let body = r#"{"url":"https://plugins.example/file?secret=hidden"}"#;
        let page = request(&session, "GET", "/", host, None, "", "", "");
        code(&page, 200);
        assert!(!page.contains(&session.shared.token));
        assert!(!page.contains("Access-Control-Allow-Origin"));
        assert!(page.contains("frame-ancestors 'none'"));
        code(
            &request(&session, "GET", "/?url=secret", host, None, "", "", ""),
            404,
        );
        code(
            &request(
                &session,
                "POST",
                "/submit",
                "evil.example",
                Some(&origin),
                &session.shared.token,
                body,
                "",
            ),
            403,
        );
        code(
            &request(
                &session,
                "POST",
                "/submit",
                host,
                None,
                &session.shared.token,
                body,
                "",
            ),
            403,
        );
        code(
            &request(
                &session,
                "POST",
                "/submit",
                host,
                Some("http://evil.example"),
                &session.shared.token,
                body,
                "",
            ),
            403,
        );
        code(
            &request(
                &session,
                "POST",
                "/submit",
                host,
                Some(&origin),
                "wrong",
                body,
                "",
            ),
            403,
        );
        code(
            &request(
                &session,
                "POST",
                "/submit",
                host,
                Some(&origin),
                &session.shared.token,
                body,
                "Content-Type: text/plain\r\n",
            ),
            400,
        );
        code(
            &request(
                &session,
                "POST",
                "/submit",
                host,
                Some(&origin),
                &session.shared.token,
                body,
                "Transfer-Encoding: chunked\r\n",
            ),
            403,
        );
        code(&post(&session, &"x".repeat(MAX_BODY + 1)), 413);
        for bad in [
            r#"{"url":"file:///tmp/plugin"}"#,
            r#"{"url":"https://user:password@example.org/p"}"#,
            r#"{"url":"https://"}"#,
            "invalid",
        ] {
            code(&post(&session, bad), 400);
        }
        code(&post(&session, body), 200);
        let snapshot = session.snapshot();
        assert_eq!(snapshot["state"], "pending");
        assert_eq!(snapshot["pending"]["host"], "plugins.example");
        assert!(
            snapshot["pending"]["url"]
                .as_str()
                .unwrap()
                .contains("secret=hidden")
        );
        code(
            &post(&session, r#"{"url":"https://second.example/plugin"}"#),
            409,
        );
        assert_eq!(session.snapshot()["pending"], snapshot["pending"]);
        session.shared.state.lock().unwrap().pending = None;
        code(
            &post(&session, r#"{"url":"https://second.example/plugin"}"#),
            200,
        );
    }
    #[test]
    fn plugin_phone_import_real_browser_http_and_pending() {
        let (_, session) = fixture(LIFE);
        let page = tokio::runtime::Runtime::new().unwrap().block_on(async {
            baka_plugin_host::http_client_builder()
                .no_proxy()
                .timeout(Duration::from_secs(4))
                .build()
                .unwrap()
                .get(format!("http://{}/", session.shared.hosts[0]))
                .send()
                .await
                .unwrap()
                .text()
                .await
                .unwrap()
        });
        assert!(page.contains("Send plugin link"));
        assert!(!page.contains(&session.shared.token));
        let body = r#"{"url":"https://example.org/browser-plugin"}"#;
        assert_eq!(browser_post(&session, body), 200);
        assert_eq!(session.snapshot()["pending"]["host"], "example.org");
        assert_eq!(browser_post(&session, body), 409);
    }

    #[test]
    fn plugin_phone_import_rate_limit() {
        let (_, session) = fixture(LIFE);
        for _ in 0..30 {
            code(&post(&session, "bad"), 400);
        }
        code(&post(&session, r#"{"url":"https://example.org/p"}"#), 429);
    }
    #[test]
    fn plugin_phone_import_expiry_and_revoke_close_port() {
        for revoke in [false, true] {
            let (owner, session) = fixture(if revoke {
                LIFE
            } else {
                Duration::from_millis(80)
            });
            let address = session.shared.hosts[0].clone();
            if revoke {
                owner.stop();
            }
            let deadline = Instant::now() + Duration::from_secs(2);
            while !session.shared.ended.load(Ordering::Acquire) {
                assert!(Instant::now() < deadline);
                thread::sleep(TICK);
            }
            assert!(TcpStream::connect(&address).is_err());
            assert_eq!(session.snapshot()["state"], "expired");
        }
    }
    #[test]
    fn plugin_phone_import_slow_clients_do_not_block_accept_or_drop() {
        let (_, session) = fixture(LIFE);
        let mut slow = connect(&session);
        slow.write_all(b"POST /submit HTTP/1.1\r\n").unwrap();
        assert_eq!(
            browser_post(&session, r#"{"url":"https://example.org/p"}"#),
            200
        );
        let address = session.shared.hosts[0].clone();
        let start = Instant::now();
        drop(session);
        assert!(start.elapsed() < Duration::from_secs(1));
        assert!(TcpStream::connect(address).is_err());
        let mut byte = [0];
        assert!(matches!(slow.read(&mut byte), Ok(0) | Err(_)));
    }

    #[test]
    fn plugin_phone_import_header_limit_and_malformed_headers() {
        let (_, session) = fixture(LIFE);
        let host = &session.shared.hosts[0];
        let origin = format!("http://{host}");
        let body = r#"{"url":"https://example.org/plugin"}"#;
        for extra in [
            "Host: duplicate\r\n",
            "Bad Key: value\r\n",
            " Content-Length: 3\r\n",
            "Bad: a\u{7f}b\r\n",
        ] {
            code(
                &request(
                    &session,
                    "POST",
                    "/submit",
                    host,
                    Some(&origin),
                    &session.shared.token,
                    body,
                    extra,
                ),
                400,
            );
        }
        code(
            &request(
                &session,
                "POST",
                "/submit",
                host,
                Some(&origin),
                &session.shared.token,
                body,
                &format!("Padding: {}\r\n", "a".repeat(8192)),
            ),
            431,
        );
        assert_eq!(session.snapshot()["pending"], Value::Null);
    }

    #[test]
    fn plugin_phone_import_cancelled_source_closes_socket_and_keeps_workspace_active() {
        for mode in ["stop", "replace", "revoke", "expire"] {
            let engine = Engine::new();
            let id = engine.session(if mode == "expire" {
                Duration::from_secs(1)
            } else {
                LIFE
            });
            let cancel = cancellation(engine.get(), &id).unwrap();
            let server = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).unwrap();
            server.set_nonblocking(true).unwrap();
            let address = server.local_addr().unwrap();
            let (arrived_tx, arrived_rx) = mpsc::channel();
            let server_worker = thread::spawn(move || {
                let deadline = Instant::now() + Duration::from_secs(5);
                let mut stream = loop {
                    match server.accept() {
                        Ok((stream, _)) => break stream,
                        Err(error) if error.kind() == std::io::ErrorKind::WouldBlock => {
                            assert!(Instant::now() < deadline, "source transfer did not connect");
                            thread::sleep(TICK);
                        }
                        Err(error) => panic!("source fixture accept failed: {error}"),
                    }
                };
                stream.set_nonblocking(false).unwrap();
                stream
                    .set_read_timeout(Some(Duration::from_secs(5)))
                    .unwrap();
                let mut request = Vec::new();
                while !request.windows(4).any(|part| part == b"\r\n\r\n") {
                    let mut chunk = [0; 1024];
                    let count = stream.read(&mut chunk).unwrap();
                    assert!(count > 0, "source request closed before headers");
                    request.extend_from_slice(&chunk[..count]);
                }
                stream
                    .write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 100000\r\n\r\npartial")
                    .unwrap();
                arrived_tx.send(()).unwrap();
                let mut byte = [0];
                let result = stream.read(&mut byte);
                assert!(
                    matches!(result, Ok(0))
                        || result.as_ref().is_err_and(|error| matches!(
                            error.kind(),
                            std::io::ErrorKind::ConnectionReset
                                | std::io::ErrorKind::ConnectionAborted
                        )),
                    "cancellation did not close source socket: {result:?}"
                );
            });
            let address_engine = engine.0 as usize;
            let worker_id = id.clone();
            let (finished_tx, finished_rx) = mpsc::channel();
            let worker = thread::spawn(move || {
                let engine = unsafe { &*(address_engine as *const BakaEngine) };
                let result = crate::plugin_source_request::phone_command(
                    engine,
                    &[
                        json!({"version":1,"url":format!("http://{address}/plugin"),"sessionId":worker_id}),
                    ],
                );
                finished_tx.send(result).unwrap();
            });
            arrived_rx
                .recv_timeout(Duration::from_secs(5))
                .expect("source body-arrival barrier");
            match mode {
                "stop" => {
                    command(engine.get(), &json!({"op":"stop","sessionId":id})).unwrap();
                }
                "replace" => {
                    engine.session(LIFE);
                }
                "revoke" => engine.get().plugin_lifecycle.stop(),
                "expire" => {}
                _ => unreachable!(),
            }
            assert_eq!(
                finished_rx
                    .recv_timeout(Duration::from_secs(3))
                    .unwrap()
                    .unwrap_err(),
                "phone_import_session_closed"
            );
            worker.join().unwrap();
            server_worker.join().unwrap();
            assert!(!cancel.is_active());
            assert!(
                cancel
                    .0
                    .lease
                    .publish(|| cancel.publish(|| Ok(())))
                    .is_err()
            );
            if mode != "revoke" {
                assert!(
                    engine
                        .get()
                        .plugin_lifecycle
                        .capture()
                        .unwrap()
                        .publish(|| Ok(()))
                        .is_ok()
                );
            }
        }
    }

    #[test]
    fn plugin_phone_import_stop_cancels_registry_initialization_without_publication() {
        let engine = Engine::new();
        let id = engine.session(LIFE);
        let source = "// @baka-provider 2\nconsole.log('phone-loading');setTimeout(()=>{},3600000);module.exports={manifest:{apiVersion:2,kind:'provider',id:'test.phone.cancel',sourceId:'fixture.v1',name:'Cancel',author:'Tests',version:'1.0.0',capabilities:['search']},handlers:{search:()=>({items:[],nextCursor:null})}}";
        let request = CString::new(json!({"plugins":[{"id":"test.phone.cancel","enabled":true,"source":source,"variables":{}}],"bindings":[],"activation":{"phoneSessionId":id}}).to_string()).unwrap();
        let engine_address = engine.0 as usize;
        let (finished_tx, finished_rx) = mpsc::channel();
        let worker = thread::spawn(move || {
            let result = unsafe {
                crate::reload_plugins_impl(
                    engine_address as *mut BakaEngine,
                    request.as_ptr(),
                    false,
                )
            };
            finished_tx
                .send(result.map(|ptr| {
                    unsafe { CString::from_raw(ptr) }
                        .to_str()
                        .unwrap()
                        .to_owned()
                }))
                .unwrap();
        });
        let deadline = Instant::now() + Duration::from_secs(5);
        loop {
            if engine
                .get()
                .plugin_lifecycle
                .observed_hosts()
                .iter()
                .any(|host| !host.logs().is_empty())
            {
                break;
            }
            assert!(
                Instant::now() < deadline,
                "plugin initialization never reached its barrier"
            );
            thread::sleep(TICK);
        }
        command(engine.get(), &json!({"op":"stop","sessionId":id})).unwrap();
        assert_eq!(
            finished_rx
                .recv_timeout(Duration::from_secs(3))
                .unwrap()
                .unwrap_err(),
            "phone_import_session_closed"
        );
        worker.join().unwrap();
        assert!(engine.get().hosts.lock().unwrap().is_empty());
        assert!(engine.get().catalog.lock().unwrap().is_empty());
        assert!(
            engine
                .get()
                .plugin_lifecycle
                .capture()
                .unwrap()
                .publish(|| Ok(()))
                .is_ok()
        );
    }

    #[test]
    fn plugin_phone_import_activation_requires_the_exact_preview_manifest() {
        let engine = Engine::new();
        let id = engine.session(LIFE);
        let source = "// @baka-provider 2\nmodule.exports={manifest:{apiVersion:2,kind:'provider',id:'test.phone.preview',sourceId:'fixture.v1',name:env.previewName||'Preview',author:'Tests',version:'1.0.0',capabilities:['search']},handlers:{search:()=>({items:[],nextCursor:null})}}";
        let preview = engine
            .get()
            .rt
            .block_on(baka_plugin_host::PluginHost::inspect_source(
                source,
                json!({}),
            ))
            .unwrap();
        let mut request = json!({"plugins":[{"id":"test.phone.preview","enabled":true,"source":source,"variables":{"previewName":"Changed"}}],"bindings":[],"activation":{"phoneSessionId":id,"phoneManifests":{"test.phone.preview":preview}}});
        let raw = CString::new(request.to_string()).unwrap();
        assert_eq!(
            unsafe { crate::reload_plugins_impl(engine.0, raw.as_ptr(), false) }.unwrap_err(),
            "phone_import_preview_changed"
        );
        assert!(engine.get().hosts.lock().unwrap().is_empty());
        request["plugins"][0]["variables"] = json!({});
        let raw = CString::new(request.to_string()).unwrap();
        let result = unsafe { crate::reload_plugins_impl(engine.0, raw.as_ptr(), false) }.unwrap();
        drop(unsafe { CString::from_raw(result) });
        command(engine.get(), &json!({"op":"stop","sessionId":id})).unwrap();
        assert_eq!(engine.get().catalog.lock().unwrap()[0]["name"], "Preview");
        assert_eq!(engine.get().hosts.lock().unwrap().len(), 1);
    }
}
