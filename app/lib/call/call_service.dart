import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'call_access.dart';
import 'call_details.dart';
import 'check_microphone.dart';
import 'cameras.dart';
import 'cover.dart';
import 'microphone_trouble.dart';
import 'network_changes.dart';
import 'night_voice.dart';
import 'noise_removal.dart';
import 'recording_agreement.dart';
import 'share_support.dart';
import 'stream_details.dart';
import 'stream_speaker.dart';
import 'streaming.dart';
import 'viewer_voice.dart';
import 'voice_sound.dart';
import 'watching.dart';
import 'whispers.dart';
import 'covering_app.dart';
import 'screen_part.dart';
import 'zoom.dart';

export 'cover.dart' show Covering;
export 'covering_app.dart' show CoveringApp, ScreenCheck;
export 'microphone_trouble.dart' show MicrophoneTrouble;
export 'screen_part.dart' show Framing, PickPart, ScreenLook, SharedPart;
export 'zoom.dart' show Zooming;

/// Everything the app needs from a call.
///
/// No other part of the app knows which media library is behind it, so that the
/// library can be replaced.
abstract interface class CallService {
  ValueListenable<CallState> get state;

  /// How the connection does, about every second during a call. Null while there is none.
  ValueListenable<CallDetails?> get connection;

  /// Joins unmuted, or muted if there is a [MicrophoneProblem]. Throws a [CallException] if it can't. Leaving in the
  /// meantime cancels it.
  ///
  /// Push to talk and voice activation start with [microphoneOpen] false, so
  /// that nobody is heard before they mean to. See [setMicrophoneOpen].
  ///
  /// With [isMuted] the person joins muted, and stays so until they unmute.
  /// Someone who may not speak always does, and their microphone stays off.
  ///
  /// With [isDeafened] nothing of the call is heard either, from the start.
  Future<void> join(
    CallAccess access, {
    bool microphoneOpen = true,
    bool isMuted = false,
    bool isDeafened = false,
  });
  Future<void> leave();

  /// This device went to another network. Everything that is open goes over to it at once: the
  /// call, whispers, and what this device watches and streams. Before the connection for
  /// messages does, so that nothing is sent until the server has said that the keys are still
  /// the same.
  void networkChanged(NetworkKind kind);

  /// Muting shows to everyone in the call. Only the person's own choice may
  /// unmute: never call it by itself, such as when a moderator ends a mute.
  Future<void> setMuted(bool muted);

  /// Stops all sound from the call and mutes too. Undoing it brings back the
  /// mute setting from before, or leaves the person muted with [staysMuted].
  Future<void> setDeafened(bool deafened, {bool staysMuted = false});

  /// Opens or closes the microphone for push to talk and voice activation.
  ///
  /// Nobody sees this as muting. It never opens a muted microphone.
  Future<void> setMicrophoneOpen(bool open);

  /// The phone of this person rings or is in use. Closes the microphone and silences the
  /// others at once, and holds back a shared screen and a stream. Nothing opens any of them
  /// before [endWay]. It turns the camera off too.
  void makeWay();

  /// The phone is free again. The person hears the others, unless they were deafened before.
  ///
  /// The microphone stays closed. Only with [opensAfter] it opens once that is done, and only
  /// if nothing but [makeWay] closed it. The camera and what is shared wait for the person.
  Future<void> endWay({Future<void> Function()? opensAfter});

  /// Goes on with a shared screen and a stream that [makeWay] held back.
  void goOnSharing();

  /// Does what helps against [CallState.microphoneProblem]: lets the system ask again, or
  /// opens its settings. The person stays muted until they unmute themselves.
  Future<void> fixMicrophone();

  /// Chooses how to take noise out of the microphone, for this call and later ones.
  Future<void> setNoiseSuppression(NoiseSuppression choice);

  /// Sets how the channel wants voices sent, for this call and later ones. With music, no
  /// noise is taken out, whatever [setNoiseSuppression] says.
  Future<void> setSound(VoiceSound sound);

  /// How loud the microphone is, from 0 to 1, about every 20 ms during a call.
  /// It keeps going while the microphone is closed or muted, and stays on this
  /// device.
  Stream<double> get microphoneLevel;

  /// The same, for noticing that the person speaks up. It can be 0 while they are muted.
  Stream<double> get voiceLevel;

  /// The code that only this device and [person]'s can compare, or null while there is none.
  /// It changes when the call code does.
  String? personCode(CallPerson person);

