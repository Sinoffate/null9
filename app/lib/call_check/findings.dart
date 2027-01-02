import 'dart:math';

import 'package:flutter/foundation.dart';

import '../call/call_details.dart';
import '../call/call_service.dart';
import '../call/voice_sound.dart';
import '../share_check/upload_check.dart';

/// What the person said about the sentence that came back.
enum Heard { well, badly, notAtAll }

/// How this device gets to the internet.
enum Network { wifi, cable, mobile }

/// What a button beside the advice does. Nothing changes until someone presses it.
enum Help { unmute, undeafen, openSettings, chooseMicrophone, chooseSpeaker }

/// What can be wrong. What others notice most comes first.
enum Trouble {
  notPrivate,
  unreachable,
  noAccess,
  noMicrophone,
  silent,
  mutedByModerator,
  mayNotSpeak,
  muted,
  deafened,
  quiet,
  distorted,
  unheard,
  lost,
  slowUpload,
  uneven,
  far,
  badSpeaker,
}

/// What the check looks at, in this order.
enum CheckPart {
  microphone('Microphone'),
  way('The way to the server'),
  hearing('What you hear');

  const CheckPart(this.title);

  final String title;
}

/// [isBad] is null for what was not checked.
typedef PartResult = ({String words, bool? isBad});

typedef Advice = ({String title, String text, Help? help});

/// What a check for bad sound measured on this device. Null is what it could not measure.
///
/// It stays on this device. It holds no names or addresses, and no names of devices either,
/// because people name those after themselves.
@immutable
class Findings {
  const Findings({
    this.isPrivate = true,
    this.isReached = true,
    this.way,
    this.upload,
    this.voiceKbps = _normalVoice,
    this.loudest,
    this.isDistorted = false,
    this.microphone,
    this.heard,
    this.network,
    this.isPhone = false,
    this.isMuted = false,
    this.isMutedByModerator = false,
    this.maySpeak = true,
    this.isDeafened = false,
  });

  /// False when anyone else was in the test.
  final bool isPrivate;

  /// Whether the server answers.
  final bool isReached;

  /// To the media server and back, during the test.
  final CallDetails? way;
  final UploadSpeed? upload;

  /// What a voice needs in the channel of the call. See [VoiceSound.kbpsSent].
  final int voiceKbps;

  /// From 0 to 1. See [loudestOf].
  final double? loudest;
  final bool isDistorted;
  final MicrophoneProblem? microphone;
  final Heard? heard;
  final Network? network;
  final bool isPhone;

  /// Whether their roles let them talk where they are.
  final bool maySpeak;

  /// These three are from before the check, which mutes the person itself.
  final bool isMuted;
  final bool isMutedByModerator;
  final bool isDeafened;

  /// The same, once the person has said what they heard.
  Findings withHeard(Heard heard) => Findings(
    isPrivate: isPrivate,
    isReached: isReached,
    way: way,
    upload: upload,
    voiceKbps: voiceKbps,
    loudest: loudest,
    isDistorted: isDistorted,
    microphone: microphone,
    heard: heard,
    network: network,
    isPhone: isPhone,
    isMuted: isMuted,
    isMutedByModerator: isMutedByModerator,
    maySpeak: maySpeak,
    isDeafened: isDeafened,
  );

  static const _normalVoice = 108;

  // The numbers for the microphone were tried with recordings, see
  // `docs/voice-settings.md`. Those for the way are the ones of [CallDetails.problem].
  static const _silence = 0.005;
  static const _quiet = 0.07;
  static const _loss = 0.02;
  static const _uneven = Duration(milliseconds: 40);
  static const _far = Duration(milliseconds: 250);

  /// Lost packets are sent again, and other programs need some of it too.
  static const _uploadForVoice = 2;

  double? get _lost => switch ((way?.sent.lost, way?.received.lost)) {
    (final sent?, final received?) => max(sent, received),
    (final sent, final received) => sent ?? received,
  };

  Duration? get _jitter => switch ((way?.sent.jitter, way?.received.jitter)) {
    (final sent?, final received?) => sent > received ? sent : received,
    (final sent, final received) => sent ?? received,
  };

  List<Trouble> get troubles => isPrivate
      ? [
          if (!isReached) Trouble.unreachable,
          ...switch (microphone) {
            null || MicrophoneProblem.listens => const [],
            MicrophoneProblem.missing => const [Trouble.noMicrophone],
            _ => const [Trouble.noAccess],
          },
          if ((loudest ?? 1) < _silence) Trouble.silent,
          if (isMutedByModerator)
            Trouble.mutedByModerator
          else if (!maySpeak)
            Trouble.mayNotSpeak
          else if (isMuted)
            Trouble.muted,
          if (isDeafened) Trouble.deafened,
          if (loudest case final loudest?
              when loudest >= _silence && loudest < _quiet)
            Trouble.quiet,
          if (isDistorted) Trouble.distorted,
          if (heard == Heard.notAtAll) Trouble.unheard,
          if ((_lost ?? 0) >= _loss) Trouble.lost,
          if (upload case UploadSpeed(:final kbps, isAtLeast: false)
              when kbps < _uploadForVoice * voiceKbps)
            Trouble.slowUpload,
          if ((_jitter ?? Duration.zero) >= _uneven) Trouble.uneven,
          if ((way?.ping ?? Duration.zero) >= _far) Trouble.far,
          if (_isBadForNoReason) Trouble.badSpeaker,
        ]
      : const [Trouble.notPrivate];

