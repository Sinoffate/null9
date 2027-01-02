//! Changes one picture of a camera: the person stays, and the room is blurred or one color.

use std::ops::Range;

use tract_tflite::internal::{TractResult, ensure};

use crate::model::{Kind, Model};

/// What comes in place of the room.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Instead {
    Blur,
    /// Brightness and the two color parts, as in the picture.
    Color([u8; 3]),
}

/// How far a picture has to be turned to the right to stand upright. Phones send theirs as the
/// sensor lies in the phone.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Turn {
    None,
    Right,
    Half,
    Left,
}

/// One of the three parts of a picture.
#[derive(Clone, Copy)]
pub struct Plane<'a> {
    pub dots: &'a [u8],
    /// How many dots there are from one line to the next.
    pub stride: usize,
}

/// A picture as WebRTC has it: brightness for each dot, and two color parts for every four.
#[derive(Clone, Copy)]
pub struct Picture<'a> {
    pub width: usize,
    pub height: usize,
    pub planes: [Plane<'a>; 3],
}

impl<'a> Picture<'a> {
    /// The size of each of the three parts.
    pub fn sizes(width: usize, height: usize) -> [(usize, usize); 3] {
        let half = (width.div_ceil(2), height.div_ceil(2));
        [(width, height), half, half]
    }

    /// How many dots all three parts have together.
    pub fn length(width: usize, height: usize) -> usize {
        Self::sizes(width, height).iter().map(|(width, height)| width * height).sum()
    }

    /// A picture whose parts follow each other without a gap.
    pub fn packed(width: usize, height: usize, mut dots: &'a [u8]) -> Self {
        let planes = Self::sizes(width, height).map(|(width, height)| {
            let (plane, rest) = dots.split_at(width * height);
            dots = rest;
            Plane { dots: plane, stride: width }
        });
        Self { width, height, planes }
    }

    fn is_whole(&self) -> bool {
        self.width >= 2
            && self.height >= 2
            && Self::sizes(self.width, self.height).iter().zip(&self.planes).all(
                |((width, height), plane)| {
                    plane.stride >= *width
                        && plane.dots.len() >= plane.stride * (height - 1) + width
                },
            )
    }
}

/// The room becomes this many averages from top to bottom, and as many across as fit the shape.
/// Everything finer is gone for good, and can't be computed back as with a usual blur.
const ROWS: usize = 12;
/// Below this, a dot is room. Above [`PERSON`], it is the person. Between them it is mixed.
const ROOM: f32 = 0.5;
const PERSON: f32 = 0.9;
/// An island of the mask that is smaller than this part of the largest one is room as well.
const ISLAND: f32 = 0.2;

pub struct Effect {
    model: Model,
    /// The picture as the model sees it.
    small: Vec<f32>,
    sure: Vec<f32>,
    /// How much of each dot is kept, in the size of the model.
    kept: Vec<f32>,
    islands: Islands,
}

impl Effect {
    pub fn load(kind: Kind) -> TractResult<Self> {
        let (width, height) = kind.size();
        Ok(Self {
            model: Model::load(kind)?,
            small: vec![0.0; width * height * 3],
            sure: vec![0.0; width * height],
            kept: vec![0.0; width * height],
            islands: Islands::default(),
        })
    }

    /// Writes the changed picture to `changed`, whose three parts follow each other without a
    /// gap. After an error, nothing in there may be used.
    pub fn run(
        &mut self,
        picture: &Picture,
        turn: Turn,
        instead: Instead,
        changed: &mut [u8],
    ) -> TractResult<()> {
        self.look(picture, turn)?;
        ensure!(changed.len() == Picture::length(picture.width, picture.height));
        let room = match instead {
            Instead::Blur => self.average(picture, turn),
            Instead::Color(color) => Map { width: 1, height: 1, dots: vec![color.map(f32::from)] },
        };
        let size = self.model.kind().size();
        let sizes = Picture::sizes(picture.width, picture.height);
        let mut rest = changed;
        for (part, (plane, (width, height))) in picture.planes.iter().zip(sizes).enumerate() {
            let (out, after) = rest.split_at_mut(width * height);
            rest = after;
            let mut mask = Stretch::new((width, height), size, turn);
            let mut behind = Stretch::new((width, height), (room.width, room.height), turn);
            for (y, out) in out.chunks_exact_mut(width).enumerate() {
                let line = &plane.dots[y * plane.stride..][..width];
                let kept = mask.line(y, |at| self.kept[at] * 255.0);
                let behind = behind.line(y, |at| room.dots[at][part]);
                for (((out, dot), kept), behind) in out.iter_mut().zip(line).zip(kept).zip(behind) {
                    *out = mix(*behind, u16::from(*dot), *kept + (*kept >> 7)) as u8;
                }
            }
        }
        Ok(())
    }