  /// Changes how loud one person is, for this device only. 1 is normal.
  Future<void> setVolume(CallPerson person, double volume);

  /// Whether this device can play each voice from a side of its own.
  bool get canPlacePeople;

  /// Whether later calls get voices in a way that [setPlaces] works with. The media server
  /// can see that, but only for everyone at once. Off at first.
  set preparesPlaces(bool prepares);

  /// Plays each person from where [places] puts them, for this device only and for this
  /// call and later ones. By user id, in degrees from -90 on the left to 90 on the right.
  /// Null plays everyone as they come. It needs [preparesPlaces].
  Future<void> setPlaces(Map<String, double>? places);

  /// Why nobody is placed although [setPlaces] says so.
  ValueListenable<PlacingProblem?> get placingProblem;

  /// Finds out about [placingProblem] now. During a call with places it happens by itself.
  Future<void> lookAtPlaces();

  /// Sets who the priority speakers are, by user id, for this call and later ones. While
  /// this device hears one of them talk, it plays everyone else at [others] times their
  /// volume. 1 changes nothing. Whispers are left alone, and so is what [setVolume] set.
  Future<void> setPrioritySpeakers(
    Set<String> userIds, {
    required double others,
  });

  /// Whether to bring loud and quiet people closer to the same volume, on this device only,
  /// for this call and later ones. What [setVolume] set counts on top. Whispers, sounds and
  /// channels for music are left alone.
  void setEvenVoices(bool isOn);

  /// Whether something besides the screen has to know at once who is talking. Otherwise a
  /// phone asks less often while its screen is off.
  void setFollowsVoices(bool isOn);

  /// Whether to look for [CallState.microphoneTrouble], for this call and later ones. A
  /// closed microphone is never listened to for that, and nothing leaves this device.
  void setMicrophoneAlerts(bool isOn);

  /// The person has read [CallState.microphoneTrouble]. It does not come back in this call.
  void closeMicrophoneTrouble();

  /// Whether this device can play sounds into a call.
  bool get canPlaySounds;

  /// Plays a sound to everyone in the call, in place of the one that plays now. It needs
  /// no microphone and changes nothing about it, so it also works while muted. [sound] is
  /// one channel at `soundRate`, and [volume] goes from 0 to 1. The others see what it is
  /// from [use].
  ///
  /// Call this only when the person asked for it. Throws a [CallException] if it can't.
  Future<void> playSound(
    Int16List sound, {
    double volume = 1,
    SentSound use = SentSound.board,
  });
  Future<void> stopSound();

  /// How much of the person's own sound the others have got, or null when none plays.
  Duration? get soundPosition;

  /// What the person plays to the others now, or is about to. Null if that is nothing.
  SentSound? get sentSound;

  /// Sets how loud the sounds of others are, for this call and later ones. 1 is normal.
  Future<void> setSoundboardVolume(double volume);

  /// Whether this device can record a call.
  bool get canRecord;

  /// Records the call to a new file at [path], until [stopRecording] or the end of the
  /// call. Everyone in the call gets a sign first, and nothing is recorded before
  /// [recordingLead] has passed, so that they can hear a sound too.
  ///
  /// The file holds what this person can hear and what the others hear of them. It never
  /// holds whispers, or anyone in [OwnRecording.missing]. Throws a [CallException] if it
  /// can't start.
  Future<void> startRecording(String path);

  /// Closes the file, and then takes the sign away.
  Future<void> stopRecording();

  /// How much is in the file.
  Duration get recordingLength;

  /// Tells the one who records that this app shows the sign of [recordingId]. Until then
  /// they leave this person out. Call it only while the app shows [CallState.recordings].
  void confirmRecording(String recordingId);

  /// The microphones to choose from. Empty where the system chooses.
  Future<List<AudioDevice>> microphones();

  /// Whether the system goes on with another microphone by itself, unless the person
  /// chose one.
  bool get systemMovesMicrophone;

  Future<List<AudioDevice>> speakers();
  Future<void> useMicrophone(AudioDevice device);
  Future<void> useSpeaker(AudioDevice device);

  /// Whether streams and the soundboard can have another speaker than the voices.
  bool get canSplitSpeakers;

  /// Plays streams and the soundboard there from now on, or where the voices play if
  /// [device] is null.
  Future<void> useStreamSpeaker(AudioDevice? device);
  Future<StreamSpeakerState> lookAtStreamSpeaker();

  ShareSupport get shareSupport;

