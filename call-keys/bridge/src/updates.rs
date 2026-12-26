//! Checks who signed a release, for the app's updater. It has nothing to do with calls,
//! and is here so that the app has only one Rust library to build and load.
//! See docs/decisions/0006-signed-updates.md.
#![forbid(unsafe_code)]

use minisign_verify::{PublicKey, Signature};

/// Whether one of `public_keys` made `signature` for `list`. The keys and the signature
/// are the text of minisign's own files. Anything that can't be read counts as no.
pub fn is_release_signed(public_keys: Vec<String>, signature: String, list: Vec<u8>) -> bool {
    let Ok(signature) = Signature::decode(&signature) else {
        return false;
    };
    public_keys
        .iter()
        .filter_map(|key| PublicKey::decode(key).ok())
        // False refuses the old kind of signature, which signs the file without hashing it.
        .any(|key| key.verify(&list, &signature, false).is_ok())
}

#[cfg(test)]
mod tests {
    use super::*;

    const LIST: &[u8] = include_bytes!("../testdata/list.json");
    const MAIN: &str = include_str!("../testdata/main.pub");
    const BACKUP: &str = include_str!("../testdata/backup.pub");
    const BY_MAIN: &str = include_str!("../testdata/main.minisig");
    const BY_BACKUP: &str = include_str!("../testdata/backup.minisig");

    fn check(keys: &[&str], signature: &str, list: &[u8]) -> bool {
        let keys = keys.iter().map(|key| key.to_string()).collect();
        is_release_signed(keys, signature.to_owned(), list.to_vec())
    }

    #[test]
    fn accepts_either_key() {
        assert!(check(&[MAIN, BACKUP], BY_MAIN, LIST));
        assert!(check(&[MAIN, BACKUP], BY_BACKUP, LIST));
        assert!(check(&["damaged", BACKUP], BY_BACKUP, LIST));
    }

    #[test]
    fn refuses_other_keys() {
        let stranger = include_str!("../testdata/stranger.minisig");
        assert!(!check(&[MAIN, BACKUP], stranger, LIST));
        assert!(!check(&[MAIN], BY_BACKUP, LIST));
        assert!(!check(&[], BY_MAIN, LIST));
        assert!(!check(&["", "damaged"], BY_MAIN, LIST));
    }

    #[test]
    fn refuses_a_changed_list_or_signature() {
        let mut list = LIST.to_vec();
        list[10] ^= 1;
        assert!(!check(&[MAIN], BY_MAIN, &list));
        assert!(!check(&[MAIN], BY_MAIN, b""));
        assert!(!check(&[MAIN], "", LIST));
        assert!(!check(&[MAIN], &BY_MAIN.replace("timestamp", "timestomp"), LIST));
    }

    #[test]
    fn refuses_the_old_kind_of_signature() {
        assert!(!check(&[MAIN], include_str!("../testdata/old-style.minisig"), LIST));
    }
}