    /// Only for measuring: how much of each dot of the picture is kept, from 0 to 255.
    pub fn mask(&mut self, picture: &Picture, turn: Turn, mask: &mut [u8]) -> TractResult<()> {
        self.look(picture, turn)?;
        let size = (picture.width, picture.height);
        ensure!(mask.len() == size.0 * size.1);
        let mut stretch = Stretch::new(size, self.model.kind().size(), turn);
        for (y, out) in mask.chunks_exact_mut(size.0).enumerate() {
            let kept = stretch.line(y, |at| self.kept[at] * 255.0);
            out.iter_mut().zip(kept).for_each(|(out, kept)| *out = *kept as u8);
        }
        Ok(())
    }

    fn look(&mut self, picture: &Picture, turn: Turn) -> TractResult<()> {
        ensure!(picture.is_whole(), "a part of the picture is missing");
        let size = self.model.kind().size();
        shrink(picture, turn, size, &mut self.small);
        self.model.find(&self.small, &mut self.sure)?;
        for (kept, sure) in self.kept.iter_mut().zip(&self.sure) {
            *kept = ((sure - ROOM) / (PERSON - ROOM)).clamp(0.0, 1.0);
        }
        self.islands.drop_small(&mut self.kept, size.0);
        Ok(())
    }

    /// The colors of the room in a few large squares, without those of the person.
    fn average(&self, picture: &Picture, turn: Turn) -> Map {
        let (width, height) = self.model.kind().size();
        let (shown_width, shown_height) = match turn {
            Turn::None | Turn::Half => (picture.width, picture.height),
            Turn::Right | Turn::Left => (picture.height, picture.width),
        };
        let columns = (ROWS * shown_width).div_ceil(shown_height).clamp(2, 4 * ROWS);
        // Three colors, and how much room there was.
        let mut sums = vec![[0.0_f32; 4]; columns * ROWS];
        for y in 0..height {
            let row = y * ROWS / height * columns;
            for x in 0..width {
                let at = y * width + x;
                // What the model isn't sure about may be the person, whose color would shine.
                let room = (1.0 - self.sure[at]).powi(2) + 1e-4;
                let sum = &mut sums[row + x * columns / width];
                for (sum, color) in sum.iter_mut().zip(&self.small[at * 3..at * 3 + 3]) {
                    *sum += color * room;
                }
                sum[3] += room;
            }
        }
        // Mixes neighbors, so that no edges of squares show.
        let dots = (0..ROWS * columns).map(|at| {
            let (x, y) = (at % columns, at / columns);
            let near = |at: usize, end: usize| at.saturating_sub(1)..(at + 2).min(end);
            let mut all = [0.0; 4];
            for row in near(y, ROWS) {
                for column in near(x, columns) {
                    let weight =
                        if row == y { 2.0 } else { 1.0 } * if column == x { 2.0 } else { 1.0 };
                    for (all, one) in all.iter_mut().zip(sums[row * columns + column]) {
                        *all += weight * one;
                    }
                }
            }
            from_rgb([all[0] / all[3], all[1] / all[3], all[2] / all[3]])
        });
        Map { width: columns, height: ROWS, dots: dots.collect() }
    }
}

/// `part` of 256 comes from `second`. Both are at most 255.
fn mix(first: u16, second: u16, part: u16) -> u16 {
    (first * (256 - part) + second * part + 128) >> 8
}

struct Map {
    width: usize,
    height: usize,
    dots: Vec<[f32; 3]>,
}

/// Red, green and blue from 0 to 1, to the three parts of a picture.
pub(crate) fn from_rgb([r, g, b]: [f32; 3]) -> [f32; 3] {
    [
        16.0 + 65.5 * r + 128.6 * g + 25.0 * b,
        128.0 - 37.8 * r - 74.2 * g + 112.0 * b,
        128.0 + 112.0 * r - 93.8 * g - 18.2 * b,
    ]
}

fn to_rgb([y, u, v]: [f32; 3]) -> [f32; 3] {
    let (y, u, v) = ((y - 16.0) / 219.0, (u - 128.0) / 224.0, (v - 128.0) / 224.0);
    [y + 1.402 * v, y - 0.344 * u - 0.714 * v, y + 1.772 * u].map(|color| color.clamp(0.0, 1.0))
}

/// Brings a picture to the size of the model, upright, in red, green and blue.
fn shrink(picture: &Picture, turn: Turn, (width, height): (usize, usize), small: &mut [f32]) {
    let sizes = Picture::sizes(picture.width, picture.height);
    let lies = matches!(turn, Turn::Right | Turn::Left);
    // Which dots of each part become one.
    let ranges = |to: usize, is_line: bool| {
        sizes.map(|(wide, high)| {
            let from = if is_line { high } else { wide };
            (0..to)
                .map(|at| {
                    let start = at * from / to;
                    start..((at + 1) * from / to).max(start + 1)
                })
                .collect::<Vec<Range<usize>>>()
        })
    };
    let (across, down) = if lies { (height, width) } else { (width, height) };
    let (columns, lines) = (ranges(across, false), ranges(down, true));
    for line in 0..down {
        for column in 0..across {
            let color: [f32; 3] = std::array::from_fn(|part| {
                let (plane, columns) = (&picture.planes[part], &columns[part][column]);
                let lines = lines[part][line].clone();
                let count = lines.len() * columns.len();
                let sum: u32 = lines
                    .map(|line| {
                        let dots = &plane.dots[line * plane.stride..][columns.clone()];
                        dots.iter().map(|dot| u32::from(*dot)).sum::<u32>()
                    })
                    .sum();
                sum as f32 / count as f32
            });
            let (x, y) = match turn {
                Turn::None => (column, line),
                Turn::Right => (width - 1 - line, column),
                Turn::Half => (width - 1 - column, height - 1 - line),
                Turn::Left => (line, height - 1 - column),
            };
            small[(y * width + x) * 3..][..3].copy_from_slice(&to_rgb(color));
        }
    }
}