  /// The screens and windows to choose from. On some desktops this makes the
  /// system ask the person for permission.
  Future<List<ShareSource>> shareSources();

  /// The encoders of the graphics card that work on this computer, the best first. Empty
  /// where a share can't use them.
  Future<CardFormats> shareEncoders();

  /// Shares at most [height] lines, or the full size if that is null. With [width] too, the
  /// picture gets small enough to fit into both, and keeps its shape. Sends at most
  /// [maxKbps] kilobits per second, if that is given. Where the desktop offers what to
  /// share, this completes once the person has chosen.
  ///
  /// With [withSound], what the computer plays goes along: only the program of a shared
  /// window, or else everything but Null9 itself. If that does not work, the picture goes
  /// on alone, and [CallState.shareNotice] says why.
  ///
  /// [encoder] matters only where [shareEncoders] gives some. [CallState.shareEncoder] says
  /// what is really used.
  ///
  /// With [pickPart], viewers see only a part of a screen, and nothing before the person has
  /// chosen it. Throws a [CallException] where that is not possible. It never shares the whole
  /// screen instead.
  Future<void> startShare(
    ShareSource source, {
    required int frameRate,
    int? width,
    int? height,
    int? maxKbps,
    bool withSound = false,
    EncoderChoice encoder = const EncoderChoice(),
    PickPart? pickPart,
  });

  /// Lets the person see all of the screen [source] until [show] is done, before they share it.
  /// Nothing of it leaves the device. False if that does not work.
  Future<bool> lookAt(
    ShareSource source,
    Future<void> Function(ScreenLook look) show,
  );

  /// Waits for OBS on this computer, which has to know the [password], and then shares its
  /// stream with its sound. Completes once it has begun, with false if [stopShare] came
  /// first. [onProblem] says what to change in OBS meanwhile. Later,
  /// [CallState.shareNotice] does.
  Future<bool> startStream({
    required String password,
    required void Function(String problem) onProblem,
  });

  /// Where OBS has to send to.
  static const streamPort = 47009;
  static const streamAddress = 'http://127.0.0.1:$streamPort/obs';

  Future<void> stopShare();

  /// Shows viewers [cover] in place of what this person shares, or the screen again with
  /// null. No new picture of the screen goes out from now on, but what is on its way still
  /// arrives: [CallState.covering] says when viewers see nothing of it any more. The sound
  /// of the computer stops too unless [Cover.keepsSound]. The microphone stays as it is.
  ///
  /// Every new share starts without a cover. Does nothing without a share, and for a
  /// stream from OBS.
  void cover(Cover? cover);

  /// Shows viewers the part of this person's share around the mouse, twice as large, or all
  /// of it again. Every new share starts without. Does nothing where [CallState.zooming]
  /// says that it is impossible.
  void zoom({required bool isOn});

  /// The part of a screen that this person shares. Null while they share all of one, and while
  /// they share nothing.
  SharedPart? get sharedPart;

  /// Lets nothing of a whole screen out while a window of one of [apps] is open on it, in the
  /// share or stream that runs and in those after it. [CallState.check] says what is found.
  /// Where nobody can look, a screen is not shared at all. An empty list ends that. Only where
  /// [ShareSupport.checksApps] says so.
  void coverFor(List<CoveringApp> apps);

  /// Goes on with a share after [ScreenCheck.failed], once a check works.
  void checkAgain();

  /// Whether a share from this computer can be enlarged. It can take a few seconds to find
  /// out.
  Future<bool> canZoom();

  /// Sets the server's limits, for this share and later ones.
  Future<void> limitShare(ShareLimits limits);

  /// Sets everyone whom this person can whisper to, for this call and later ones. Each
  /// target gets ready at once, so that pressing its key waits for nothing.
  Future<void> setWhisperTargets(List<WhisperTarget> targets);

  /// The person pressed the key of some targets. This closes the normal microphone and
  /// then opens the whisper. A muted person can whisper too, but not one who may not
  /// speak. Nobody hears anything while the whisper is not ready.
  Future<void> startWhisper(String keyId);

  /// The app saw that the key was released, or the person turned their microphone on.
  /// Never call this for any other reason: they may still be whispering.
  Future<void> stopWhisper();

  /// The app can't tell any more whether the key is down, for example because its window
  /// or the device lost the focus. Nobody hears the person until [stopWhisper].
  Future<void> loseWhisperKey();

