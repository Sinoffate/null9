//! A system whose voices Null9 can't use yet.

use crate::{Failure, Sound, Voice};

pub(crate) fn speak(_text: &str, _voice: &str, _speed: f64) -> Result<Sound, Failure> {
    Err(Failure::NoVoice)
}

pub(crate) fn all() -> Result<Vec<Voice>, Failure> {
    Ok(Vec::new())
}
