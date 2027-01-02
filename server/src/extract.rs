//! Axum's extractors, but failing with this API's own error format.

use std::time::Duration;

use axum::{
    body::{self, Body, Bytes, HttpBody},
    extract::{FromRequest, FromRequestParts, Request},
    response::{IntoResponse, Response},
};
use serde::{Deserialize, Deserializer, Serialize};

use tokio::time::timeout;

use crate::error::{Error, Result, invalid};

const SLOWEST_UPLOAD: Duration = Duration::from_secs(30);

#[derive(FromRequest)]
#[from_request(via(axum::Json), rejection(Error))]
pub struct Json<T>(pub T);

impl<T: Serialize> IntoResponse for Json<T> {
    fn into_response(self) -> Response {
        axum::Json(self.0).into_response()
    }
}

#[derive(FromRequestParts)]
#[from_request(via(axum::extract::Path), rejection(Error))]
pub struct Path<T>(pub T);

#[derive(FromRequestParts)]
#[from_request(via(axum::extract::Query), rejection(Error))]
pub struct Query<T>(pub T);

/// A larger body than most, for requests that have checks of their own before they read it.
pub struct Upload {
    body: Body,
    largest: usize,
}

impl Upload {
    /// Refuses one that is too large, so that it never gets into memory.
    pub fn new(request: Request, what: &str, largest: usize) -> Result<Self> {
        let body = request.into_body();
        // From `Content-Length`, which the web server then holds the app to.
        if body.size_hint().exact().is_none_or(|size| size > largest as u64) {
            return invalid(format!("A {what} can have at most {largest} bytes."));
        }
        Ok(Self { body, largest })
    }

    pub async fn read(self) -> Result<Bytes> {
        self.read_within(SLOWEST_UPLOAD).await
    }

    pub async fn read_within(self, slowest: Duration) -> Result<Bytes> {
        timeout(slowest, body::to_bytes(self.body, self.largest))
            .await
            .map_err(|_| Error::Invalid("The upload took too long.".into()))?
            .map_err(|_| Error::Invalid("The upload was cut off.".into()))
    }
}

/// For a setting that can be emptied. Tells one that was sent as null from one that was
/// left out, together with `#[serde(default)]`.
pub fn present<'de, T: Deserialize<'de>, D: Deserializer<'de>>(
    d: D,
) -> std::result::Result<Option<Option<T>>, D::Error> {
    Option::deserialize(d).map(Some)
}
