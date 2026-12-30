//! Runs DeepFilterNet3's low-delay model on one voice.
//!
//! This follows libDF by Hendrik Schröter, https://github.com/Rikorose/DeepFilterNet, under
//! the MIT licence. We keep only what this one model needs, because libDF works only with
//! old versions of tract, which have known security problems.

use std::array;
use std::collections::VecDeque;
use std::sync::Arc;

use realfft::num_complex::Complex32;
use realfft::{ComplexToReal, RealFftPlanner, RealToComplex};
use tract_onnx::prelude::*;
use tract_onnx::tract_core::internal::{SimpleState, bail};
use tract_onnx::tract_hir::internal::ShapeFactoid;
use tract_onnx::tract_hir::shapefactoid;
use tract_pulse::internal::ToDim;
use tract_pulse::model::{PulsedModel, PulsedModelExt};

/// 10 ms at 48 kHz, the only rate that the model knows.
pub const PIECE: usize = 480;
const WINDOW: usize = 2 * PIECE;
const FREQUENCIES: usize = PIECE + 1;

/// How many frequencies are in each band. Bands get wider towards higher ones, as in the ear.
const BANDS: [usize; 32] = [
    2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 5, 5, 7, 7, 8, 10, 12, 13, 15, 18, 20, 24, 28, 31, 37,
    42, 50, 56, 67,
];
/// The lowest frequencies, where the model mixes the last few pieces instead of only making
/// each quieter.
const MIXED: usize = 96;
const PIECES_MIXED: usize = 5;
/// How wide the model's own layers are.
const CHANNELS: usize = 64;
const HIDDEN: usize = CHANNELS * BANDS.len() / 4;

/// How much of the running averages stays with each piece. They follow about a second.
const KEEP: f32 = 0.99;

type Network = SimpleState<TypedFact, Box<dyn TypedOp>>;
type Spectrum = [Complex32; FREQUENCIES];

pub struct Model {
    encoder: Network,
    gains: Network,
    mixing: Network,
    forward: Arc<dyn RealToComplex<f32>>,
    backward: Arc<dyn ComplexToReal<f32>>,
    window: [f32; WINDOW],
    last_sound: [f32; PIECE],
    last_cleaned: [f32; PIECE],
    /// The newest is last.
    spectra: VecDeque<Spectrum>,
    band_averages: [f32; BANDS.len()],
    frequency_averages: [f32; MIXED],
}

impl Model {
    pub fn load() -> TractResult<Self> {
        let encoder = network(
            include_bytes!(concat!(env!("OUT_DIR"), "/enc.onnx")),
            &["feat_erb", "feat_spec"],
            &["e0", "e1", "e2", "e3", "emb", "c0", "lsnr"],
            |time| {
                tvec![shapefactoid!(1, 1, time, (BANDS.len())), shapefactoid!(1, 2, time, MIXED)]
            },
        )?;
        let gains = network(
            include_bytes!(concat!(env!("OUT_DIR"), "/erb_dec.onnx")),
            &["emb", "e3", "e2", "e1", "e0"],
            &["m"],
            |time| {
                tvec![
                    shapefactoid!(1, time, HIDDEN),
                    shapefactoid!(1, CHANNELS, time, (BANDS.len() / 4)),
                    shapefactoid!(1, CHANNELS, time, (BANDS.len() / 4)),
                    shapefactoid!(1, CHANNELS, time, (BANDS.len() / 2)),
                    shapefactoid!(1, CHANNELS, time, (BANDS.len()))
                ]
            },
        )?;
        let mixing = network(
            include_bytes!(concat!(env!("OUT_DIR"), "/df_dec.onnx")),
            &["emb", "c0"],
            &["coefs"],
            |time| tvec![shapefactoid!(1, time, HIDDEN), shapefactoid!(1, CHANNELS, time, MIXED)],
        )?;
        let mut planner = RealFftPlanner::new();
        Ok(Self {
            encoder,
            gains,
            mixing,
            forward: planner.plan_fft_forward(WINDOW),
            backward: planner.plan_fft_inverse(WINDOW),
            window: array::from_fn(|i| {
                let half_pi = std::f64::consts::FRAC_PI_2;
                let sine = (half_pi * (i as f64 + 0.5) / PIECE as f64).sin();
                (half_pi * sine * sine).sin() as f32
            }),
            last_sound: [0.0; PIECE],
            last_cleaned: [0.0; PIECE],
            spectra: vec![[Complex32::ZERO; FREQUENCIES]; PIECES_MIXED].into(),
            band_averages: array::from_fn(|i| between(-60.0, -90.0, i, BANDS.len())),
            frequency_averages: array::from_fn(|i| between(0.001, 0.0001, i, MIXED)),
        })
    }

