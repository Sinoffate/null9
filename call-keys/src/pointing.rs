//! What the one who shares a screen and the viewer who may point at it say to each other and
//! to everyone who watches. The rules are in "Pointing" in `docs/watch-keys.md`.

use uuid::Uuid;

use crate::rules::{Error, Identity};

/// Largest message about pointing, in bytes, once it is encrypted.
pub const MAX_POINTING: usize = 512;

const VERSION: u8 = 1;
const MAY_POINT: u8 = 1;
const DOT: u8 = 2;

/// Who may point, as the sharer says.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Pointer {
    pub who: Identity,
    /// Not at the moment, because the picture is covered.
    pub rests: bool,
}

/// A place on the picture, as a part of its width and height: 0 is the left or the top, and
/// 65535 the right or the bottom.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Spot {
    pub x: u16,
    pub y: u16,
    /// The ring is larger for a moment. It presses nothing.
    pub pressed: bool,
}

/// What someone in the group of a share said.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Pointing {
    /// The sharer: this viewer may point from now on, and nobody else.
    May(Option<Pointer>),
    /// The viewer who may: the dot is here. Without a spot, they give it back, and the sharer
    /// then lets nobody point.
    Dot(Option<Spot>),
}

impl Pointing {
    /// All dots have one length, so the server can't tell the last one from others.
    pub(crate) fn write(self) -> Vec<u8> {
        match self {
            Self::May(pointer) => {
                let mut text = vec![VERSION, MAY_POINT, 0];
                let (user, session) = match pointer {
                    Some(Pointer { who, rests }) => {
                        text[2] = if rests { 2 } else { 1 };
                        (who.user, who.session)
                    }
                    None => (Uuid::nil(), Uuid::nil()),
                };
                text.extend(user.as_bytes());
                text.extend(session.as_bytes());
                text
            }
            Self::Dot(spot) => {
                let state = spot.map_or(0, |spot| if spot.pressed { 2 } else { 1 });
                let Spot { x, y, .. } = spot.unwrap_or(Spot { x: 0, y: 0, pressed: false });
                let ([a, b], [c, d]) = (x.to_be_bytes(), y.to_be_bytes());
                vec![VERSION, DOT, state, a, b, c, d]
            }
        }
    }

    pub(crate) fn read(text: &[u8]) -> Result<Self, Error> {
        match *text {
            [VERSION, MAY_POINT, 0, ..] if text.len() == 35 => Ok(Self::May(None)),
            [VERSION, MAY_POINT, state @ 1..=2, ref who @ ..] if who.len() == 32 => {
                let id = |bytes: &[u8]| Uuid::from_slice(bytes).map_err(|_| Error::Invalid);
                let who = Identity { user: id(&who[..16])?, session: id(&who[16..])? };
                Ok(Self::May(Some(Pointer { who, rests: state == 2 })))
            }
            [VERSION, DOT, 0, _, _, _, _] => Ok(Self::Dot(None)),
            [VERSION, DOT, state @ 1..=2, a, b, c, d] => Ok(Self::Dot(Some(Spot {
                x: u16::from_be_bytes([a, b]),
                y: u16::from_be_bytes([c, d]),
                pressed: state == 2,
            }))),
            _ => Err(Error::Invalid),
        }
    }
}
