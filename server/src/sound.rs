//! How apps send voices in a voice channel. The apps do it: this server only keeps the choice
//! and passes it on.

use serde::{Deserialize, Serialize};

use crate::error::{Result, invalid};

/// What Opus is tuned for. No other codec that LiveKit passes on sounds nearly as good.
#[derive(Clone, Copy, PartialEq, Serialize, Deserialize, sqlx::Type)]
#[serde(rename_all = "snake_case")]
#[sqlx(type_name = "text", rename_all = "snake_case")]
pub enum Mode {
    Voice,
    Music,
}

#[derive(Clone, Copy, PartialEq, Serialize, Deserialize, sqlx::FromRow)]
pub struct Sound {
    #[sqlx(rename = "sound_mode")]
    mode: Mode,
    /// For each person who talks, before encryption and packet headers.
    #[sqlx(rename = "sound_kbps")]
    kbps: i32,
}

impl Default for Sound {
    fn default() -> Self {
        Self { mode: Mode::Voice, kbps: 96 }
    }
}

impl Sound {
    /// Lower sounds poor. Higher brings a packet close to the largest that networks carry.
    const LEAST: i32 = 32;
    const MOST: i32 = 256;

    pub fn check(self) -> Result<Self> {
        if !(Self::LEAST..=Self::MOST).contains(&self.kbps) {
            return invalid(format!("kbps must be from {} to {}.", Self::LEAST, Self::MOST));
        }
        Ok(self)
    }

    pub fn mode(self) -> Mode {
        self.mode
    }

    pub fn kbps(self) -> i32 {
        self.kbps
    }
}
