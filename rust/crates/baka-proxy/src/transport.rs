//! Abort failed HTTP connections instead of lingering with an incomplete body.
use axum::{
    body::{Body, Bytes},
    extract::{ConnectInfo, Request, connect_info::Connected},
    middleware::Next,
    response::Response,
    serve::{IncomingStream, Listener},
};
use http_body::{Body as HttpBody, Frame, SizeHint};
use std::{
    io,
    net::SocketAddr,
    pin::Pin,
    sync::{
        Arc,
        atomic::{AtomicBool, Ordering},
    },
    task::{Context, Poll},
    time::Duration,
};
use tokio::{
    io::{AsyncRead, AsyncWrite, ReadBuf},
    net::{TcpListener, TcpStream},
};

pub(super) struct MediaListener(pub TcpListener);

impl Listener for MediaListener {
    type Io = MediaSocket;
    type Addr = SocketAddr;

    async fn accept(&mut self) -> (Self::Io, Self::Addr) {
        let (socket, address) = Listener::accept(&mut self.0).await;
        (
            MediaSocket {
                socket,
                failed: ConnectionFailure::default(),
            },
            address,
        )
    }

    fn local_addr(&self) -> io::Result<Self::Addr> {
        self.0.local_addr()
    }
}

pub(super) struct MediaSocket {
    socket: TcpStream,
    failed: ConnectionFailure,
}

impl Drop for MediaSocket {
    fn drop(&mut self) {
        // A body error makes the declared Content-Length impossible to fulfill.
        // On Windows, dropping a socket with buffered writes may leave the peer
        // waiting. Force an abortive close only for that failed response; normal
        // responses retain their ordinary graceful close and keep-alive behavior.
        if self.failed.0.load(Ordering::Acquire) {
            let _ = socket2::SockRef::from(&self.socket).set_linger(Some(Duration::ZERO));
        }
    }
}

impl AsyncRead for MediaSocket {
    fn poll_read(
        mut self: Pin<&mut Self>,
        cx: &mut Context<'_>,
        buf: &mut ReadBuf<'_>,
    ) -> Poll<io::Result<()>> {
        Pin::new(&mut self.socket).poll_read(cx, buf)
    }
}