    /// Both are [`PIECE`] samples, from -1 to 1. What comes out is one piece late.
    pub fn clean(&mut self, sound: &[f32], cleaned: &mut [f32]) -> TractResult<()> {
        let (noisy, found) = self.hear(sound)?;
        let [e0, e1, e2, e3, voice, c0, clearness] = &found[..] else {
            bail!("the model has other outputs");
        };
        // The encoder's guess of how much louder the voice is than the noise, in dB.
        let clearness = numbers(clearness)?[0];

        // Nobody talks below -10, and the voice needs less help or none in quiet.
        let mut clean = noisy;
        if clearness < -10.0 {
            clean = [Complex32::ZERO; FREQUENCIES];
        } else if clearness <= 30.0 {
            let gains =
                self.gains.run([voice, e3, e2, e1, e0].map(Clone::clone).into_iter().collect())?;
            let each = BANDS
                .iter()
                .zip(numbers(&gains[0])?)
                .flat_map(|(&size, gain)| std::iter::repeat_n(gain, size));
            clean.iter_mut().zip(each).for_each(|(frequency, gain)| *frequency *= gain);
            if clearness <= 20.0 {
                let weights =
                    self.mixing.run([voice, c0].map(Clone::clone).into_iter().collect())?;
                self.mix(numbers(&weights[0])?, &mut clean);
            }
        }
        self.sound(&mut clean, cleaned)
    }

    /// Hears a piece that nobody else will hear, for about a quarter of the work. The model
    /// still knows how the room sounds after that, and holds nothing back to give out later.
    pub fn listen(&mut self, sound: &[f32]) -> TractResult<()> {
        self.last_cleaned = [0.0; PIECE];
        self.hear(sound)?;
        Ok(())
    }

    /// What the encoder finds in a piece.
    fn hear(&mut self, sound: &[f32]) -> TractResult<(Spectrum, TVec<TValue>)> {
        let noisy = self.spectrum(sound)?;
        self.spectra.pop_front();
        self.spectra.push_back(noisy);

        let bands = self.band_features(&noisy);
        let frequencies = self.frequency_features(&noisy);
        let found = self.encoder.run(tvec![
            Tensor::from_shape(&[1, 1, 1, BANDS.len()], &bands)?.into(),
            Tensor::from_shape(&[1, 2, 1, MIXED], &frequencies)?.into(),
        ])?;
        Ok((noisy, found))
    }

    fn spectrum(&mut self, sound: &[f32]) -> TractResult<Spectrum> {
        let mut windowed = [0.0; WINDOW];
        windowed[..PIECE].copy_from_slice(&self.last_sound);
        windowed[PIECE..].copy_from_slice(sound);
        self.last_sound.copy_from_slice(sound);
        windowed.iter_mut().zip(&self.window).for_each(|(sample, weight)| *sample *= weight);
        let mut spectrum = [Complex32::ZERO; FREQUENCIES];
        self.forward.process(&mut windowed, &mut spectrum)?;
        Ok(spectrum.map(|frequency| frequency / WINDOW as f32))
    }

    fn sound(&mut self, spectrum: &mut Spectrum, cleaned: &mut [f32]) -> TractResult<()> {
        // Real sound has only a real part here.
        spectrum[0].im = 0.0;
        spectrum[FREQUENCIES - 1].im = 0.0;
        let mut windowed = [0.0; WINDOW];
        self.backward.process(spectrum, &mut windowed)?;
        windowed.iter_mut().zip(&self.window).for_each(|(sample, weight)| *sample *= weight);
        for (i, sample) in cleaned.iter_mut().enumerate() {
            *sample = self.last_cleaned[i] + windowed[i];
        }
        self.last_cleaned.copy_from_slice(&windowed[PIECE..]);
        Ok(())
    }

    /// How loud each band is, compared to its usual.
    fn band_features(&mut self, spectrum: &Spectrum) -> [f32; BANDS.len()] {
        let mut rest = &spectrum[..];
        array::from_fn(|i| {
            let (band, others) = rest.split_at(BANDS[i]);
            rest = others;
            let power = band.iter().map(Complex32::norm_sqr).sum::<f32>() / BANDS[i] as f32;
            let loudness = (power + 1e-10).log10() * 10.0;
            let average = &mut self.band_averages[i];
            *average = loudness * (1.0 - KEEP) + *average * KEEP;
            (loudness - *average) / 40.0
        })
    }

    /// The lowest frequencies, compared to their usual loudness. All real parts come first.
    fn frequency_features(&mut self, spectrum: &Spectrum) -> [f32; 2 * MIXED] {
        let mut features = [0.0; 2 * MIXED];
        for (i, average) in self.frequency_averages.iter_mut().enumerate() {
            *average = spectrum[i].norm() * (1.0 - KEEP) + *average * KEEP;
            let frequency = spectrum[i] / average.sqrt();
            features[i] = frequency.re;
            features[MIXED + i] = frequency.im;
        }
        features
    }

    /// `weights` has a complex number for each piece, for each frequency.
    fn mix(&self, weights: &[f32], clean: &mut Spectrum) {
        for (i, weights) in weights.as_chunks::<{ 2 * PIECES_MIXED }>().0.iter().enumerate() {
            clean[i] = weights
                .as_chunks::<2>()
                .0
                .iter()
                .zip(&self.spectra)
                .map(|(weight, spectrum)| Complex32::new(weight[0], weight[1]) * spectrum[i])
                .sum();
        }
    }
}

