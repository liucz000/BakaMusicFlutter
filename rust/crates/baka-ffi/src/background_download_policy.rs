//! Submission policy for iOS background URLSession. This is a request-shape
//! gate, not a DNS/redirect validator or a promise that a signed URL stays valid.

use reqwest::Url;
use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, HashSet};
use std::ffi::c_char;
use std::net::{IpAddr, Ipv4Addr};

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Request {
    url: String,
    #[serde(default)]
    headers: BTreeMap<String, String>,
}

#[derive(Debug, Serialize)]
struct Decision {
    eligible: bool,
    reason: &'static str,
}

fn foreground(reason: &'static str) -> Decision {
    Decision {
        eligible: false,
        reason,
    }
}

fn local_v4(ip: Ipv4Addr) -> bool {
    let octets = ip.octets();
    ip.is_loopback()
        || ip.is_unspecified()
        || ip.is_private()
        || ip.is_link_local()
        || ip.is_multicast()
        || ip.is_broadcast()
        || octets[0] == 0
        || (octets[0] == 100 && (64..=127).contains(&octets[1]))
}

fn local_host(host: &str) -> bool {
    let host = host.trim_matches(['[', ']']).trim_end_matches('.');
    match host.parse::<IpAddr>() {
        Ok(IpAddr::V4(ip)) => local_v4(ip),
        Ok(IpAddr::V6(ip)) => {
            ip.is_loopback()
                || ip.is_unspecified()
                || ip.is_unique_local()
                || ip.is_unicast_link_local()
                || ip.is_multicast()
                || ip.to_ipv4().is_some_and(local_v4)
        }
        Err(_) => {
            !host.contains('.')
                || host.ends_with(".localhost")
                || host.ends_with(".local")
                || host.ends_with(".home.arpa")
        }
    }
}

fn evaluate(request: Request) -> Decision {
    if request.url.trim() != request.url || request.url.chars().any(char::is_control) {
        return foreground("invalid_url");
    }
    let Ok(url) = Url::parse(&request.url) else {
        return foreground("invalid_url");
    };
    if !matches!(url.scheme(), "http" | "https") {
        return foreground("non_http_source");
    }
    if !url.username().is_empty() || url.password().is_some() {
        return foreground("url_credentials");
    }
    let Some(host) = url.host_str() else {
        return foreground("invalid_url");
    };
    // Url normalizes shortened/hex IPv4 and percent-encoded domain labels.
    if local_host(host) {
        return foreground("local_endpoint");
    }
    if url.scheme() != "https" {
        return foreground("insecure_transport");
    }

    let mut seen = HashSet::new();
    for (name, value) in request.headers {
        let Ok(name) = reqwest::header::HeaderName::from_bytes(name.as_bytes()) else {
            return foreground("invalid_headers");
        };
        if reqwest::header::HeaderValue::from_str(&value).is_err() || !seen.insert(name.clone()) {
            return foreground("invalid_headers");
        }
        // Background sessions follow redirects outside app control. Do not
        // submit credentials, Host/Range overrides or opaque plugin headers.
        match name.as_str() {
            "accept" | "accept-language" | "user-agent" => {}
            "accept-encoding" if value.eq_ignore_ascii_case("identity") => {}
            "referer" => {
                let Ok(referer) = Url::parse(&value) else {
                    return foreground("request_headers");
                };
                if referer.scheme() != "https"
                    || !referer.username().is_empty()
                    || referer.password().is_some()
                    || referer.query().is_some()
                    || referer.fragment().is_some()
                {
                    return foreground("request_headers");
                }
            }
            _ => return foreground("request_headers"),
        }
    }
    Decision {
        eligible: true,
        reason: "direct_https",
    }
}

