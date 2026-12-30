//! How many cameras may be on in one call. Each one is sent to everyone else in the call, so
//! this spares the connection of whoever runs the server.

use std::{
    collections::{HashMap, HashSet},
    sync::Mutex,
};

use serde::{Deserialize, Serialize};
use uuid::Uuid;

use crate::error::{Result, invalid};

const MOST: i32 = 25;

/// What the owner of a server allows. The app keeps to the height by itself: the media server
/// passes pictures on without being able to see inside them.
#[derive(PartialEq, Serialize, Deserialize, sqlx::FromRow)]
#[serde(deny_unknown_fields)]
pub struct CameraLimits {
    /// For one call. Zero turns cameras off.
    pub max_cameras: i32,
    /// Empty means no limit.
    #[sqlx(rename = "camera_max_height")]
    #[serde(default)]
    pub max_height: Option<i32>,
}

impl CameraLimits {
    pub fn check(&self) -> Result<()> {
        if !(0..=MOST).contains(&self.max_cameras) {
            return invalid(format!("max_cameras must be from 0 to {MOST}."));
        }
        if self.max_height.is_some_and(|height| !(180..=2160).contains(&height)) {
            return invalid("max_height must be from 180 to 2160.");
        }
        Ok(())
    }
}

/// A device in a call, whose owner may use a camera there.
pub struct Holder<'a> {
    pub channel_id: Uuid,
    pub identity: &'a str,
    pub is_on: bool,
    pub max_cameras: i32,
}

/// Whether a device can have a camera on now.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Room {
    /// It is on and stays on, or there is room for it.
    Free,
    /// It is off, and others have taken every place.
    Full,
    /// It is on without a place.
    TooMany,
}

/// Remembers which cameras are on, so that the ones that came first stay on.
#[derive(Default)]
pub struct Cameras {
    /// Empty until the media server has answered once. Every camera found then stays on.
    on: Mutex<Option<HashSet<(Uuid, String)>>>,
}

impl Cameras {
    /// Notes every camera that is on, and says for each device whether there is room. A camera
    /// that is on stays on when the limit goes down.
    pub fn assign(&self, devices: &[Holder]) -> Vec<Room> {
        let mut on = self.on.lock().unwrap_or_else(|e| e.into_inner());
        let key = |device: &Holder| (device.channel_id, device.identity.to_owned());
        let mut now: HashSet<_> = devices
            .iter()
            .filter(|device| device.is_on)
            .map(key)
            .filter(|key| on.as_ref().is_none_or(|before| before.contains(key)))
            .collect();
        let mut taken = HashMap::<Uuid, i32>::new();
        for (channel_id, _) in &now {
            *taken.entry(*channel_id).or_default() += 1;
        }
        for device in devices.iter().filter(|device| device.is_on) {
            let taken = taken.entry(device.channel_id).or_default();
            if *taken < device.max_cameras && now.insert(key(device)) {
                *taken += 1;
            }
        }
        let room = |device: &Holder| {
            if device.is_on {
                if now.contains(&key(device)) { Room::Free } else { Room::TooMany }
            } else if taken.get(&device.channel_id).copied().unwrap_or(0) < device.max_cameras {
                Room::Free
            } else {
                Room::Full
            }
        };
        let rooms = devices.iter().map(room).collect();
        *on = Some(now);
        rooms
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_cameras_that_came_first_stay_on() {
        use Room::*;
        let cameras = Cameras::default();
        let look = |max_cameras, wanted: [bool; 3]| {
            let of = |(identity, is_on)| Holder {
                channel_id: Uuid::nil(),
                identity,
                is_on,
                max_cameras,
            };
            cameras.assign(&["a", "b", "c"].into_iter().zip(wanted).map(of).collect::<Vec<_>>())
        };
        // After a restart of this server, nobody loses theirs.
        assert_eq!(look(1, [false, true, true]), [Full, Free, Free]);
        // Someone who turns one on now is too late, though they come first in the list.
        assert_eq!(look(2, [true, true, true]), [TooMany, Free, Free]);
        assert_eq!(look(2, [false, true, true]), [Full, Free, Free]);
        assert_eq!(look(2, [false, false, true]), [Free, Free, Free]);
        assert_eq!(look(2, [true, false, true]), [Free, Full, Free]);
        // The limit goes down.
        assert_eq!(look(0, [true, false, true]), [Free, Full, Free]);
        assert_eq!(look(0, [true, true, false]), [Free, TooMany, Full]);
        // Another call has places of its own.
        let other = Holder { channel_id: Uuid::max(), identity: "d", is_on: true, max_cameras: 1 };
        assert_eq!(cameras.assign(&[other]), [Free]);
    }
}
