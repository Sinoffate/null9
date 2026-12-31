//! Where people do something together: in a call, beside a stream, or both.

use uuid::Uuid;

use crate::{App, auth::Caller};

/// Who takes part: the people in the call of a channel, those who watch a stream, or both.
#[derive(Clone, Copy)]
pub struct Place {
    pub server_id: Uuid,
    pub channel_id: Uuid,
    pub in_call: bool,
    pub stream_id: Option<Uuid>,
}

impl Place {
    /// Whether this device is in the call, or watches or shares the stream, right now.
    pub fn has(&self, app: &App, caller: &Caller) -> bool {
        let device = (caller.user_id, caller.session_id);
        if self.in_call && app.keys.is_in_call(device, self.channel_id) {
            return true;
        }
        let audience = self.stream_id.and_then(|stream_id| app.keys.audience(stream_id));
        audience.is_some_and(|audience| {
            audience.sharer == caller.session_id || audience.viewers.contains(&caller.session_id)
        })
    }

    /// Whether some of the same people would be asked twice at once.
    pub fn meets(&self, other: &Self) -> bool {
        self.in_call && other.in_call && self.channel_id == other.channel_id
            || self.stream_id.is_some() && self.stream_id == other.stream_id
    }
}