/// Prepares a network to take one piece at a time and remember the ones before.
fn network(
    file: &[u8],
    inputs: &[&str],
    outputs: &[&str],
    shapes: impl FnOnce(&Symbol) -> TVec<ShapeFactoid>,
) -> TractResult<Network> {
    let mut model =
        tract_onnx::onnx().with_ignore_output_shapes(true).model_for_read(&mut &*file)?;
    let time = model.symbols.sym("S");
    for (i, shape) in shapes(&time).into_iter().enumerate() {
        model.set_input_fact(i, InferenceFact::dt_shape(f32::datum_type(), shape))?;
    }
    let mut model = model.with_input_names(inputs)?.with_outputs_by_name(outputs)?;
    model.analyse(true)?;
    let mut model = model.into_typed()?;
    model.declutter()?;
    let pulsed = PulsedModel::new(&model, time, &1.to_dim())?;
    SimpleState::new(&pulsed.into_typed()?.into_optimized()?.into_runnable()?)
}

fn numbers(value: &TValue) -> TractResult<&[f32]> {
    value.try_as_plain_ram()?.as_slice()
}

fn between(first: f32, last: f32, i: usize, count: usize) -> f32 {
    first + i as f32 * (last - first) / (count - 1) as f32
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Something like a voice saying "ah" twice a second, in a hiss.
    fn sound() -> Vec<f32> {
        let mut seed = 1_u32;
        (0..200 * PIECE)
            .map(|i| {
                let time = i as f32 / 48000.0;
                let turn = std::f32::consts::TAU * time;
                let tones: f32 = (1..=20).map(|k| (turn * 150.0 * k as f32).sin() / k as f32).sum();
                seed = seed.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
                let hiss = seed as f32 / u32::MAX as f32 - 0.5;
                0.1 * tones * (turn * 2.0).sin().max(0.0) + 0.02 * hiss
            })
            .collect()
    }

    /// How loud each quarter of a second is.
    fn loudness(sound: &[f32]) -> Vec<f32> {
        sound
            .as_chunks::<{ 25 * PIECE }>()
            .0
            .iter()
            .map(|part| (part.iter().map(|x| x * x).sum::<f32>() / part.len() as f32).sqrt())
            .collect()
    }

    #[test]
    fn sounds_like_the_original() {
        let sound = sound();
        let mut cleaned = vec![0.0; sound.len()];
        let mut model = Model::load().unwrap();
        for (from, to) in
            sound.as_chunks::<PIECE>().0.iter().zip(cleaned.as_chunks_mut::<PIECE>().0)
        {
            model.clean(from, to).unwrap();
        }
        // From libDF at the commit in build.rs, for the same sound.
        let original = [0.02299, 0.00054, 0.00348, 0.00000, 0.00017, 0.00000, 0.00010, 0.00000];
        for (ours, theirs) in loudness(&cleaned).iter().zip(original) {
            assert!((ours - theirs).abs() < 0.0002, "{ours} instead of {theirs}");
        }
    }

    fn piece(sound: &[f32], i: usize) -> &[f32] {
        &sound[i * PIECE..][..PIECE]
    }

    #[test]
    fn keeps_nothing_to_give_out_while_it_rests() {
        let sound = sound();
        let mut model = Model::load().unwrap();
        let mut cleaned = [0.0; PIECE];
        for i in 0..12 {
            model.clean(piece(&sound, i), &mut cleaned).unwrap();
        }
        assert_ne!(model.last_cleaned, [0.0; PIECE]);
        model.listen(piece(&sound, 12)).unwrap();
        assert_eq!(model.last_cleaned, [0.0; PIECE]);
    }

    #[test]
    fn the_first_words_after_a_rest_are_as_loud_as_ever() {
        // The first second is quiet hiss, and the voice comes after that.
        let sound = sound();
        let quiet: Vec<f32> = sound[25 * PIECE..50 * PIECE].to_vec();
        let hear = |rests: bool| {
            let mut model = Model::load().unwrap();
            let mut cleaned = vec![0.0; 25 * PIECE];
            for i in 0..100 {
                let quiet = piece(&quiet, i % 25);
                if rests && i >= 20 {
                    model.listen(quiet).unwrap();
                } else {
                    model.clean(quiet, &mut [0.0; PIECE]).unwrap();
                }
            }
            for i in 0..25 {
                model.clean(piece(&sound, i), &mut cleaned[i * PIECE..][..PIECE]).unwrap();
            }
            loudness(&cleaned)[0]
        };
        let (rested, never) = (hear(true), hear(false));
        assert!(never > 0.01, "the voice comes through at all, {never}");
        assert!((rested / never).log10().abs() * 20.0 < 1.0, "{rested} instead of {never}");
    }
}