  /// Whether a device in [WhisperTo.asking] may listen.
  Future<void> answerWhisper(WhisperDevice device, {required bool mayListen});

  /// Asks again about everyone whom the person left out.
  Future<void> askAboutWhispersAgain();

  /// Sets how loud whispers to this person are, for this call and later ones. 1 is normal.
  Future<void> setWhisperVolume(double volume);

  /// The picture of a [CallShare].
  Widget pictureOf(CallShare share);

  /// Lets the person see what they share as it is captured, also while nobody watches. It
  /// captures only as long as it is on screen, and has no sound. Null while they share nothing,
  /// and where this is not possible.
  Widget? get preview;

  /// Measures a [CallShare] while someone listens. It gives null while nothing goes over
  /// the network. Null instead of a stream where this device can't measure it.
  Stream<StreamDetails?>? detailsOf(CallShare share);

  /// What this device shares and watches through a Null9 server, in the call or not.
  Watching get watching;

  /// Streams through a Null9 server, in the call or not. This and [startShare] exclude
  /// each other, because a device has one share at most.
  Streaming get streaming;

  /// The cameras of the call, this person's own too.
  Cameras get cameras;

  /// Makes this person louder while they talk softly, for this call only.
  NightVoice get nightVoice;

  /// Lets those who only watch hear this person.
  ViewerVoice get viewerVoice;

  /// Lends the microphone to a check for bad sound.
  CheckMicrophone get check;
}

/// How long after the sign a recording begins.
const recordingLead = Duration(milliseconds: 1500);

/// Something went wrong in a call. [message] is for the user.
class CallException implements Exception {
  const CallException(this.message, {this.trouble});

  final String message;

  /// Set when it is about encryption.
  final CallTrouble? trouble;

  @override
  String toString() => message;
}

/// What went wrong with the encryption of a call. The call is over then.
enum CallTrouble {
  /// It could not be set up, or stopped working.
  encryption,

  /// The server passed on something that an honest one would have refused.
  brokenRule,
}

enum NotPrivate {
  /// Nothing is known yet, or keys are being agreed on. Nothing is sent or played.
  agreeing,

  /// Everyone typed the same test key, so anyone who has it can listen.
  typedKey,

  /// The server passed on something that an honest one would have refused. The call has
  /// ended, and only the person may join again.
  brokenRule,
}

/// Why nobody can hear this person, though they may speak.
enum MicrophoneProblem {
  /// They did not let Null9 use the microphone, and the system can ask them again.
  refused('Microphone blocked', 'Null9 may not use your microphone.'),

  /// Only the settings of the system can allow it.
  blocked(
    'Microphone blocked',
    'Null9 may not use your microphone. Allow it in the system settings.',
  ),

  missing('No microphone', 'No microphone is connected.'),

  /// The big screen on a TV never opens one.
  listens('You only listen', 'Null9 uses no microphone on a TV.');

  const MicrophoneProblem(this.short, this.message);

  final String short;
  final String message;
}

enum CallPhase { idle, joining, inCall, reconnecting }

@immutable
class CallState {
  const CallState({
    this.phase = CallPhase.idle,
    this.isMuted = false,
    this.isDeafened = false,
    this.maySpeak = true,
    this.microphoneProblem,
    this.microphoneTrouble,
    this.isMicrophoneOpen = false,
    this.isForMusic = false,
    this.isChecking = false,
    this.opensAfterCheck = false,
    this.people = const [],
    this.shares = const [],
    this.overdue = const {},
    this.gone = const {},
    this.code,
    this.notPrivate = NotPrivate.agreeing,
    this.notice,
    this.whispers = const CallWhispers(),
    this.isPriorityHeard = false,
    this.recordings = const [],
    this.ownRecording,
    this.lastRecording,
    this.trouble,
    this.wasTakenOut = false,
    this.shareNotice,
    this.isSharingSound = false,
    this.isStreaming = false,
    this.shareEncoder,
    this.shareFormat,
    this.covering = Covering.off,
    this.zooming = Zooming.impossible,
    this.framing = Framing.whole,
    this.check = ScreenCheck.none,
    this.heardByViewers = const {},
    this.isMoving = false,
    this.wasLost = false,
    this.phone = const PhoneBreak(),
  });

  final CallPhase phase;
  final bool isMuted;
  final bool isDeafened;

  /// Whether the media server takes sound from this person. When it stops, they
  /// are muted, and they stay muted once it is allowed again.
  final bool maySpeak;

