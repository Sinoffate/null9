//! Effects that go wrong in every way we could think of, to see what the guard does then.

use std::thread::sleep;
use std::time::Duration;

use tract_tflite::internal::{TractResult, bail};

use crate::effect::{Effect, Instead, Picture, Turn};
use crate::guard::Change;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum How {
    /// Works all the time.
    Not,
    /// Gives an error, with the clear picture already in its answer.
    Error,
    /// Stops in the middle, with the clear picture already in its answer.
    Panic,
    /// Works, but takes 60 ms for each picture.
    Slow,
}

pub struct Broken {
    pub effect: Effect,
    pub how: How,
    /// How many pictures still work.
    pub after: u32,
}

impl Change for Broken {
    fn change(
        &mut self,
        picture: &Picture,
        turn: Turn,
        instead: Instead,
        changed: &mut [u8],
    ) -> TractResult<()> {
        if self.after > 0 || matches!(self.how, How::Not | How::Slow) {
            if self.after == 0 && self.how == How::Slow {
                sleep(Duration::from_millis(60));
            }
            self.after = self.after.saturating_sub(1);
            return self.effect.run(picture, turn, instead, changed);
        }
        let mut rest = changed;
        for (plane, (width, height)) in
            picture.planes.iter().zip(Picture::sizes(picture.width, picture.height))
        {
            let (part, after) = rest.split_at_mut(width * height);
            for (out, line) in part.chunks_exact_mut(width).zip(plane.dots.chunks(plane.stride)) {
                out.copy_from_slice(&line[..width]);
            }
            rest = after;
        }
        match self.how {
            How::Error => bail!("broken on purpose"),
            _ => panic!("broken on purpose"),
        }
    }
}