/// Classify a resolved URL/headers without performing IO or retaining secrets.
/// Returned JSON is owned by the caller and freed with `baka_string_free`.
/// Errors return null and a static, redacted `baka_last_error` message.
///
/// # Safety
/// `input` is a valid NUL-terminated UTF-8 JSON string or null.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn baka_ios_background_download_policy(input: *const c_char) -> *mut c_char {
    let result = std::panic::catch_unwind(|| {
        let text = unsafe { crate::read_str(input, "input") }
            .map_err(|_| "invalid background download request")?;
        if text.len() > 256 * 1024 {
            return Err("background download request too large");
        }
        let request = serde_json::from_str::<Request>(&text)
            .map_err(|_| "invalid background download request")?;
        let output = serde_json::to_string(&evaluate(request))
            .map_err(|_| "background download policy failed")?;
        crate::to_c_string(output).map_err(|_| "background download policy failed")
    });
    match result {
        Ok(Ok(output)) => output,
        Ok(Err(error)) => {
            crate::set_last_error(error.to_owned());
            std::ptr::null_mut()
        }
        Err(_) => {
            crate::set_last_error("background download policy failed".to_owned());
            std::ptr::null_mut()
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn decision(url: &str, headers: &[(&str, &str)]) -> Decision {
        evaluate(Request {
            url: url.into(),
            headers: headers
                .iter()
                .map(|(k, v)| (k.to_string(), v.to_string()))
                .collect(),
        })
    }

    #[test]
    fn direct_https_and_known_media_headers() {
        assert!(decision("https://media.example.test/song?vkey=fixture", &[]).eligible);
        assert!(
            decision(
                "https://media.example.test/song",
                &[
                    ("Referer", "https://www.bilibili.com/"),
                    ("User-Agent", "fixture"),
                    ("Accept", "*/*"),
                    ("Accept-Encoding", "identity"),
                    ("Accept-Language", "zh-CN"),
                ]
            )
            .eligible
        );
    }

    #[test]
    fn local_proxy_and_network_urls_stay_in_process() {
        for host in [
            "127.0.0.1",
            "127.9.8.7",
            "127.1",
            "2130706433",
            "0x7f000001",
            "0.0.0.0",
            "localhost",
            "LOCALHOST.",
            "a.localhost",
            "%6cocalhost",
            "nas.local",
            "nas",
            "nas.home.arpa",
            "10.0.0.1",
            "172.16.0.1",
            "192.168.0.1",
            "169.254.1.1",
            "100.64.0.1",
            "[::1]",
            "[::]",
            "[::ffff:127.0.0.1]",
            "[::ffff:192.168.0.1]",
            "[fc00::1]",
            "[fe80::1]",
            "224.0.0.1",
            "[ff02::1]",
        ] {
            assert_eq!(
                decision(&format!("https://{host}/audio"), &[]).reason,
                "local_endpoint",
                "{host}"
            );
        }
        assert!(decision("https://8.8.8.8/audio", &[]).eligible);
        assert!(decision("https://[2606:4700:4700::1111]/audio", &[]).eligible);
    }

    #[test]
    fn non_https_and_invalid_urls_are_not_submitted() {
        for url in [
            "",
            "not a url",
            "https://",
            " https://media.example.test/",
            "https://media.example.test/\na",
        ] {
            assert_eq!(decision(url, &[]).reason, "invalid_url", "{url}");
        }
        assert_eq!(
            decision("http://media.example.test/audio", &[]).reason,
            "insecure_transport"
        );
        assert_eq!(decision("file:///audio.mp3", &[]).reason, "non_http_source");
    }

    #[test]
    fn credentials_and_unknown_or_managed_headers_stay_in_process() {
        assert_eq!(
            decision("https://user:secret@media.example.test/audio", &[]).reason,
            "url_credentials"
        );
        for name in [
            "Authorization",
            "COOKIE",
            "Proxy-Authorization",
            "X-Api-Key",
            "Range",
            "If-Range",
            "Host",
        ] {
            assert_eq!(
                decision("https://media.example.test/", &[(name, "secret")]).reason,
                "request_headers"
            );
        }
        for value in [
            "https://media.example.test/?token=secret",
            "https://user:secret@media.example.test/",
            "http://media.example.test/",
        ] {
            assert_eq!(
                decision("https://media.example.test/", &[("Referer", value)]).reason,
                "request_headers"
            );
        }
        assert_eq!(
            decision(
                "https://media.example.test/",
                &[("Accept-Encoding", "gzip")]
            )
            .reason,
            "request_headers"
        );
    }

    #[test]
    fn invalid_and_duplicate_headers_are_not_submitted() {
        for headers in [
            vec![("User-Agent", "test\r\nCookie: secret")],
            vec![("Bad Header", "test")],
            vec![("Accept", "a"), ("accept", "b")],
        ] {
            assert_eq!(
                decision("https://media.example.test/", &headers).reason,
                "invalid_headers"
            );
        }
    }

    #[test]
    fn ffi_ownership_and_redacted_errors() {
        let input = std::ffi::CString::new(r#"{"url":"https://media.example.test/song?token=secret","headers":{"Cookie":"private"}}"#).unwrap();
        let output = unsafe { baka_ios_background_download_policy(input.as_ptr()) };
        assert!(!output.is_null());
        let value = unsafe { std::ffi::CStr::from_ptr(output) }
            .to_str()
            .unwrap()
            .to_owned();
        unsafe { crate::baka_string_free(output) };
        assert_eq!(
            serde_json::from_str::<serde_json::Value>(&value).unwrap(),
            serde_json::json!({"eligible":false,"reason":"request_headers"})
        );
        for input in [
            r#"{"url":"https://secret@media.example.test","headers":{"Cookie":123}}"#,
            r#"{"url":"secret","unknown":"private"}"#,
        ] {
            let input = std::ffi::CString::new(input).unwrap();
            assert!(unsafe { baka_ios_background_download_policy(input.as_ptr()) }.is_null());
            let error = crate::baka_last_error();
            assert_eq!(
                unsafe { std::ffi::CStr::from_ptr(error) }.to_str().unwrap(),
                "invalid background download request"
            );
            unsafe { crate::baka_string_free(error) };
        }
        assert!(unsafe { baka_ios_background_download_policy(std::ptr::null()) }.is_null());
        unsafe { crate::baka_string_free(crate::baka_last_error()) };
    }
}