  /// They can listen meanwhile, and are muted. They stay muted when it is over.
  final MicrophoneProblem? microphoneProblem;

  /// Whether nobody offers this person to talk.
  bool get isOnlyListening => microphoneProblem == MicrophoneProblem.listens;

  /// Why others may hear this person badly. Comes once in a call, and stays until
  /// [CallService.closeMicrophoneTrouble].
  final MicrophoneTrouble? microphoneTrouble;

  /// Whether others hear what this device's microphone picks up now.
  final bool isMicrophoneOpen;

  /// Whether the channel wants music, so that no noise is taken out.
  final bool isForMusic;

  /// Whether they are muted because they check their sound. See [CheckMicrophone].
  final bool isChecking;

  /// Whether the microphone comes back after that.
  final bool opensAfterCheck;

  final List<CallPerson> people;

  /// What this person shares. In a test call also what the others share. Through a Null9
  /// server, those are only seen by who opens them, in [CallService.watching].
  final List<CallShare> shares;

  /// The [CallPerson.id] and [CallShare.id] of what should be open, but stays closed for
  /// longer than checking its encryption takes.
  final Set<String> overdue;

  /// The [CallPerson.id] of everyone who left this call and is not back. Someone whose
  /// connection was lost is not among them.
  final Set<String> gone;

  /// The call code, such as `01234 56789 01234 56789 01234 56789`. People who see the same
  /// one share the same keys. Null until there are keys.
  final String? code;

  /// Why the call is not known to be private, or null when it is. Whether each person's
  /// sound is encrypted is in [CallPerson.isEncrypted].
  final NotPrivate? notPrivate;
  bool get isPrivate => notPrivate == null;

  /// Why the call ended, when the person did not end it.
  final String? notice;

  final CallWhispers whispers;

  /// Whether a priority speaker talks, so that everyone else is quieter on this device.
  final bool isPriorityHeard;

  /// Set beside [notice] when the call ended because of its encryption.
  final CallTrouble? trouble;

  /// Whether the call is going over to another network now. It is still [CallPhase.inCall].
  final bool isMoving;

  /// Whether the call ended because the connection was lost.
  final bool wasLost;

  /// Whether the call ended because the server took this person out.
  final bool wasTakenOut;

  /// Why the last share ended by itself, or lost its sound. Null once there is another one.
  final String? shareNotice;

  /// Everyone who records the call on their own device. An honest app says so, and the Null9
  /// server passes it on.
  final List<RecordingSign> recordings;

  /// While this device records.
  final OwnRecording? ownRecording;

  /// How the last recording of this device ended, until the next one or the next call.
  final FinishedRecording? lastRecording;

  /// Whether the sound goes along with what this person shares.
  final bool isSharingSound;

  /// Whether what this person shares comes from OBS.
  final bool isStreaming;

  /// What encodes the screen or window that this person shares, where they can choose that.
  final ShareEncoder? shareEncoder;

  /// What it goes out as. Null unless this person chose a newer format.
  final FormatInUse? shareFormat;

  /// How far the cover is that [CallService.cover] asked for.
  final Covering covering;

  /// Whether viewers see only a part of this person's share, as [CallService.zoom] asked.
  final Zooming zooming;

  /// How much of the screen viewers see of this person's share.
  final Framing framing;

  /// Whether an app that covers the screen is open there. See [CallService.coverFor].
  final ScreenCheck check;

  /// The [CallPerson.id] of everyone whose microphone also goes to people who only watch
  /// their share. The media server says so.
  final Set<String> heardByViewers;

  /// What a phone call of this person did to this call.
  final PhoneBreak phone;
}

/// What a phone call took from a call. See [CallService.makeWay].
@immutable
class PhoneBreak {
  const PhoneBreak({
    this.isBusy = false,
    this.wasDeafened = false,
    this.microphone = PhoneMicrophone.asItWas,
    this.isShareHeld = false,
  });

  /// Whether the phone rings or is in use now.
  final bool isBusy;

  /// While [isBusy], whether the person had deafened themselves before.
  final bool wasDeafened;

  final PhoneMicrophone microphone;

  /// Whether a shared screen waits for the person since then.
  final bool isShareHeld;

  @override
  bool operator ==(Object other) =>
      other is PhoneBreak &&
      other.isBusy == isBusy &&
      other.wasDeafened == wasDeafened &&
      other.microphone == microphone &&
      other.isShareHeld == isShareHeld;

