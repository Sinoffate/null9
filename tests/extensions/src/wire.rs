//! What goes through the pipes between the app and the locked program.

use std::io::{self, Read, Write};

use crate::{LARGEST_ADD_ON, LARGEST_TEXT, Right, Stop};

/// The first byte from the program. The app sends nothing before it.
pub const LOCKED: u8 = b'L';

pub const DONE: u8 = 0;

/// What the program should do.
#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Task {
    /// Say which rights the add-on asks for. It doesn't run.
    Look,
    Run,
}

pub struct Request {
    pub task: Task,
    pub add_on: Vec<u8>,
    /// Only what the person gave, in the order of [`Right::ALL`].
    pub given: [Option<Vec<u8>>; Right::ALL.len()],
}

impl Request {
    pub fn write(&self, to: &mut impl Write) -> io::Result<()> {
        to.write_all(&[u8::from(self.task == Task::Run)])?;
        write_block(to, &self.add_on)?;
        for text in &self.given {
            to.write_all(&[u8::from(text.is_some())])?;
            write_block(to, text.as_deref().unwrap_or_default())?;
        }
        to.flush()
    }

    pub fn read(from: &mut impl Read) -> io::Result<Self> {
        let task = if read_byte(from)? == 1 { Task::Run } else { Task::Look };
        let add_on = read_block(from, LARGEST_ADD_ON)?;
        let mut given = [const { None }; Right::ALL.len()];
        for text in &mut given {
            let is_given = read_byte(from)? == 1;
            let words = read_block(from, LARGEST_TEXT)?;
            *text = is_given.then_some(words);
        }
        Ok(Self { task, add_on, given })
    }
}

pub fn read_byte(from: &mut impl Read) -> io::Result<u8> {
    let mut byte = [0];
    from.read_exact(&mut byte)?;
    Ok(byte[0])
}

pub fn write_block(to: &mut impl Write, block: &[u8]) -> io::Result<()> {
    let size = u32::try_from(block.len()).map_err(|_| io::ErrorKind::InvalidInput)?;
    to.write_all(&size.to_le_bytes())?;
    to.write_all(block)
}

/// Reads a block, and nothing of it if it says that it is larger than `largest`.
pub fn read_block(from: &mut impl Read, largest: usize) -> io::Result<Vec<u8>> {
    let mut size = [0; 4];
    from.read_exact(&mut size)?;
    let size = u32::from_le_bytes(size) as usize;
    if size > largest {
        return Err(io::ErrorKind::InvalidData.into());
    }
    let mut block = vec![0; size];
    from.read_exact(&mut block)?;
    Ok(block)
}

/// The reasons that the program itself can give, as bytes after [`DONE`].
const REASONS: [Stop; 7] = [
    Stop::NotAnAddOn,
    Stop::AsksForUnknown,
    Stop::AsksForMore,
    Stop::TooLong,
    Stop::TooMuchMemory,
    Stop::Broke,
    Stop::BadAnswer,
];

pub fn to_byte(stop: Stop) -> u8 {
    let place = REASONS.iter().position(|reason| *reason == stop);
    // The others are for the app to find out.
    place.map_or(u8::MAX, |place| place as u8 + 1)
}

pub fn from_byte(byte: u8) -> Stop {
    let place = usize::from(byte).checked_sub(1);
    place.and_then(|place| REASONS.get(place)).copied().unwrap_or(Stop::Ended)
}
