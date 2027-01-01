import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/call_details.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call_check/findings.dart';
import 'package:null9/share_check/upload_check.dart';

CallDetails _way({
  int ping = 24,
  int jitter = 2,
  double? sent = 0.001,
  double? received = 0,
}) => CallDetails(
  ping: Duration(milliseconds: ping),
  received: VoiceWay(lost: received),
  sent: VoiceWay(
    lost: sent,
    jitter: Duration(milliseconds: jitter),
  ),
);

const _fast = UploadSpeed(57200, isAtLeast: true);

/// A check that found nothing wrong, but for what a test changes.
Findings _found({
  bool isPrivate = true,
  bool isReached = true,
  CallDetails? way,
  bool hasWay = true,
  UploadSpeed? upload = _fast,
  double? loudest = 0.4,
  bool isDistorted = false,
  MicrophoneProblem? microphone,
  Heard? heard = Heard.well,
  Network? network,
  bool isPhone = false,
  bool isMuted = false,
  bool isMutedByModerator = false,
  bool isDeafened = false,
  bool maySpeak = true,
}) => Findings(
  maySpeak: maySpeak,
  isPrivate: isPrivate,
  isReached: isReached,
  way: hasWay ? way ?? _way() : null,
  upload: upload,
  loudest: loudest,
  isDistorted: isDistorted,
  microphone: microphone,
  heard: heard,
  network: network,
  isPhone: isPhone,
  isMuted: isMuted,
  isMutedByModerator: isMutedByModerator,
  isDeafened: isDeafened,
);