  @override
  int get hashCode => Object.hash(isBusy, wasDeafened, microphone, isShareHeld);
}

enum PhoneMicrophone {
  /// Nothing to say about it, also if it was closed before the phone rang.
  asItWas,

  /// The phone call closed it, and the person has not opened it since.
  closed,

  /// It opened by itself just now, because the person chose that.
  openAgain,
}

enum PlacingProblem {
  /// The speaker plays the same in both ears, as many headsets do in a call over Bluetooth.
  oneChannel,

  /// The voices came without room for sides.
  failed,
}

@immutable
class OwnRecording {
  const OwnRecording({
    required this.path,
    required this.hasBegun,
    required this.missing,
  });

  final String path;

  /// False while the others are being told.
  final bool hasBegun;

  /// The ids of those whose app has not said that it shows the sign. They are left out.
  final Set<String> missing;
}

@immutable
class FinishedRecording {
  const FinishedRecording({this.path, this.problem});

  /// The file, which can be played. Null if it ended before there was one.
  final String? path;

  /// Why it ended, when the person did not end it.
  final String? problem;
}

@immutable
class CallPerson {
  const CallPerson({
    required this.id,
    required this.name,
    required this.isMe,
    required this.isMuted,
    required this.isEncrypted,
    this.isConnected = true,
    this.deviceKey,
    this.isTalking = false,
    this.isPlayingSound = false,
    this.isReadingOut = false,
    this.isSilent = false,
    this.volume = 1,
  });

  /// `<user id>:<session id>`, because someone can join from two devices.
  final String id;
  final String name;
  final bool isMe;
  final bool isMuted;

  String get userId => id.split(':').first;

  /// The media server works this out from loudness, without hearing anything. It is only
  /// shown for the person whose keys the sound uses.
  final bool isTalking;

  /// Whether a sound comes from their soundboard. Their app marks it, and a changed app
  /// or the media server could leave that out.
  final bool isPlayingSound;

  /// Whether that sound is a line that they typed, in a computer's voice. This too is only
  /// what their app and the media server say. It can never be true of a microphone.
  final bool isReadingOut;

  /// Whether their encryption can't be checked yet because nothing arrives from them, or
  /// this device's own microphone gives no sound. This never means that they are encrypted.
  /// It is no sign of a problem with the encryption either: with voice activation, nothing
  /// is sent until someone talks.
  final bool isSilent;

  /// How loud they are on this device. 1 is normal.
  final double volume;

  /// False for someone who has the keys of the call but is not on the media server. That
  /// is normal for a moment when someone joins or leaves. If it lasts, they may be
  /// listening in secret.
  final bool isConnected;

  /// The public key of their device in the keys of the call, as text. The same device
  /// keeps it for as long as it is in the call. Null while they have no keys.
  final String? deviceKey;

  /// Whether this app has seen encryption work on everything they send.
  final bool isEncrypted;
}

@immutable
class CallShare {
  const CallShare({
    required this.id,
    required this.name,
    required this.isMine,
    required this.isEncrypted,
  });

  final String id;

  /// Who is sharing.
  final String name;
  final bool isMine;
  final bool isEncrypted;
}

@immutable
class AudioDevice {
  const AudioDevice({required this.id, required this.name});

  final String id;
  final String name;

  static const _systemPrefix = 'default: ';

  /// Whether this stands for whatever the system uses now. Linux lists one like that
  /// first, with the name of the device in use.
  bool get isSystemChoice => name.startsWith(_systemPrefix);

  String get realName =>
      isSystemChoice ? name.substring(_systemPrefix.length) : name;

  /// Whether this device is still among [devices], also when the system now uses another.
  bool isIn(List<AudioDevice> devices) => devices.any(
    (other) => other.id == id || isSystemChoice && other.realName == realName,
  );

  @override
  bool operator ==(Object other) =>
      other is AudioDevice && other.id == id && other.name == name;

  @override
  int get hashCode => Object.hash(id, name);
}

/// What someone plays into a call.
enum SentSound {
  /// From the soundboard.
  board,

  /// A typed line, in a computer's voice.
  line,
}

enum ShareKind { screen, window, stream }

@immutable
class ShareSource {
  const ShareSource({required this.id, required this.name, required this.kind});

  /// What OBS sends. See [CallService.startStream].
  static const obs = ShareSource(
    id: 'obs',
    name: 'Stream from OBS',
    kind: ShareKind.stream,
  );

  final String id;
  final String name;
  final ShareKind kind;
}
