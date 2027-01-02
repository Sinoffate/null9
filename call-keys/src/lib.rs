//! Agrees the keys of a call between the people in it, with MLS through OpenMLS. What
//! it must do, and why, is in `docs/call-keys.md`. The messages are in
//! `docs/call-key-messages.md`.
//!
//! [`rules`] is for the app and the Null9 server alike. [`Device`] and [`Group`] are the
//! app's side, and hold secrets that never leave it. [`Whispering`] and [`Listening`] are
//! the same for a whisper, as in `docs/whisper-keys.md`, and for those who watch a shared
//! screen or terminal. [`direct`] has the rules for conversations, as in `docs/direct-messages.md`, also
//! for both sides.

pub mod codes;
mod device;
pub mod direct;
mod group;
mod pointing;
pub mod rules;
mod whisper;

pub use device::Device;
pub use group::{Commit, Group, Opened, Outcome, Person, Welcome};
pub use pointing::{MAX_POINTING, Pointer, Pointing, Spot};
pub use rules::{Call, Error, Identity, MAX_KEY_PACKAGE, MAX_MESSAGE, read_key_package};
pub use whisper::{Listening, Offer, Whispering};
