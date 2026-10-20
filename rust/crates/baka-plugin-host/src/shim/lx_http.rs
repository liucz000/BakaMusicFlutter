//! LX callback HTTP contract. Keep validation, form encoding, bounded I/O and
//! transport cancellation in Rust; JS only converts Buffers and callbacks.
use super::cancellation::Cancellations;
use futures_util::future::Abortable;
use reqwest::{
    Method, Url,
    header::{HeaderMap, HeaderName, HeaderValue},
};
use rquickjs::{
    Ctx, Exception,
    function::{Async, Func},
};
use serde::Deserialize;
use serde_json::{Value, json};
use std::{collections::BTreeMap, time::Duration};

const LIMIT: usize = 16 * 1024 * 1024;
const UA: &str = "Mozilla/5.0 BakaMusic LX Compatibility/2.0";

#[derive(Deserialize)]
struct Config {
    url: String,
    method: String,
    headers: BTreeMap<String, Value>,
    body: Option<String>,
    body_hex: Option<String>,
    form: Option<Vec<(String, String)>>,
    form_data: Option<Vec<(String, String)>>,
    timeout_ms: u64,
}

fn parse(config: &str) -> Result<(Config, Url, HeaderMap), String> {
    let config: Config = serde_json::from_str(config).map_err(|e| e.to_string())?;
    let url = Url::parse(&config.url).map_err(|_| "LX request URL is invalid")?;
    if config.url.len() > 8192
        || !matches!(url.scheme(), "http" | "https")
        || url.host_str().is_none()
    {
        return Err("LX request URL is invalid".into());
    }
    if !(3..=12).contains(&config.method.len())
        || !config.method.bytes().all(|b| b.is_ascii_lowercase())
    {
        return Err("LX request method is invalid".into());
    }
    if config.headers.len() > 128 {
        return Err("LX request contains too many headers".into());
    }
    let mut headers = HeaderMap::new();
    headers.insert("user-agent", HeaderValue::from_static(UA));
    for (key, value) in &config.headers {
        if key.is_empty() || key.len() > 256 {
            return Err("LX request header is invalid".into());
        }
        let text = match value {
            Value::String(s) => s.clone(),
            Value::Number(_) | Value::Bool(_) => value.to_string(),
            _ => return Err("LX request header is invalid".into()),
        };
        if text.len() > 32768 || text.contains(['\r', '\n']) {
            return Err("LX request header value is invalid".into());
        }
        let key =
            HeaderName::from_bytes(key.as_bytes()).map_err(|_| "LX request header is invalid")?;
        let value =
            HeaderValue::from_str(&text).map_err(|_| "LX request header value is invalid")?;
        headers.insert(key, value);
    }
    if config.body.as_ref().is_some_and(|v| v.len() > LIMIT)
        || config
            .body_hex
            .as_ref()
            .is_some_and(|v| v.len() > LIMIT * 2)
    {
        return Err("LX request body exceeds 16 MB".into());
    }
    Ok((config, url, headers))
}

#[derive(Clone, Default)]
struct LxHttp {
    network: crate::lx_network::LxNetwork,
    cancellations: Cancellations,
}

impl LxHttp {
    async fn request(&self, config: String) -> Result<Value, String> {
        self.network
            .admit(baka_core::workspace::NetworkCapability::Plugin)?
            .run(self.perform(config))
            .await
    }

