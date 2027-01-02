use std::fmt;

/// Why something was not done. Names the reason, and never holds contents.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Error {
    /// A key package, a welcome or a change that the rules refuse.
    Rule(null9_call_keys::Error),
    /// The file can't be opened with this key, or is damaged.
    WrongKey,
    /// Another program has the file open.
    InUse,
    /// The file belongs to another account.
    NotYours,
    /// No such conversation in this file, or this device is not in its group.
    NotInConversation,
    /// A server broke a rule here, and its person has not decided to try again.
    NotPrivate,
    /// Entries of the line are still missing. Read them first.
    NotCaughtUp,
    /// The entry with this number is missing. Ask for it again.
    Gap(u64),
    /// An unknown device holds back sending, so no device is added either.
    Held,
    /// Only comparing codes helps here.
    OnlyCodes,
    /// The person has not approved this device, or not the one to add.
    NotApproved,
    TooLarge,
    /// A sealed file was changed or cut short, or this is not its key.
    Damaged,
    /// Made by a later version of the app than this one.
    NewerApp,
    /// The server may have this message already, so it can't be dropped any more.
    OnItsWay,
    /// The file can't be read or written, such as when the disk is full. Nothing changed.
    Storage,
    /// The keys could not be made or used. Nothing changed.
    Internal,
}

impl fmt::Display for Error {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        fmt::Debug::fmt(self, f)
    }
}

impl std::error::Error for Error {}

impl From<null9_call_keys::Error> for Error {
    fn from(error: null9_call_keys::Error) -> Self {
        match error {
            null9_call_keys::Error::Internal => Self::Internal,
            error => Self::Rule(error),
        }
    }
}

impl From<rusqlite::Error> for Error {
    #[track_caller]
    fn from(error: rusqlite::Error) -> Self {
        let code = error.sqlite_error().map(|one| one.extended_code);
        eprintln!("TRIAL sqlite {code:?} at {}", std::panic::Location::caller());
        match error.sqlite_error_code() {
            Some(rusqlite::ErrorCode::DatabaseBusy | rusqlite::ErrorCode::DatabaseLocked) => {
                Self::InUse
            }
            Some(rusqlite::ErrorCode::NotADatabase) => Self::WrongKey,
            _ => Self::Storage,
        }
    }
}

impl From<serde_json::Error> for Error {
    fn from(_: serde_json::Error) -> Self {
        Self::Storage
    }
}

pub type Result<T> = std::result::Result<T, Error>;
