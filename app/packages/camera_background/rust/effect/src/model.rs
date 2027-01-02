//! Runs Google's models that find a person in a selfie.

use tract_tflite::internal::*;
use tract_tflite::tflite as format;

#[cfg(feature = "square")]
static SQUARE: &[u8] = include_bytes!(concat!(env!("OUT_DIR"), "/selfie_segmenter.tflite"));
static WIDE: &[u8] = include_bytes!(concat!(env!("OUT_DIR"), "/selfie_segmenter_landscape.tflite"));

/// Which of the two models. The app has only the wide one.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Kind {
    /// Looks at 256 by 256 dots.
    #[cfg(feature = "square")]
    Square,
    /// Looks at 256 by 144 dots, the shape of most cameras.
    Wide,
}

impl Kind {
    pub const ALL: &[Self] = &[
        Self::Wide,
        #[cfg(feature = "square")]
        Self::Square,
    ];

    pub fn size(self) -> (usize, usize) {
        match self {
            #[cfg(feature = "square")]
            Kind::Square => (256, 256),
            Kind::Wide => (256, 144),
        }
    }
}

type Network = SimpleState<TypedFact, Box<dyn TypedOp>>;

pub struct Model {
    kind: Kind,
    network: Network,
    /// The last step of the model, which doubles the size. See [`without_last_steps`].
    last: LastStep,
}

const CHANNELS: usize = 16;

struct LastStep {
    /// For each of the four dots that one becomes.
    weights: [[f32; CHANNELS]; 4],
    bias: f32,
}

impl Model {
    pub fn load(kind: Kind) -> TractResult<Self> {
        let file = match kind {
            #[cfg(feature = "square")]
            Kind::Square => SQUARE,
            Kind::Wide => WIDE,
        };
        let last = LastStep::read(file)?;
        let short = without_last_steps(file)?;
        let network = tract_tflite::tflite()
            .model_for_read(&mut &short[..])?
            .into_optimized()?
            .into_runnable()?
            .spawn()?;
        Ok(Self { kind, network, last })
    }

    pub fn kind(&self) -> Kind {
        self.kind
    }

    /// Says for each dot how sure the model is that it belongs to a person, from 0 to 1.
    /// `picture` has red, green and blue for each dot, from 0 to 1.
    pub fn find(&mut self, picture: &[f32], person: &mut [f32]) -> TractResult<()> {
        let (width, height) = self.kind.size();
        ensure!(picture.len() == width * height * 3 && person.len() == width * height);
        let picture = Tensor::from_shape(&[1, height, width, 3], picture)?;
        let found = self.network.run(tvec![picture.into()])?;
        tidy_processor();
        let found = found[0].view();
        self.last.run(found.as_slice::<f32>()?, width, person);
        // Nothing may come out that later sums could take for a person by mistake.
        ensure!(person.iter().all(|sure| (0.0..=1.0).contains(sure)), "the model gave no numbers");
        Ok(())
    }
}

impl LastStep {
    fn read(file: &[u8]) -> TractResult<Self> {
        let model = format::root_as_model(file)?;
        let graph = model.subgraphs().context("no graph")?.get(0);
        let (operators, tensors, buffers) = (
            graph.operators().context("no steps")?,
            graph.tensors().context("no tensors")?,
            model.buffers().context("no buffers")?,
        );
        let inputs = operators.get(operators.len() - 2).inputs().context("no inputs")?;
        ensure!(inputs.len() == 3, "the last step is another one");
        // The weights are saved with half precision, and a step of their own unpacks them.
        let numbers = |unpacked: i32| -> TractResult<Vec<f32>> {
            let unpack = operators
                .iter()
                .find(|step| step.outputs().is_some_and(|all| all.iter().eq([unpacked])))
                .context("no weights")?;
            let packed = tensors.get(unpack.inputs().context("no inputs")?.get(0) as usize);
            let bytes = buffers.get(packed.buffer() as usize).data().context("no data")?;
            let bytes = bytes.bytes().as_chunks::<2>().0;
            Ok(bytes.iter().map(|two| f16::from_le_bytes(*two).to_f32()).collect())
        };
        let (weights, bias) = (numbers(inputs.get(1))?, numbers(inputs.get(2))?);
        ensure!(weights.len() == 4 * CHANNELS && bias.len() == 1, "the last step is another one");
        Ok(Self {
            weights: std::array::from_fn(|dot| {
                std::array::from_fn(|channel| weights[dot * CHANNELS + channel])
            }),
            bias: bias[0],
        })
    }

    fn run(&self, found: &[f32], width: usize, person: &mut [f32]) {
        let small = width / 2;
        let mut lines = person.chunks_exact_mut(width);
        for found in found.chunks_exact(small * CHANNELS) {
            for two in 0..2 {
                let Some(line) = lines.next() else { return };
                let (left, right) = (&self.weights[two * 2], &self.weights[two * 2 + 1]);
                for (dots, channels) in
                    line.as_chunks_mut::<2>().0.iter_mut().zip(found.as_chunks::<CHANNELS>().0)
                {
                    *dots =
                        [left, right].map(|weights| sigmoid(dot(weights, channels) + self.bias));
                }
            }
        }
    }
}

/// Adds up in four lanes, which the processor can do at once.
fn dot(weights: &[f32; CHANNELS], channels: &[f32; CHANNELS]) -> f32 {
    let mut lanes = [0.0; 4];
    for (weights, channels) in weights.as_chunks::<4>().0.iter().zip(channels.as_chunks::<4>().0) {
        for lane in 0..4 {
            lanes[lane] += weights[lane] * channels[lane];
        }
    }
    lanes.iter().sum()
}

fn sigmoid(x: f32) -> f32 {
    1.0 / (1.0 + (-x).exp())
}

/// tract leaves the upper halves of the processor's wide registers in use. Until they are
/// empty, everything else on this thread that calculates with fractions runs at half the speed.
fn tidy_processor() {
    #[cfg(target_arch = "x86_64")]
    if is_x86_feature_detected!("avx") {
        #[target_feature(enable = "avx")]
        fn empty() {
            std::arch::x86_64::_mm256_zeroupper();
        }
        // SAFETY: the processor knows this, as checked above.
        unsafe { empty() };
    }
}

/// Both models end with a step that only MediaPipe knows, `Convolution2DTransposeBias`, and one
/// that brings its numbers between 0 and 1. This takes both off the end of the file's list of
/// steps, so that tract can read it, and [`LastStep`] does them instead.
fn without_last_steps(file: &[u8]) -> TractResult<Vec<u8>> {
    let model = format::root_as_model(file)?;
    let graph = model.subgraphs().context("no graph")?.get(0);
    let operators = graph.operators().context("no steps")?;
    let (count, outputs) = (operators.len(), graph.outputs().context("no outputs")?);
    let step = operators.get(count - 2);
    let code = model.operator_codes().context("no codes")?.get(step.opcode_index() as usize);
    ensure!(
        code.custom_code() == Some("Convolution2DTransposeBias") && outputs.len() == 1,
        "the model ends in another way"
    );
    let input = step.inputs().context("no inputs")?.get(0);

    // Both lists start with their length, in four bytes.
    let place = |list: *const u8| list as usize - file.as_ptr() as usize;
    let steps = place(operators.bytes().as_ptr()) - 4;
    let output = place(outputs.bytes().as_ptr());
    let mut short = file.to_vec();
    short[steps..steps + 4].copy_from_slice(&(count as u32 - 2).to_le_bytes());
    short[output..output + 4].copy_from_slice(&input.to_le_bytes());
    Ok(short)
}