    async fn perform(&self, config: String) -> Result<Value, String> {
        let (config, url, mut headers) = parse(&config)?;
        let client = self.network.client()?;
        let timeout = if config.timeout_ms == 0 {
            15000
        } else {
            config.timeout_ms.min(60000)
        };
        let method = Method::from_bytes(config.method.to_uppercase().as_bytes())
            .map_err(|e| e.to_string())?;
        let mut request = client
            .request(method, url)
            .timeout(Duration::from_millis(timeout));
        if let Some(fields) = config.form {
            let mut encoder = reqwest::Url::parse("https://form.invalid").unwrap();
            encoder.query_pairs_mut().extend_pairs(&fields);
            let body = encoder.query().unwrap_or("").as_bytes().to_vec();
            if body.len() > LIMIT {
                return Err("LX request body exceeds 16 MB".into());
            }
            headers
                .entry("content-type")
                .or_insert(HeaderValue::from_static(
                    "application/x-www-form-urlencoded",
                ));
            request = request.body(body);
        } else if let Some(fields) = config.form_data {
            if fields
                .iter()
                .map(|(k, v)| k.len().saturating_mul(3) + v.len() + 512)
                .sum::<usize>()
                > LIMIT
            {
                return Err("LX request body exceeds 16 MB".into());
            }
            let mut form = reqwest::multipart::Form::new();
            for (key, value) in fields {
                form = form.text(key, value);
            }
            // The generated boundary must match the actual body.
            headers.remove("content-type");
            request = request.multipart(form);
        } else if let Some(body) = config.body_hex {
            request = request.body(hex::decode(body).map_err(|e| e.to_string())?);
        } else if let Some(body) = config.body {
            request = request.body(body);
        }
        let diagnostic_start = std::time::Instant::now();
        let mut response = request.headers(headers).send().await.map_err(|e| {
            baka_logging::record("WARN", "network", "LX", "Transport failed", &e.to_string());
            e.to_string()
        })?;
        let status = response.status();
        baka_logging::record(
            if status.as_u16() >= 400 {
                "WARN"
            } else {
                "INFO"
            },
            "network",
            "LX",
            &format!(
                "{} HTTP {} headers received in {} ms",
                config.method,
                status.as_u16(),
                diagnostic_start.elapsed().as_millis()
            ),
            "",
        );
        let mut headers = BTreeMap::<String, String>::new();
        for (name, value) in response.headers() {
            let entry = headers.entry(name.to_string()).or_default();
            if !entry.is_empty() {
                entry.push_str(", ");
            }
            entry.push_str(&String::from_utf8_lossy(value.as_bytes()));
        }
        let mut bytes = Vec::new();
        while let Some(chunk) = response.chunk().await.map_err(|e| e.to_string())? {
            if bytes.len() + chunk.len() > LIMIT {
                return Err("LX response exceeds 16 MB".into());
            }
            bytes.extend_from_slice(&chunk);
        }
        Ok(
            json!({"statusCode":status.as_u16(), "statusMessage":status.canonical_reason().unwrap_or(""),
            "headers":headers, "raw":hex::encode(bytes)}),
        )
    }
}

pub(super) fn install(
    ctx: &Ctx<'_>,
    network: crate::lx_network::LxNetwork,
    scopes: crate::call_scope::CallScopes,
) -> rquickjs::Result<()> {
    let baka: rquickjs::Object = ctx.globals().get("__baka")?;
    let http = LxHttp {
        network,
        ..LxHttp::default()
    };
    baka.set(
        "lx_http_validate",
        Func::from(|ctx: Ctx<'_>, config: String| {
            parse(&config)
                .map(|_| ())
                .map_err(|e| Exception::throw_message(&ctx, &e))
        }),
    )?;
    let cancellations = http.cancellations.clone();
    baka.set(
        "lx_http_cancel",
        Func::from(move |id: u64| cancellations.cancel(id)),
    )?;
    baka.set(
        "lx_http",
        Func::from(Async(move |ctx: Ctx<'_>, id: u64, config: String| {
            let (guard, registration) = http.cancellations.register(id);
            let http = http.clone();
            let task = scopes.start(&ctx, async move {
                let _guard = guard;
                match Abortable::new(http.request(config), registration).await {
                    Ok(Ok(value)) => value.to_string(),
                    Ok(Err(error)) => json!({"error":error}).to_string(),
                    Err(_) => json!({"error":"canceled", "code":"ERR_CANCELED"}).to_string(),
                }
            });
            async move {
                task.await.unwrap_or_else(|error| {
                    json!({"error":error,"code":"ERR_CANCELED"}).to_string()
                })
            }
        })),
    )?;
    Ok(())
}
