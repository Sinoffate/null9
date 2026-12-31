//! The voices that come with Windows.

use std::sync::{Mutex, PoisonError};
use std::time::Duration;

use windows::Media::SpeechSynthesis::{SpeechAppendedSilence, SpeechSynthesizer, VoiceInformation};
use windows::Storage::Streams::DataReader;
use windows::core::HSTRING;

use crate::patience::within;
use crate::{Failure, Sound, Voice, wav};

/// Windows sometimes never answers. A text usually takes less than a second.
const LONGEST: Duration = Duration::from_secs(6);

/// The one from before, because making one takes about a second. Nobody holds this lock while
/// Windows works.
static SPEAKER: Mutex<Option<SpeechSynthesizer>> = Mutex::new(None);

impl From<windows::core::Error> for Failure {
    /// The message of the error could quote the text, so it goes nowhere.
    fn from(_: windows::core::Error) -> Self {
        Self::Other
    }
}

fn installed() -> windows::core::Result<Vec<VoiceInformation>> {
    Ok(SpeechSynthesizer::AllVoices()?.into_iter().collect())
}

pub(crate) fn all() -> Result<Vec<Voice>, Failure> {
    let once = || within(LONGEST, list);
    once().or_else(once).unwrap_or(Err(Failure::Other))
}

fn list() -> Result<Vec<Voice>, Failure> {
    let voices = installed()?.into_iter().map(|voice| {
        Ok(Voice {
            id: voice.Id()?.to_string_lossy(),
            name: voice.DisplayName()?.to_string_lossy(),
            language: voice.Language()?.to_string_lossy(),
        })
    });
    Ok(voices.collect::<windows::core::Result<_>>()?)
}

pub(crate) fn speak(text: &str, voice: &str, speed: f64) -> Result<Sound, Failure> {
    let once = || {
        let (text, voice) = (text.to_owned(), voice.to_owned());
        within(LONGEST, move || speak_now(&text, &voice, speed))
    };
    // The second try has a speaker of its own.
    once().or_else(once).unwrap_or(Err(Failure::Other))
}

fn speak_now(text: &str, voice: &str, speed: f64) -> Result<Sound, Failure> {
    let voices = installed()?;
    if voices.is_empty() {
        return Err(Failure::NoVoice);
    }
    let kept = SPEAKER.lock().unwrap_or_else(PoisonError::into_inner).take();
    let speaker = match kept {
        Some(speaker) => speaker,
        None => SpeechSynthesizer::new()?,
    };
    let sound = speak_with(&speaker, &voices, text, voice, speed)?;
    // One that failed is not used again.
    *SPEAKER.lock().unwrap_or_else(PoisonError::into_inner) = Some(speaker);
    Ok(sound)
}

fn speak_with(
    speaker: &SpeechSynthesizer,
    voices: &[VoiceInformation],
    text: &str,
    wanted: &str,
    speed: f64,
) -> Result<Sound, Failure> {
    let voice = match voices.iter().find(|voice| voice.Id().is_ok_and(|id| id == wanted)) {
        Some(voice) => voice.clone(),
        None => SpeechSynthesizer::DefaultVoice()?,
    };
    speaker.SetVoice(&voice)?;
    let options = speaker.Options()?;
    options.SetSpeakingRate(speed)?;
    options.SetAppendedSilence(SpeechAppendedSilence::Min)?;

    let stream = speaker.SynthesizeTextToStreamAsync(&HSTRING::from(text))?.join()?;
    let size = u32::try_from(stream.Size()?).map_err(|_| Failure::Other)?;
    let reader = DataReader::CreateDataReader(&stream.GetInputStreamAt(0)?)?;
    let loaded = reader.LoadAsync(size)?.join()?;
    let mut file = vec![0; loaded as usize];
    reader.ReadBytes(&mut file)?;
    wav::read(&file).ok_or(Failure::Other)
}