impl AsyncWrite for MediaSocket {
    fn poll_write(
        mut self: Pin<&mut Self>,
        cx: &mut Context<'_>,
        buf: &[u8],
    ) -> Poll<io::Result<usize>> {
        Pin::new(&mut self.socket).poll_write(cx, buf)
    }
    fn poll_write_vectored(
        mut self: Pin<&mut Self>,
        cx: &mut Context<'_>,
        bufs: &[io::IoSlice<'_>],
    ) -> Poll<io::Result<usize>> {
        Pin::new(&mut self.socket).poll_write_vectored(cx, bufs)
    }
    fn is_write_vectored(&self) -> bool {
        self.socket.is_write_vectored()
    }
    fn poll_flush(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<io::Result<()>> {
        Pin::new(&mut self.socket).poll_flush(cx)
    }
    fn poll_shutdown(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<io::Result<()>> {
        Pin::new(&mut self.socket).poll_shutdown(cx)
    }
}

#[derive(Clone, Default)]
pub(super) struct ConnectionFailure(Arc<AtomicBool>);

impl Connected<IncomingStream<'_, MediaListener>> for ConnectionFailure {
    fn connect_info(stream: IncomingStream<'_, MediaListener>) -> Self {
        stream.io().failed.clone()
    }
}

pub(super) async fn abort_failed_body(
    ConnectInfo(failed): ConnectInfo<ConnectionFailure>,
    request: Request,
    next: Next,
) -> Response {
    next.run(request).await.map(|inner| {
        // MediaProxy's fixed payloads are already buffered and cannot fail
        // during transport. Only streaming bodies need the failure observer.
        if inner.size_hint().exact().is_some() {
            inner
        } else {
            Body::new(FailureBody { inner, failed })
        }
    })
}

struct FailureBody {
    inner: Body,
    failed: ConnectionFailure,
}

impl HttpBody for FailureBody {
    type Data = Bytes;
    type Error = axum::Error;

    fn poll_frame(
        mut self: Pin<&mut Self>,
        cx: &mut Context<'_>,
    ) -> Poll<Option<Result<Frame<Bytes>, Self::Error>>> {
        let result = Pin::new(&mut self.inner).poll_frame(cx);
        if matches!(result, Poll::Ready(Some(Err(_)))) {
            self.failed.0.store(true, Ordering::Release);
        }
        result
    }

    fn is_end_stream(&self) -> bool {
        self.inner.is_end_stream()
    }

    fn size_hint(&self) -> SizeHint {
        self.inner.size_hint()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use axum::{Router, body::Body, response::Response, routing::get};
    use std::sync::Arc;

    #[tokio::test]
    async fn partial_body_error_aborts_without_a_client_timeout() {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let url = format!("http://{}/", listener.local_addr().unwrap());
        let release = Arc::new(tokio::sync::Semaphore::new(0));
        let gate = release.clone();
        let router = Router::new().route(
            "/",
            get(move || {
                let gate = gate.clone();
                async move {
                    let (sender, mut receiver) = tokio::sync::mpsc::channel(2);
                    let runtime = tokio::runtime::Handle::current();
                    tokio::task::spawn_blocking(move || {
                        if sender
                            .blocking_send(Ok::<_, io::Error>(vec![0u8; 44]))
                            .is_err()
                        {
                            return;
                        }
                        runtime.block_on(gate.acquire()).unwrap().forget();
                        for _ in 0..6 {
                            if sender.blocking_send(Ok(vec![0u8; 32768])).is_err() {
                                return;
                            }
                        }
                        let _ = sender.blocking_send(Err(io::Error::other("truncated fixture")));
                    });
                    Response::builder()
                        .header("content-length", 294956)
                        .body(Body::from_stream(async_stream::stream! {
                            while let Some(chunk) = receiver.recv().await { yield chunk; }
                        }))
                        .unwrap()
                }
            }),
        );
        let task = tokio::spawn(async move {
            axum::serve(
                MediaListener(listener),
                router
                    .layer(axum::middleware::from_fn(abort_failed_body))
                    .into_make_service_with_connect_info::<ConnectionFailure>(),
            )
            .await
            .unwrap();
        });
        let client = baka_plugin_host::http_client_builder()
            .no_proxy()
            .timeout(Duration::from_secs(3))
            .build()
            .unwrap();
        // Repeat on independent connections to exercise producer/consumer races.
        for _ in 0..8 {
            let response = client.get(&url).send().await;
            release.add_permits(1);
            let error = response.unwrap().bytes().await.unwrap_err();
            assert!(
                !error.is_timeout(),
                "body failure must terminate TCP: {error:?}"
            );
        }
        task.abort();
    }

    #[tokio::test]
    async fn completed_responses_deliver_exact_payloads_and_remain_reusable() {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let address = listener.local_addr().unwrap();
        let router = Router::new()
            .route("/", get(|| async { vec![42u8; 200_000] }))
            .route(
                "/stream",
                get(|| async {
                    Response::builder()
                        .header("content-length", 200_000)
                        .body(Body::from_stream(async_stream::stream! {
                            yield Ok::<_, io::Error>(vec![42u8; 100_000]);
                            tokio::task::yield_now().await;
                            yield Ok(vec![42u8; 100_000]);
                        }))
                        .unwrap()
                }),
            );
        let task = tokio::spawn(async move {
            axum::serve(
                MediaListener(listener),
                router
                    .layer(axum::middleware::from_fn(abort_failed_body))
                    .into_make_service_with_connect_info::<ConnectionFailure>(),
            )
            .await
            .unwrap();
        });
        let client = baka_plugin_host::http_client_builder()
            .no_proxy()
            .timeout(Duration::from_secs(3))
            .build()
            .unwrap();
        for path in ["/", "/stream", "/", "/stream"] {
            let response = client
                .get(format!("http://{address}{path}"))
                .send()
                .await
                .unwrap();
            assert_eq!(&response.bytes().await.unwrap()[..], vec![42u8; 200_000]);
        }
        task.abort();
    }
}
