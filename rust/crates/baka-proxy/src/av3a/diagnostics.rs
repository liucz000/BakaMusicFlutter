//! Bounded lifecycle events; the API intentionally accepts no source or error text.
use futures_core::Stream;
use futures_util::StreamExt;
use std::{
    sync::{
        Arc,
        atomic::{AtomicU64, Ordering},
    },
    time::Instant,
};

static NEXT_REQUEST: AtomicU64 = AtomicU64::new(1);

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Event {
    Received,
    FirstBody,
    Completed,
    Cancelled,
    Error,
}

impl Event {
    fn label(self) -> &'static str {
        match self {
            Self::Received => "received",
            Self::FirstBody => "first_body",
            Self::Completed => "completed",
            Self::Cancelled => "cancelled",
            Self::Error => "error",
        }
    }
}

pub(super) struct Request {
    id: u64,
    started: Instant,
    start: u64,
    end: u64,
    total: u64,
    channels: usize,
    emitted: u64,
    packets: Arc<AtomicU64>,
    first_body: bool,
    terminal: bool,
    #[cfg(test)]
    events: Arc<std::sync::Mutex<Vec<Event>>>,
}

impl Request {
    pub(super) fn new(start: u64, end: u64, total: u64, channels: usize) -> Self {
        let request = Self {
            id: NEXT_REQUEST.fetch_add(1, Ordering::Relaxed),
            started: Instant::now(),
            start,
            end,
            total,
            channels,
            emitted: 0,
            packets: Arc::new(AtomicU64::new(0)),
            first_body: false,
            terminal: false,
            #[cfg(test)]
            events: Default::default(),
        };
        request.record(Event::Received);
        request
    }

    pub(super) fn packets(&self) -> Arc<AtomicU64> {
        self.packets.clone()
    }

    fn record(&self, event: Event) {
        // Fixed keys, fixed event labels and numeric values only. At most three
        // events per request, independent of the number of PCM chunks/packets.
        let detail = format!(
            "request_id={} event={} start={} end={} total={} channels={} elapsed_ms={} emitted_bytes={} decoded_packets={}",
            self.id,
            event.label(),
            self.start,
            self.end,
            self.total,
            self.channels,
            self.started.elapsed().as_millis(),
            self.emitted,
            self.packets.load(Ordering::Relaxed),
        );
        baka_logging::record(
            "INFO",
            "playback",
            "Av3aPCM",
            "PCM request lifecycle",
            &detail,
        );
        #[cfg(test)]
        self.events.lock().unwrap().push(event);
    }

    pub(super) fn error(&mut self) {
        self.finish(Event::Error);
    }

    fn finish(&mut self, event: Event) {
        if !self.terminal {
            self.terminal = true;
            self.record(event);
        }
    }

    fn emitted(&mut self, count: usize) {
        if count == 0 {
            return;
        }
        self.emitted = self.emitted.saturating_add(count as u64);
        if !self.first_body {
            self.first_body = true;
            self.record(Event::FirstBody);
        }
        if self
            .end
            .checked_sub(self.start)
            .and_then(|n| n.checked_add(1))
            == Some(self.emitted)
        {
            self.finish(Event::Completed);
        }
    }

    /// The stream owns this guard immediately, including before its first poll.
    /// Dropping an unpolled HTTP body therefore records cancellation with no task.
    pub(super) fn body<S>(self, stream: S) -> axum::body::Body
    where
        S: Stream<Item = std::io::Result<axum::body::Bytes>> + Send + 'static,
    {
        let stream = futures_util::stream::unfold(
            (Box::pin(stream), self),
            |(mut stream, mut request)| async move {
                match stream.next().await {
                    Some(chunk) => {
                        match &chunk {
                            Ok(bytes) => request.emitted(bytes.len()),
                            Err(_) => request.error(),
                        }
                        Some((chunk, (stream, request)))
                    }
                    None => {
                        // An early EOF without the advertised bytes is an error.
                        if !request.terminal {
                            request.error();
                        }
                        None
                    }
                }
            },
        );
        axum::body::Body::from_stream(stream)
    }
}

impl Drop for Request {
    fn drop(&mut self) {
        self.finish(Event::Cancelled);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use axum::body::{Bytes, to_bytes};

    #[test]
    fn unpolled_body_is_cancelled() {
        let request = Request::new(80, 83, 100, 2);
        let events = request.events.clone();
        let body = request.body(futures_util::stream::pending());
        drop(body);
        assert_eq!(*events.lock().unwrap(), [Event::Received, Event::Cancelled]);
    }

    #[tokio::test]
    async fn partial_body_drop_is_cancelled_once() {
        let request = Request::new(80, 83, 100, 2);
        let events = request.events.clone();
        let chunks = futures_util::stream::iter([Ok(Bytes::from_static(b"ab"))])
            .chain(futures_util::stream::pending());
        let mut body = request.body(chunks).into_data_stream();
        assert_eq!(
            body.next().await.unwrap().unwrap(),
            Bytes::from_static(b"ab")
        );
        drop(body);
        assert_eq!(
            *events.lock().unwrap(),
            [Event::Received, Event::FirstBody, Event::Cancelled]
        );
    }

    #[tokio::test]
    async fn completed_and_error_bodies_have_one_terminal_event() {
        for failed in [false, true] {
            let request = Request::new(80, 83, 100, 2);
            let events = request.events.clone();
            let packets = request.packets();
            packets.fetch_add(2, Ordering::Relaxed);
            let chunks = if failed {
                vec![
                    Ok(Bytes::from_static(b"ab")),
                    Err(std::io::Error::other("not logged")),
                ]
            } else {
                vec![Ok(Bytes::from_static(b"ab")), Ok(Bytes::from_static(b"cd"))]
            };
            assert_eq!(
                to_bytes(request.body(futures_util::stream::iter(chunks)), 100)
                    .await
                    .is_err(),
                failed
            );
            assert_eq!(
                *events.lock().unwrap(),
                [
                    Event::Received,
                    Event::FirstBody,
                    if failed {
                        Event::Error
                    } else {
                        Event::Completed
                    }
                ]
            );
        }
    }

    #[tokio::test]
    async fn truncated_body_records_error_without_first_body() {
        let request = Request::new(80, 83, 100, 2);
        let events = request.events.clone();
        to_bytes(request.body(futures_util::stream::empty()), 100)
            .await
            .unwrap();
        assert_eq!(*events.lock().unwrap(), [Event::Received, Event::Error]);
    }
}
