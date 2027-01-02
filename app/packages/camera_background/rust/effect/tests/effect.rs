//! What the effect does with pictures that are easy to make. Real ones are in `score/`.

use background_effect::effect::{Effect, Instead, Picture, Turn};
use background_effect::model::Kind;

/// A picture whose parts are all 128, but for the brightness.
fn picture(width: usize, height: usize, bright: impl Fn(usize, usize) -> u8) -> Vec<u8> {
    let mut dots = vec![128; Picture::length(width, height)];
    for (at, dot) in dots[..width * height].iter_mut().enumerate() {
        *dot = bright(at % width, at / width);
    }
    dots
}

/// The model takes stripes from side to side for a person. These leave out the right.
fn odd_person(x: usize, y: usize, width: usize) -> u8 {
    if x < width * 4 / 5 && (y / 8).is_multiple_of(2) { 60 } else { 200 }
}

#[test]
fn wipes_out_a_room_without_a_person() {
    let checks = |x: usize, y: usize| if (x / 16 + y / 60).is_multiple_of(2) { 60 } else { 200 };
    for (width, height) in [(1280, 720), (641, 361)] {
        let clear = picture(width, height, checks);
        for &kind in Kind::ALL {
            let mut effect = Effect::load(kind).unwrap();
            let mut out = vec![0; clear.len()];
            let seen = Picture::packed(width, height, &clear);
            effect.run(&seen, Turn::None, Instead::Blur, &mut out).unwrap();
            for line in out[..width * height].chunks_exact(width) {
                let most = line.windows(17).map(|few| few[0].abs_diff(few[16])).max();
                assert!(most < Some(40), "{kind:?} {width}: {most:?}");
            }
            effect.run(&seen, Turn::None, Instead::Color([9, 8, 7]), &mut out).unwrap();
            let (bright, colors) = out.split_at(width * height);
            let (first, second) = colors.split_at(colors.len() / 2);
            for (part, color) in [(bright, 9), (first, 8), (second, 7)] {
                assert!(part.iter().all(|dot| *dot == color), "{kind:?} {width}");
            }
        }
    }
}

#[test]
fn finds_the_same_person_in_a_picture_that_lies() {
    // Twice the size of the model, so that a turn doesn't change which dots it sees together.
    let (width, height) = (512, 288);
    let mut effect = Effect::load(Kind::Wide).unwrap();
    let mut find = |width: usize, height: usize, turn, bright: &dyn Fn(usize, usize) -> u8| {
        let dots = picture(width, height, bright);
        let mut mask = vec![0; width * height];
        effect.mask(&Picture::packed(width, height, &dots), turn, &mut mask).unwrap();
        mask
    };
    let upright = |x: usize, y: usize| odd_person(x, y, width);
    let wanted = find(width, height, Turn::None, &upright);
    let kept = wanted.iter().filter(|kept| **kept > 127).count();
    assert!((wanted.len() / 20..wanted.len() * 9 / 10).contains(&kept), "{kept}");

    // Where a dot of the upright picture lies in the one from the camera.
    let right = find(height, width, Turn::Right, &|x, y| upright(width - 1 - y, x));
    let half = find(width, height, Turn::Half, &|x, y| upright(width - 1 - x, height - 1 - y));
    let left = find(height, width, Turn::Left, &|x, y| upright(y, height - 1 - x));
    let mut apart = [0_u64; 3];
    for y in 0..height {
        for x in 0..width {
            let wanted = wanted[y * width + x];
            let found = [
                right[(width - 1 - x) * height + y],
                half[(height - 1 - y) * width + width - 1 - x],
                left[x * height + height - 1 - y],
            ];
            for (apart, found) in apart.iter_mut().zip(found) {
                *apart += u64::from(found.abs_diff(wanted));
            }
        }
    }
    for (apart, turn) in apart.into_iter().zip(["right", "half", "left"]) {
        assert!(apart < wanted.len() as u64, "{turn}: {apart}");
    }
}

#[test]
fn refuses_pictures_that_miss_a_part() {
    let mut effect = Effect::load(Kind::Wide).unwrap();
    let dots = vec![0; Picture::length(64, 36)];
    let whole = Picture::packed(64, 36, &dots);
    let mut short = whole;
    short.planes[1].dots = &dots[..10];
    let mut narrow = whole;
    narrow.planes[0].stride = 63;
    let mut out = vec![0; dots.len()];
    for bad in [short, narrow] {
        assert!(effect.run(&bad, Turn::None, Instead::Blur, &mut out).is_err());
    }
    assert!(effect.run(&whole, Turn::None, Instead::Blur, &mut out[1..]).is_err());
}
