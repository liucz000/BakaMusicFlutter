//! Weak registrations never keep plugin work alive after its last consumer.
use futures_util::future::{BoxFuture, Shared, WeakShared};
use serde_json::Value;
use std::{collections::HashMap, sync::Mutex};

pub(super) type Work = BoxFuture<'static, Result<Value, String>>;

#[derive(Default)]
pub(super) struct Requests(pub(super) Mutex<HashMap<String, WeakShared<Work>>>);

impl Requests {
    pub(super) fn join(
        &self,
        key: String,
        create: impl FnOnce() -> Result<Work, String>,
    ) -> Result<Shared<Work>, String> {
        use futures_util::FutureExt;
        let mut pending = self.0.lock().unwrap_or_else(|p| p.into_inner());
        pending.retain(|_, weak| weak.upgrade().is_some_and(|work| work.peek().is_none()));
        if let Some(work) = pending.get(&key).and_then(WeakShared::upgrade) {
            return Ok(work);
        }
        let work = create()?.shared();
        pending.insert(key, work.downgrade().expect("unpolled shared request"));
        Ok(work)
    }
}
