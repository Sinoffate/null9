//! Files as they are sealed on the device before the server gets them.

use aead_stream::{KeyInit as _, NewStream as _, StreamBE32, StreamPrimitive as _};
use aes_gcm::Aes256Gcm;
use null9_messages::{Error, Opener, Sealer, sealed_size};

const PIECE: usize = 65_536;

fn bytes(size: usize) -> Vec<u8> {
    (0..size).map(|place| (place * 31 + place / 251) as u8).collect()
}

/// Seals in chunks of any size, as they come from a disk.
fn seal(file: &[u8], chunk: usize) -> (Vec<u8>, Vec<u8>) {
    let mut sealer = Sealer::new().unwrap();
    let key = sealer.key().to_vec();
    let mut sealed = vec![];
    for part in file.chunks(chunk) {
        sealed.extend(sealer.push(part).unwrap());
    }
    sealed.extend(sealer.finish().unwrap());
    (key, sealed)
}

fn open(key: &[u8], sealed: &[u8], chunk: usize) -> Result<Vec<u8>, Error> {
    let mut opener = Opener::new(key)?;
    let mut file = vec![];
    for part in sealed.chunks(chunk) {
        file.extend(opener.push(part)?);
    }
    file.extend(opener.finish()?);
    Ok(file)
}

#[test]
fn a_file_of_any_size_comes_back() {
    for size in [0, 1, PIECE - 1, PIECE, PIECE + 1, 3 * PIECE, 3 * PIECE + 7] {
        let file = bytes(size);
        for chunk in [1_000, PIECE, 5 * PIECE] {
            let (key, sealed) = seal(&file, chunk);
            assert_eq!(sealed.len() as u64, sealed_size(size as u64), "{size}");
            assert!(open(&key, &sealed, chunk + 13).unwrap() == file, "{size} {chunk}");
        }
    }
}

#[test]
fn it_is_sealed_as_the_interface_says() {
    let file = bytes(PIECE + 5);
    let (key, sealed) = seal(&file, 4_096);
    assert_eq!(sealed[0], 1);
    let key: [u8; 32] = key.try_into().unwrap();
    let stream = StreamBE32::from_aead(Aes256Gcm::new(&key.into()), &[0; 7].into());
    let (first, last) = sealed[1..].split_at(PIECE + 16);
    assert!(stream.decrypt(0, false, first).unwrap() == file[..PIECE]);
    assert!(stream.decrypt(1, true, last).unwrap() == file[PIECE..]);
}

#[test]
fn every_file_has_its_own_key() {
    let (one, sealed) = seal(b"same", 10);
    let (other, again) = seal(b"same", 10);
    assert!(one.len() == 32 && one != other && sealed != again);
    assert_eq!(open(&other, &sealed, 10).err(), Some(Error::Damaged));
}

#[test]
fn a_changed_or_shortened_file_does_not_open() {
    let file = bytes(3 * PIECE + 7);
    let (key, sealed) = seal(&file, PIECE);
    let piece = PIECE + 16;
    let damaged = |change: &dyn Fn(&mut Vec<u8>)| {
        let mut sealed = sealed.clone();
        change(&mut sealed);
        assert_eq!(open(&key, &sealed, 10_000).err(), Some(Error::Damaged));
    };
    damaged(&|sealed| sealed[0] = 2);
    damaged(&|sealed| sealed[100] ^= 1);
    damaged(&|sealed| *sealed.last_mut().unwrap() ^= 1);
    damaged(&|sealed| sealed.push(0));
    damaged(&|sealed| sealed.truncate(1 + 2 * piece));
    damaged(&|sealed| sealed.truncate(1 + 3 * piece));
    damaged(&|sealed| sealed.truncate(1));
    damaged(&|sealed| sealed.clear());
    damaged(&|sealed| drop(sealed.drain(1..1 + piece)));
    damaged(&|sealed| {
        let (one, other) = sealed[1..1 + 2 * piece].split_at_mut(piece);
        one.swap_with_slice(other);
    });
}

#[test]
fn nothing_comes_out_before_it_was_checked() {
    let (key, mut sealed) = seal(&bytes(2 * PIECE), PIECE);
    sealed[PIECE + 100] ^= 1;
    let mut opener = Opener::new(&key).unwrap();
    // The first piece is right, and the second is not.
    assert!(opener.push(&sealed[..PIECE + 17]).unwrap().is_empty());
    assert_eq!(opener.push(&sealed[PIECE + 17..PIECE + 18]).unwrap().len(), PIECE);
    assert!(opener.push(&sealed[PIECE + 18..]).unwrap().is_empty());
    assert_eq!(opener.finish().err(), Some(Error::Damaged));
}

#[test]
fn after_damage_nothing_more_comes_out() {
    let (key, mut sealed) = seal(&bytes(3 * PIECE), PIECE);
    sealed[5] ^= 1;
    let mut opener = Opener::new(&key).unwrap();
    assert_eq!(opener.push(&sealed).err(), Some(Error::Damaged));
    assert_eq!(opener.push(&[0; 10]).err(), Some(Error::Damaged));
    assert_eq!(opener.finish().err(), Some(Error::Damaged));
    assert_eq!(Opener::new(&[0; 31]).err(), Some(Error::Damaged));
}