void main() {
  group('says what is wrong and what to do about', () {
    for (final (what, found, title, text, help) in [
      (
        'someone else in the test',
        _found(isPrivate: false),
        'The check stopped, because it was not private',
        'Someone else was let into it, and Null9 stopped sending at once. '
            'You are still muted. Tell whoever runs this server.',
        Help.unmute,
      ),
      (
        'a server that does not answer',
        _found(isReached: false, hasWay: false, upload: null, heard: null),
        "Null9 can't reach the server",
        'Open any web page. If that fails too, the trouble is your internet '
            'connection. If not, ask whoever runs this server.',
        null,
      ),
      (
        'a system that gives no access',
        _found(microphone: MicrophoneProblem.blocked, loudest: null),
        'Null9 may not use your microphone',
        "Allow it in your system's settings, and check again.",
        Help.openSettings,
      ),
      (
        'access that the person refused',
        _found(microphone: MicrophoneProblem.refused, loudest: null),
        'Null9 may not use your microphone',
        "Allow it in your system's settings, and check again.",
        Help.openSettings,
      ),
      (
        'no microphone',
        _found(microphone: MicrophoneProblem.missing, loudest: null),
        'No microphone is connected',
        'Plug one in, or choose another one.',
        Help.chooseMicrophone,
      ),
      (
        'a microphone that is muted by its own switch',
        _found(loudest: 0),
        'Your microphone sends only silence',
        'Look for a mute button on your headset or its cable.',
        Help.chooseMicrophone,
      ),
      (
        'a mute by a moderator',
        _found(isMuted: true, isMutedByModerator: true),
        'A moderator muted you',
        'Your microphone works. Ask a moderator to let you talk again.',
        null,
      ),
      (
        'a channel where they may not speak',
        _found(isMuted: true, maySpeak: false),
        'You may not speak in this channel',
        'Your microphone works. Ask whoever runs this server to let you.',
        null,
      ),
      (
        'being muted',
        _found(isMuted: true),
        'You are muted in the call',
        'Your microphone works. Unmute, so that the others hear you.',
        Help.unmute,
      ),
      (
        'being muted, when nothing is known of the microphone',
        _found(isMuted: true, loudest: null),
        'You are muted in the call',
        'Unmute, so that the others hear you.',
        Help.unmute,
      ),
      (
        'being deafened',
        _found(isDeafened: true),
        'You are deafened',
        'That is why you hear nobody.',
        Help.undeafen,
      ),
      (
        'a very quiet microphone',
        _found(loudest: 0.05),
        'You are very quiet',
        "Move closer to the microphone, or turn it up in your system's sound "
            'settings.',
        Help.chooseMicrophone,
      ),
      (
        'a microphone that is too loud',
        _found(isDistorted: true),
        'Your voice is distorted',
        "Your microphone is set too loud. Turn it down in your system's sound "
            'settings.',
        Help.chooseMicrophone,
      ),
      (
        'hearing nothing',
        _found(heard: Heard.notAtAll),
        'You did not hear yourself',
        'Turn up the volume, or choose another speaker.',
        Help.chooseSpeaker,
      ),
      (
        'loss on Wi-Fi',
        _found(way: _way(sent: 0.05), network: Network.wifi),
        'Your Wi-Fi loses 5 of 100 packets',
        'Try a network cable, or go closer to your router.',
        null,
      ),
      (
        'loss on the Wi-Fi of a phone',
        _found(way: _way(received: 0.05), network: Network.wifi, isPhone: true),
        'Your Wi-Fi loses 5 of 100 packets',
        'Go closer to your router, or try mobile data.',
        null,
      ),
      (
        'loss on mobile data',
        _found(way: _way(sent: 0.05), network: Network.mobile),
        'Your mobile connection loses 5 of 100 packets',
        'Try Wi-Fi, or a place with better reception.',
        null,
      ),
      (
        'loss on a cable',
        _found(way: _way(sent: 0.05), network: Network.cable),
        'Your connection loses 5 of 100 packets',
        'Restart your router. If it stays, ask your internet provider.',
        null,
      ),
      (
        'loss on a network of an unknown kind',
        _found(way: _way(sent: 0.05)),
        'Your connection loses 5 of 100 packets',
        'Restart your router. If it stays, ask your internet provider.',
        null,
      ),
      (
        'a slow upload',
        _found(upload: const UploadSpeed(150)),
        'Your upload is too slow',
        'Stop what else is uploading, such as a backup or a stream.',
        null,
      ),
      (
        'uneven packets',
        _found(way: _way(jitter: 40)),
        'Your connection is uneven',
        'Others hear you with gaps. Stop large downloads, or try a network '
            'cable.',
        null,
      ),
      (
        'a long way',
        _found(way: _way(ping: 250)),
        'Your way to the server is long',
        'Others hear you a quarter of a second late or more. If you use a '
            'VPN, try it without.',
        null,
      ),
      (
        'a voice that came back badly',
        _found(heard: Heard.badly),
        'Your speakers may be the reason',
        'Headphones over Bluetooth sound worse while their microphone is in '
            'use. Choose another microphone or speaker.',
        Help.chooseSpeaker,
      ),
      (
        'nothing',
        _found(),
        'All is well on your side',
        'If someone still sounds bad, the trouble may be at their end. Ask '
            'them to run this check.',
        null,
      ),
    ]) {
      test(what, () {
        expect(found.first, (title: title, text: text, help: help));
      });
    }
  });

  test('says how much was lost on the worse of the two ways', () {
    final found = _found(way: _way(sent: 0.03, received: 0.078));
    expect(found.first.title, 'Your connection loses 8 of 100 packets');
  });

  group('says that all is well only if it measured all:', () {
    for (final (what, found, text) in [
      (
        'the microphone',
        _found(loudest: null),
        "Null9 couldn't check your microphone. Check again in a moment.",
      ),
      (
        'the way',
        _found(hasWay: false),
        "Null9 couldn't check whether your voice gets lost on the way. Check "
            'again in a moment.',
      ),
      (
        'only one direction',
        _found(way: _way(received: null)),
        "Null9 couldn't check whether your voice gets lost on the way. Check "
            'again in a moment.',
      ),
      (
        'the upload',
        _found(upload: null),
        "Null9 couldn't check your upload. Check again in a moment.",
      ),
      (
        'the speaker',
        _found(heard: null),
        "Null9 couldn't check your speaker. Check again in a moment.",
      ),
      (
        'several',
        _found(loudest: null, upload: null, heard: null),
        "Null9 couldn't check your microphone, your upload and your speaker. "
            'Check again in a moment.',
      ),
    ]) {
      test(what, () {
        expect(found.troubles, isEmpty);
        expect(found.first.title, 'Nothing wrong so far');
        expect(found.first.text, text);
      });
    }
  });

  test('normal numbers are no trouble', () {
    for (final found in [
      _found(loudest: 0.07),
      _found(way: _way(sent: 0.019, received: 0.019)),
      _found(way: _way(ping: 249, jitter: 39)),
      _found(upload: const UploadSpeed(216)),
    ]) {
      expect(found.troubles, isEmpty);
    }
  });

  test('a channel that needs more upload has a higher limit', () {
    const found = Findings(upload: UploadSpeed(400), voiceKbps: 268);
    expect(found.troubles, [Trouble.slowUpload]);
  });

  test('puts first what others notice most', () {
    final found = _found(
      loudest: 0.03,
      heard: Heard.badly,
      way: _way(ping: 400, jitter: 60, sent: 0.2),
      upload: const UploadSpeed(100),
      isDeafened: true,
      isMuted: true,
    );
    expect(found.troubles, [
      Trouble.muted,
      Trouble.deafened,
      Trouble.quiet,
      Trouble.lost,
      Trouble.slowUpload,
      Trouble.uneven,
      Trouble.far,
    ]);
  });

  test('a check that was not private says nothing else', () {
    final found = _found(isPrivate: false, isReached: false, loudest: 0);
    expect(found.troubles, [Trouble.notPrivate]);
  });

  test('without a server, still says what is wrong with the microphone', () {
    final found = _found(
      isReached: false,
      hasWay: false,
      upload: null,
      heard: null,
      loudest: 0,
    );
    expect(found.troubles, [Trouble.unreachable, Trouble.silent]);
  });

  group('the text to copy', () {
    String copy(Findings found) => found.copied(
      at: DateTime(2026, 12, 30, 14, 3),
      system: 'Windows 11',
      version: '0.6.0',
    );

    test('has the sentences, the numbers, the system and the version', () {
      expect(
        copy(
          _found(
            way: _way(sent: 0.062, received: 0.001),
            network: Network.wifi,
            upload: const UploadSpeed(150),
            loudest: 0.09,
          ),
        ),
        'Null9 check, 30 Dec 2026, 14:03\n'
        'Your Wi-Fi loses 6 of 100 packets.\n'
        'Your upload is too slow.\n'
        'Microphone: -21 dB\n'
        'Loss: sending 6.2%, receiving 0.1%\n'
        'Ping: 24 ms. Jitter: 2 ms\n'
        'Upload: 150 kbps\n'
        'Speakers: heard\n'
        'Windows 11, Null9 0.6.0',
      );
    });

    test('says what was not measured', () {
      expect(
        copy(const Findings(isReached: false)),
        'Null9 check, 30 Dec 2026, 14:03\n'
        "Null9 can't reach the server.\n"
        'Microphone: not checked\n'
        'Loss: sending not checked, receiving not checked\n'
        'Ping: not checked. Jitter: not checked\n'
        'Upload: not checked\n'
        'Speakers: not checked\n'
        'Windows 11, Null9 0.6.0',
      );
    });

    test('says when all is well, and what is only a lower limit', () {
      expect(copy(_found()), contains('\nAll is well on your side.\n'));
      expect(copy(_found()), contains('\nUpload: at least 57 Mbps\n'));
    });

    test('says what the person heard, and that a microphone is silent', () {
      expect(
        copy(_found(heard: Heard.badly)),
        contains('Speakers: heard badly'),
      );
      expect(
        copy(_found(heard: Heard.notAtAll)),
        contains('Speakers: not heard'),
      );
      expect(copy(_found(loudest: 0)), contains('Microphone: silent'));
    });
  });

  group('how loud a sentence was', () {
    test('does not count one click', () {
      expect(loudestOf([0.01, 0.9, 0.8, 0.03, 0.02, 0]), 0.03);
    });
    test('is not known from almost nothing', () {
      expect(loudestOf([0.5, 0.5]), isNull);
    });
  });

  group('says in a few words what came out of', () {
    PartResult of(CheckPart part, Findings findings) => findings.of(part);

    test('the microphone', () {
      const part = CheckPart.microphone;
      expect(of(part, _found()), (words: 'Fine', isBad: false));
      expect(of(part, _found(loudest: 0.03)), (
        words: 'Very quiet',
        isBad: true,
      ));
      expect(of(part, _found(loudest: null)), (
        words: 'Not checked',
        isBad: null,
      ));
    });

    test('the way to the server', () {
      const part = CheckPart.way;
      expect(of(part, _found()), (words: 'Fine', isBad: false));
      expect(of(part, _found(isReached: false)), (
        words: 'No answer',
        isBad: true,
      ));
      expect(of(part, _found(hasWay: false)), (
        words: 'Partly checked',
        isBad: null,
      ));
    });

    test('the speaker', () {
      const part = CheckPart.hearing;
      expect(of(part, _found()), (words: 'Fine', isBad: false));
      expect(of(part, _found(heard: Heard.notAtAll)), (
        words: 'Not heard',
        isBad: true,
      ));
      expect(of(part, _found(heard: null)).isBad, isNull);
    });
  });
}