/// Stretches something small and upright over the lines of a picture, which may lie.
struct Stretch {
    size: (usize, usize),
    small: (usize, usize),
    turn: Turn,
    /// For each dot of a line, its place in the small one.
    places: Vec<(u32, f32)>,
    /// From 0 to 255, like everything here. Whole numbers are a lot faster.
    line: Vec<u16>,
    /// The two small lines between which the last one was.
    near: [Vec<u16>; 2],
    near_at: Option<usize>,
}

/// Where dot `at` of `from` falls among `to`: the one before it, and how far it is to the next.
fn place(at: usize, from: usize, to: usize) -> (usize, f32) {
    if to == 1 {
        return (0, 0.0);
    }
    let exact = ((at as f32 + 0.5) * to as f32 / from as f32 - 0.5).clamp(0.0, (to - 1) as f32);
    let before = (exact as usize).min(to - 2);
    (before, exact - before as f32)
}

impl Stretch {
    fn new(size: (usize, usize), small: (usize, usize), turn: Turn) -> Self {
        let small_along = if matches!(turn, Turn::Right | Turn::Left) { small.1 } else { small.0 };
        let places = (0..size.0)
            .map(|x| {
                let (before, part) = place(x, size.0, small_along);
                (before as u32, part)
            })
            .collect();
        Self {
            size,
            small,
            turn,
            places,
            line: vec![0; size.0],
            near: [vec![0; size.0], vec![0; size.0]],
            near_at: None,
        }
    }

    fn line(&mut self, y: usize, value: impl Fn(usize) -> f32) -> &[u16] {
        let (width, height) = self.small;
        let lies = matches!(self.turn, Turn::Right | Turn::Left);
        let (along, down) = if lies { (height, width) } else { (width, height) };
        let (before, part) = place(y, self.size.1, down);
        if self.near_at != Some(before) {
            self.near_at = Some(before);
            let upright = |line: usize, column: usize| match self.turn {
                Turn::None => line * width + column,
                Turn::Right => column * width + width - 1 - line,
                Turn::Half => (height - 1 - line) * width + width - 1 - column,
                Turn::Left => (height - 1 - column) * width + line,
            };
            for (next, near) in self.near.iter_mut().enumerate() {
                let line = (before + next).min(down - 1);
                let small: Vec<f32> = (0..along).map(|at| value(upright(line, at))).collect();
                for (near, (at, part)) in near.iter_mut().zip(&self.places) {
                    let at = *at as usize;
                    let (left, right) = (small[at], small[(at + 1).min(along - 1)]);
                    *near = (left + (right - left) * part + 0.5) as u16;
                }
            }
        }
        let [above, below] = &self.near;
        let part = (part * 256.0) as u16;
        for ((line, above), below) in self.line.iter_mut().zip(above).zip(below) {
            *line = mix(*above, *below, part);
        }
        &self.line
    }
}

/// Finds the parts of a mask that hang together.
#[derive(Default)]
struct Islands {
    of: Vec<u32>,
    sizes: Vec<f32>,
    open: Vec<usize>,
}

impl Islands {
    /// Takes away what is small next to the largest one: most often it is not the person.
    fn drop_small(&mut self, kept: &mut [f32], width: usize) {
        self.of.clear();
        self.of.resize(kept.len(), 0);
        self.sizes.clear();
        self.sizes.push(0.0);
        for start in 0..kept.len() {
            if kept[start] == 0.0 || self.of[start] != 0 {
                continue;
            }
            let island = self.sizes.len();
            let mut size = 0.0;
            self.of[start] = island as u32;
            self.open.push(start);
            while let Some(at) = self.open.pop() {
                size += kept[at];
                let x = at % width;
                let near = [
                    (x > 0).then(|| at - 1),
                    (x + 1 < width).then(|| at + 1),
                    at.checked_sub(width),
                    (at + width < kept.len()).then(|| at + width),
                ];
                for next in near.into_iter().flatten() {
                    if kept[next] > 0.0 && self.of[next] == 0 {
                        self.of[next] = island as u32;
                        self.open.push(next);
                    }
                }
            }
            self.sizes.push(size);
        }
        let least = ISLAND * self.sizes.iter().fold(0.0_f32, |most, size| most.max(*size));
        for (kept, island) in kept.iter_mut().zip(&self.of) {
            if self.sizes[*island as usize] < least {
                *kept = 0.0;
            }
        }
    }
}
