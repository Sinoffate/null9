//! Lets an app time how fast it can send to this server, before someone shares their screen.
//! The contents are thrown away as they arrive, and nothing about a test is stored.

use std::{
    collections::HashSet,
    sync::{Mutex, MutexGuard},
    time::Duration,
};

use axum::{
    body::HttpBody,
    extract::{Request, State},
    http::StatusCode,
};
use futures_util::StreamExt;
use tokio::time::timeout;
use uuid::Uuid;

use crate::{
    App,
    auth::Caller,
    error::{Error, Result, invalid},
};

/// In bytes. Many web proxies refuse more than this unless told otherwise.
const LARGEST: u32 = 1_000_000;
const LONGEST: Duration = Duration::from_secs(5);
const AT_ONCE: usize = 4;

/// The devices that are running a test at this moment.
#[derive(Default)]
pub struct Running(Mutex<HashSet<Uuid>>);

impl Running {
    fn sessions(&self) -> MutexGuard<'_, HashSet<Uuid>> {
        self.0.lock().unwrap_or_else(|e| e.into_inner())
    }

    fn start(&self, session: Uuid) -> Result<Test<'_>> {
        let mut sessions = self.sessions();
        if sessions.contains(&session) {
            return Err(Error::Conflict("This device is already running an upload test."));
        }
        if sessions.len() >= AT_ONCE {
            return Err(Error::Unavailable("Others are testing their upload. Try again."));
        }
        sessions.insert(session);
        Ok(Test { running: self, session })
    }
}

/// Ends when it is dropped, also when the app disconnects halfway.
struct Test<'a> {
    running: &'a Running,
    session: Uuid,
}

impl Drop for Test<'_> {
    fn drop(&mut self) {
        self.running.sessions().remove(&self.session);
    }
}

pub async fn receive(
    State(app): State<App>,
    caller: Caller,
    request: Request,
) -> Result<StatusCode> {
    let body = request.into_body();
    // From `Content-Length`, which the web server then holds the app to.
    let Some(size) = body.size_hint().exact() else {
        return invalid("An upload test has to say how large it is.");
    };
    let size = u32::try_from(size).ok().filter(|size| *size <= LARGEST);
    let Some(size) = size else {
        return invalid(format!("An upload test can have at most {LARGEST} bytes."));
    };
    let _test = app.upload_tests.start(caller.session_id)?;
    app.limits.upload_test(caller.user_id, size)?;
    let mut parts = body.into_data_stream();
    let all = async {
        while let Some(part) = parts.next().await {
            part.map_err(|_| Error::Invalid("The upload was cut off.".into()))?;
        }
        Ok(StatusCode::NO_CONTENT)
    };
    timeout(LONGEST, all)
        .await
        .unwrap_or_else(|_| invalid("The upload test took too long, so it was stopped."))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_few_devices_test_at_once_and_each_only_once() {
        let running = Running::default();
        let device = Uuid::new_v4();
        let first = running.start(device).unwrap();
        assert!(matches!(running.start(device), Err(Error::Conflict(_))));
        let others: Vec<_> = (1..AT_ONCE).map(|_| running.start(Uuid::new_v4()).unwrap()).collect();
        assert!(matches!(running.start(Uuid::new_v4()), Err(Error::Unavailable(_))));
        drop(first);
        assert!(running.start(device).is_ok());
        drop(others);
        assert!(running.sessions().is_empty());
    }
}
