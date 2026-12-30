//! How codes that people compare are made from a secret of a group, for calls, whispers and
//! conversations. The form is fixed in `docs/decisions/0008-saved-device-key-and-person-code.md`.

use crate::group::Person;

/// What a person code is exported with: the entries of both devices, the smaller one first.
pub fn context(one: &Person, other: &Person) -> Vec<u8> {
    let mut entries = [entry(one), entry(other)];
    entries.sort();
    entries.concat()
}

/// The user id, the session id and the device key, one after the other.
fn entry(person: &Person) -> Vec<u8> {
    let identity = person.identity;
    [identity.user.as_bytes(), identity.session.as_bytes(), person.device_key.as_slice()].concat()
}

/// Makes each group of five digits from five bytes.
pub fn digits<const BYTES: usize, const GROUPS: usize>(secret: &[u8; BYTES]) -> [u32; GROUPS] {
    const { assert!(BYTES == GROUPS * 5) };
    let mut code = [0; GROUPS];
    for (digits, bytes) in code.iter_mut().zip(secret.as_chunks::<5>().0) {
        let number = bytes.iter().fold(0_u64, |number, byte| number << 8 | u64::from(*byte));
        *digits = (number % 100_000) as u32;
    }
    code
}

/// What every version of the app on every system must agree on.
#[cfg(test)]
mod tests {
    use uuid::Uuid;

    use super::*;
    use crate::rules::Identity;

    #[test]
    fn an_entry_is_the_ids_as_raw_bytes_and_then_the_key() {
        let person = Person {
            identity: Identity {
                user: Uuid::from_bytes([1; 16]),
                session: Uuid::from_bytes([2; 16]),
            },
            device_key: vec![3; 32],
        };
        let expected = [vec![1; 16], vec![2; 16], vec![3; 32]].concat();
        assert_eq!(entry(&person), expected);
    }

    #[test]
    fn digits_come_from_five_bytes_with_the_largest_first() {
        let secret = [0, 0, 0, 0, 1, 0, 0, 1, 0, 0, 255, 255, 255, 255, 255];
        // 1, 65,536 and 1,099,511,627,775, of which the last five digits count.
        assert_eq!(digits(&secret), [1, 65_536, 27_775]);
    }
}
