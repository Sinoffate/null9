// Watches H.264 and AV1 streams of this computer's screen, and looks at who decodes them. Build it
// with our own build of WebRTC, and with NULL9_TEST_DECODE_ON_PROCESSOR=1 where there is no graphics
// card. native/hw_watch/README.md says more.
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:integration_test/integration_test.dart';
import 'package:null9/call/card_decoding.dart';
import 'package:null9/state/settings.dart';

import '../test/fake_settings_store.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Future<int> programs() async {
    final list = await Process.run('tasklist', [
      '/fi',
      'imagename eq null9-decode.exe',
      '/fo',
      'csv',
      '/nh',
    ]);
    return 'null9-decode.exe'.allMatches('${list.stdout}').length;
  }

  testWidgets('the switch says who decodes a stream', (tester) async {
    // Something that moves, or there would be few pictures.
    await tester.pumpWidget(const _Moving());
    final settings = Settings(FakeSettingsStore());

    final screens = await desktopCapturer.getSources(
      types: [SourceType.Screen],
    );
    final stream = await navigator.mediaDevices.getDisplayMedia({
      'video': {
        'deviceId': {'exact': screens.first.id},
        'mandatory': {'frameRate': 15.0},
      },
    });
    addTearDown(stream.dispose);
    final codecs = (await getRtpSenderCapabilities('video')).codecs!;

    Future<RTCPeerConnection> watch([String format = 'h264']) async {
      final sender = await createPeerConnection({});
      final receiver = await createPeerConnection({});
      addTearDown(sender.dispose);
      addTearDown(receiver.dispose);
      sender.onIceCandidate = receiver.addCandidate;
      receiver.onIceCandidate = sender.addCandidate;
      final transceiver = await sender.addTransceiver(
        track: stream.getVideoTracks().first,
        init: RTCRtpTransceiverInit(direction: TransceiverDirection.SendOnly),
      );
      await transceiver.setCodecPreferences([
        for (final codec in codecs)
          if (codec.mimeType.toLowerCase() == 'video/$format') codec,
      ]);
      final offer = await sender.createOffer();
      await sender.setLocalDescription(offer);
      await receiver.setRemoteDescription(offer);
      final answer = await receiver.createAnswer();
      await receiver.setLocalDescription(answer);
      await sender.setRemoteDescription(answer);
      return receiver;
    }

    /// Waits until the card, or the processor, has decoded some more pictures.
    Future<void> expectDecoder(
      RTCPeerConnection receiver, {
      required bool isCard,
    }) async {
      final deadline = DateTime.now().add(const Duration(seconds: 30));
      int? first;
      Object? last;
      while (DateTime.now().isBefore(deadline)) {
        await tester.pump(const Duration(milliseconds: 100));
        for (final report in await receiver.getStats()) {
          if (report.type != 'inbound-rtp') continue;
          final values = last = report.values;
          final frames = (values['framesDecoded'] as num?)?.toInt() ?? 0;
          if (frames == 0 || values['powerEfficientDecoder'] != isCard) {
            first = null;
          } else if (frames >= (first ??= frames) + 20) {
            return;
          }
        }
      }
      fail('Not decoded by the ${isCard ? 'card' : 'processor'}: $last');
    }

    // Nothing has allowed it yet.
    final before = await watch();
    await expectDecoder(before, isCard: false);
    expect(await programs(), 0);

    final decoding = CardDecoding.here;
    expect(decoding, isNotNull, reason: 'this build has no opening for it');
    decoding!.follow(settings);
    final watched = await watch();
    await expectDecoder(watched, isCard: true);
    expect(await programs(), 1);

    // In the middle of the stream.
    CardDecoding.want(settings, false);
    await expectDecoder(watched, isCard: false);
    expect(await programs(), 0);
    final after = await watch();
    await expectDecoder(after, isCard: false);
    expect(await programs(), 0);

    CardDecoding.want(settings, true);
    final again = await watch();
    await expectDecoder(again, isCard: true);

    // When the program ends in the middle of a stream, the processor goes on.
    await Process.run('taskkill', ['/f', '/im', 'null9-decode.exe']);
    await expectDecoder(again, isCard: false);

    // Without a graphics card, the program can't decode AV1, and the processor does. With one,
    // either may be right.
    if (Platform.environment['NULL9_TEST_DECODE_ON_PROCESSOR'] == '1') {
      await expectDecoder(await watch('av1'), isCard: false);
    }

    for (final track in stream.getTracks()) {
      await track.stop();
    }
  }, skip: !Platform.isWindows);
}

class _Moving extends StatefulWidget {
  const _Moving();

  @override
  State<_Moving> createState() => _MovingState();
}

class _MovingState extends State<_Moving> with SingleTickerProviderStateMixin {
  late final _turns = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 2),
  )..repeat();

  @override
  void dispose() {
    _turns.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: const Color(0xFFFFFFFF),
    child: Center(
      child: RotationTransition(
        turns: _turns,
        child: const SizedBox.square(
          dimension: 300,
          child: ColoredBox(color: Color(0xFF3060C0)),
        ),
      ),
    ),
  );
}