  /// Only when nothing else explains what the person heard.
  bool get _isBadForNoReason =>
      heard == Heard.badly &&
      isReached &&
      !isDistorted &&
      (loudest ?? 1) >= _quiet &&
      (_lost ?? 0) < _loss &&
      (_jitter ?? Duration.zero) < _uneven;

  /// The one thing to say on top.
  Advice get first => switch (troubles) {
    [final first, ...] => adviceOn(first),
    _ => _allWell,
  };

  Advice get _allWell {
    final unknown = [
      if (loudest == null) 'your microphone',
      if (!_isWayKnown) 'whether your voice gets lost on the way',
      if (upload == null) 'your upload',
      if (heard == null) 'your speaker',
    ];
    if (unknown.isEmpty) {
      return (
        title: 'All is well on your side',
        text:
            'If someone still sounds bad, the trouble may be at their end. '
            'Ask them to run this check.',
        help: null,
      );
    }
    final last = unknown.removeLast();
    final what = unknown.isEmpty ? last : '${unknown.join(', ')} and $last';
    return (
      title: 'Nothing wrong so far',
      text: "Null9 couldn't check $what. Check again in a moment.",
      help: null,
    );
  }

  /// What to say about one of the [troubles].
  Advice adviceOn(Trouble trouble) => switch (trouble) {
    Trouble.notPrivate => (
      title: 'The check stopped, because it was not private',
      text:
          'Someone else was let into it, and Null9 stopped sending at once. '
          'You are still muted. Tell whoever runs this server.',
      help: Help.unmute,
    ),
    Trouble.unreachable => (
      title: "Null9 can't reach the server",
      text:
          'Open any web page. If that fails too, the trouble is your internet '
          'connection. If not, ask whoever runs this server.',
      help: null,
    ),
    Trouble.noAccess => (
      title: 'Null9 may not use your microphone',
      text: "Allow it in your system's settings, and check again.",
      help: Help.openSettings,
    ),
    Trouble.noMicrophone => (
      title: 'No microphone is connected',
      text: 'Plug one in, or choose another one.',
      help: Help.chooseMicrophone,
    ),
    Trouble.silent => (
      title: 'Your microphone sends only silence',
      text: 'Look for a mute button on your headset or its cable.',
      help: Help.chooseMicrophone,
    ),
    Trouble.mutedByModerator => (
      title: 'A moderator muted you',
      text: '${_worksIfKnown}Ask a moderator to let you talk again.',
      help: null,
    ),
    Trouble.mayNotSpeak => (
      title: 'You may not speak in this channel',
      text: '${_worksIfKnown}Ask whoever runs this server to let you.',
      help: null,
    ),
    Trouble.muted => (
      title: 'You are muted in the call',
      text: '${_worksIfKnown}Unmute, so that the others hear you.',
      help: Help.unmute,
    ),
    Trouble.deafened => (
      title: 'You are deafened',
      text: 'That is why you hear nobody.',
      help: Help.undeafen,
    ),
    Trouble.quiet => (
      title: 'You are very quiet',
      text:
          "Move closer to the microphone, or turn it up in your system's "
          'sound settings.',
      help: Help.chooseMicrophone,
    ),
    Trouble.distorted => (
      title: 'Your voice is distorted',
      text:
          "Your microphone is set too loud. Turn it down in your system's "
          'sound settings.',
      help: Help.chooseMicrophone,
    ),
    Trouble.unheard => (
      title: 'You did not hear yourself',
      text: 'Turn up the volume, or choose another speaker.',
      help: Help.chooseSpeaker,
    ),
    Trouble.lost => (
      title:
          '${switch (network) {
            Network.wifi => 'Your Wi-Fi',
            Network.mobile => 'Your mobile connection',
            _ => 'Your connection',
          }} loses $_lostOf100 of 100 packets',
      text: switch (network) {
        Network.wifi when isPhone =>
          'Go closer to your router, or try mobile data.',
        Network.wifi => 'Try a network cable, or go closer to your router.',
        Network.mobile => 'Try Wi-Fi, or a place with better reception.',
        _ => 'Restart your router. If it stays, ask your internet provider.',
      },
      help: null,
    ),
    Trouble.slowUpload => (
      title: 'Your upload is too slow',
      text: 'Stop what else is uploading, such as a backup or a stream.',
      help: null,
    ),
    Trouble.uneven => (
      title: 'Your connection is uneven',
      text:
          'Others hear you with gaps. Stop large downloads, or try a network '
          'cable.',
      help: null,
    ),
    Trouble.far => (
      title: 'Your way to the server is long',
      text:
          'Others hear you a quarter of a second late or more. If you use a '
          'VPN, try it without.',
      help: null,
    ),
    Trouble.badSpeaker => (
      title: 'Your speakers may be the reason',
      text:
          'Headphones over Bluetooth sound worse while their microphone is in '
          'use. Choose another microphone or speaker.',
      help: Help.chooseSpeaker,
    ),
  };

  String get _worksIfKnown =>
      (loudest ?? 0) >= _quiet ? 'Your microphone works. ' : '';

  /// What to say about [part] in a few words.
  PartResult of(CheckPart part) {
    final found = troubles;
    PartResult? first(Map<Trouble, String> words) =>
        switch (found.where(words.containsKey).firstOrNull) {
          final trouble? => (words: words[trouble]!, isBad: true),
          null => null,
        };
    PartResult known(bool isKnown) => (
      words: isKnown ? 'Fine' : 'Not checked',
      isBad: isKnown ? false : null,
    );
    return switch (part) {
      CheckPart.microphone =>
        first(const {
              Trouble.noAccess: 'Not allowed',
              Trouble.noMicrophone: 'None',
              Trouble.silent: 'Silent',
              Trouble.quiet: 'Very quiet',
              Trouble.distorted: 'Distorted',
            }) ??
            known(loudest != null),
      CheckPart.way =>
        first({
              Trouble.unreachable: 'No answer',
              Trouble.lost: '$_lostOf100 of 100 lost',
              Trouble.slowUpload: 'Slow upload',
              Trouble.uneven: 'Uneven',
              Trouble.far: 'Long',
            }) ??
            (_isWayKnown || upload == null
                ? known(_isWayKnown && upload != null)
                : (words: 'Partly checked', isBad: null)),
      CheckPart.hearing => switch (heard) {
        null => known(false),
        Heard.well => known(true),
        Heard.badly => (words: 'Badly', isBad: true),
        Heard.notAtAll => (words: 'Not heard', isBad: true),
      },
    };
  }

  bool get _isWayKnown => way?.sent.lost != null && way?.received.lost != null;

  int get _lostOf100 => (100 * (_lost ?? 0)).round();

  /// The result as text, for someone who wants to send it to a person who helps them.
  String copied({
    required DateTime at,
    required String system,
    required String version,
  }) {
    const unknown = 'not checked';
    String percent(double? part) =>
        part == null ? unknown : '${(100 * part).toStringAsFixed(1)}%';
    String ms(Duration? time) =>
        time == null ? unknown : '${time.inMilliseconds} ms';
    final time =
        '${at.hour.toString().padLeft(2, '0')}:'
        '${at.minute.toString().padLeft(2, '0')}';
    final found = troubles;
    return [
      'Null9 check, ${at.day} ${_months[at.month - 1]} ${at.year}, $time',
      if (found.isEmpty) '${first.title}.',
      for (final trouble in found) '${adviceOn(trouble).title}.',
      'Microphone: ${switch (loudest) {
        null => unknown,
        final loudest when loudest < _silence => 'silent',
        final loudest => '${(20 * log(loudest) / ln10).round()} dB',
      }}',
      'Loss: sending ${percent(way?.sent.lost)}, '
          'receiving ${percent(way?.received.lost)}',
      'Ping: ${ms(way?.ping)}. Jitter: ${ms(_jitter)}',
      'Upload: ${switch (upload) {
        null => unknown,
        UploadSpeed(:final kbps, :final isAtLeast) => '${isAtLeast ? 'at least ' : ''}${_speed(kbps)}',
      }}',
      'Speakers: ${switch (heard) {
        null => unknown,
        Heard.well => 'heard',
        Heard.badly => 'heard badly',
        Heard.notAtAll => 'not heard',
      }}',
      '$system, Null9 $version',
    ].join('\n');
  }

  static String _speed(int kbps) => kbps < 1000
      ? '$kbps kbps'
      : '${(kbps / 1000).toStringAsFixed(kbps < 9950 ? 1 : 0)} Mbps';

  static const _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
}

/// How loud a sentence was at its loudest, from [levels] of 20 to 50 ms each. The two loudest
/// ones can be a click, so they don't count. Null when there was almost nothing to measure.
double? loudestOf(Iterable<double> levels) {
  final sorted = levels.toList()..sort();
  return sorted.length < 3 ? null : sorted[sorted.length - 3];
}
