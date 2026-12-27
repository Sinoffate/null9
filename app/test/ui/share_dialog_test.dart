import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/share_support.dart';
import 'package:null9/share_check/upload_check.dart';
import 'package:null9/ui/share_dialog.dart';

import '../fake_call_service.dart';

void main() {
  late FakeCallService calls;
  late List<int> sent;

  /// Holds back the server's answers until it completes.
  late Completer<void> hold;
  late bool isStopped;
  ShareChoice? choice;

  setUp(() {
    calls = FakeCallService();
    calls.state.value = const CallState(phase: CallPhase.inCall);
    sent = [];
    isStopped = false;
    choice = null;
  });

  Future<void> send(
    int size,
    Stream<List<int>> content, {
    required Future<void> stopped,
  }) async {
    sent.add(size);
    unawaited(stopped.then((_) => isStopped = true));
    await Future.any([
      hold.future,
      stopped.then((_) => throw ApiException.offline),
    ]);
    throw const ApiException(ApiProblem.notFound, 'Not found.');
  }

  Future<void> open(
    WidgetTester tester, {
    SendTest? sendTest,
    bool? startsWithSound,
    EncoderChoice? startsWithEncoder,
    bool encodesWithSound = true,
    bool? maySpeak,
    bool offersStream = false,
  }) async {
    hold = Completer<void>();
    tester.view.physicalSize = const Size(1200, 1200);
    tester.view.devicePixelRatio = 1;
    tester.view.display.size = const Size(2560, 1440);
    addTearDown(tester.view.reset);
    addTearDown(tester.view.display.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => choice = await showDialog<ShareChoice>(
              context: context,
              builder: (_) => ShareDialog(
                calls: calls,
                startsWithSound: startsWithSound,
                startsWithEncoder: startsWithEncoder,
                encodesWithSound: encodesWithSound,
                maySpeak: maySpeak,
                offersStream: offersStream,
                sendTest: sendTest,
              ),
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  Finder field(String label) => find.widgetWithText(TextField, label);
  String textOf(WidgetTester tester, String label) =>
      tester.widget<TextField>(field(label)).controller!.text;

  Future<void> share(WidgetTester tester) async {
    await tester.tap(find.text('Notes'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Share Notes'));
    await tester.pumpAndSettle();
  }

  testWidgets('offers safe settings at once and shares without waiting', (
    tester,
  ) async {
    await open(tester, sendTest: send);
    expect(find.textContaining('Checking your upload speed'), findsOneWidget);
    expect(textOf(tester, 'Frames per second'), '30');
    expect(textOf(tester, 'Picture height'), '1080');
    await share(tester);
    expect(
      (choice?.source.id, choice?.frameRate, choice?.height),
      ('7', 30, 1080),
    );
    expect(choice?.maxKbps, 8000);
  });

  testWidgets('closing the window stops the check', (tester) async {
    await open(tester, sendTest: send);
    expect(sent, [0]);
    expect(isStopped, isFalse);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(isStopped, isTrue);
    await tester.pump(const Duration(seconds: 10));
    expect(sent, [0]);
  });

  testWidgets('a call in trouble stops the check', (tester) async {
    await open(tester, sendTest: send);
    calls.state.value = const CallState(phase: CallPhase.reconnecting);
    await tester.pumpAndSettle();
    expect(isStopped, isTrue);
    expect(find.textContaining('could not be checked'), findsOneWidget);
  });

  testWidgets('keeps what the person typed, until they want the advice', (
    tester,
  ) async {
    await open(tester, sendTest: send);
    expect(find.text('Use recommended'), findsNothing);
    await tester.enterText(field('Frames per second'), '144');
    hold.complete();
    await tester.pumpAndSettle();
    expect(find.textContaining('could not be checked'), findsOneWidget);
    await tester.tap(find.text('Sharp text, for code and documents'));
    await tester.pumpAndSettle();
    expect(textOf(tester, 'Frames per second'), '144');

    await tester.tap(find.text('Use recommended'));
    await tester.pumpAndSettle();
    expect(textOf(tester, 'Frames per second'), isNot('144'));

    await tester.enterText(field('Frames per second'), '144');
    await share(tester);
    expect(choice?.frameRate, 144);
    expect(choice?.maxKbps, isNull);
  });

  testWidgets('checks again only when asked', (tester) async {
    await open(tester, sendTest: send);
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, 'Check again'))
          .onPressed,
      isNull,
    );
    hold.complete();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(minutes: 5));
    expect(sent, [0]);
    await tester.tap(find.text('Check again'));
    await tester.pumpAndSettle();
    expect(sent, [0, 0]);
  });

  testWidgets('a slow upload lowers the settings', (tester) async {
    var tests = 0;
    await open(
      tester,
      // Three to learn the distance, and one at 2 Mbps.
      sendTest: (size, content, {required stopped}) async {
        if (++tests > 4) {
          throw const ApiException(ApiProblem.tooFast, 'Slow down.');
        }
      },
    );
    expect(find.textContaining('at least 2.0 Mbps'), findsOneWidget);
    expect(find.textContaining('room to spare'), findsOneWidget);
    expect(textOf(tester, 'Picture height'), '360');
    expect(textOf(tester, 'Frames per second'), '30');
    await share(tester);
    expect(choice?.maxKbps, 1400);
  });

  group('sound', () {
    const title = 'Share sound too';
    Finder about(String words) => find.textContaining(words);

    testWidgets('is off until it is switched on, and says what is heard', (
      tester,
    ) async {
      await open(tester, startsWithSound: false);
      expect(
        tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isFalse,
      );
      expect(about('everything that this computer plays'), findsOneWidget);
      await tester.tap(find.text('Notes'));
      await tester.pumpAndSettle();
      expect(about('the program of this window'), findsOneWidget);
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
      await share(tester);
      expect(choice?.withSound, isTrue);
    });

    testWidgets('starts as it was left', (tester) async {
      await open(tester, startsWithSound: true);
      await share(tester);
      expect(choice?.withSound, isTrue);
    });

    testWidgets('of a window is everything where the desktop offers it', (
      tester,
    ) async {
      calls = FakeCallService(
        shareSupport: const ShareSupport(
          screens: true,
          windows: true,
          desktopOffers: true,
          sound: true,
        ),
      )..state.value = const CallState(phase: CallPhase.inCall);
      await open(tester, startsWithSound: true);
      await tester.tap(find.text('Notes'));
      await tester.pumpAndSettle();
      expect(about('everything that this computer plays'), findsOneWidget);
    });

    testWidgets('is not offered where it can not be sent', (tester) async {
      await open(tester);
      expect(find.text(title), findsNothing);
      await share(tester);
      expect(choice?.withSound, isNull);
    });

    testWidgets('is not offered to someone who may not speak', (tester) async {
      await open(tester, startsWithSound: true);
      expect(find.text(title), findsOneWidget);
      calls.state.value = const CallState(
        phase: CallPhase.inCall,
        maySpeak: false,
      );
      await tester.pumpAndSettle();
      expect(find.text(title), findsNothing);
      await share(tester);
      expect(choice?.withSound, isNull);
    });

    testWidgets('of a stream goes by its channel, not by the call', (
      tester,
    ) async {
      await open(tester, startsWithSound: true, maySpeak: false);
      expect(find.text(title), findsNothing);
      await share(tester);
      expect(choice?.withSound, isNull);

      calls.state.value = const CallState(
        phase: CallPhase.inCall,
        maySpeak: false,
      );
      await open(tester, startsWithSound: true, maySpeak: true);
      expect(find.text(title), findsOneWidget);
    });
  });

  group('encoder', () {
    final encoders = find.byType(DropdownButtonFormField<ShareEncoder>);
    final presets = find.byType(DropdownButtonFormField<int>);

    Future<void> pick(WidgetTester tester, Finder list, String item) async {
      await tester.ensureVisible(list);
      await tester.tap(list);
      await tester.pumpAndSettle();
      await tester.tap(find.text(item).last);
      await tester.pumpAndSettle();
    }

    testWidgets('of the graphics card is used unless they choose', (
      tester,
    ) async {
      calls.encoders = [ShareEncoder.nvenc, ShareEncoder.card];
      await open(tester, startsWithEncoder: const EncoderChoice());
      expect(find.text('Automatic (NVIDIA NVENC)'), findsOneWidget);
      expect(
        find.text('P5, the best picture (same as P6 and P7)'),
        findsOneWidget,
      );
      expect(textOf(tester, 'Frames per second'), '60');
      await share(tester);
      expect(choice?.encoder, const EncoderChoice());
    });

    testWidgets('and its preset can be chosen', (tester) async {
      calls.encoders = [ShareEncoder.nvenc, ShareEncoder.card];
      await open(tester, startsWithEncoder: const EncoderChoice());
      await pick(tester, encoders, 'NVIDIA NVENC');
      await pick(tester, presets, 'P3');
      await share(tester);
      expect(choice?.encoder, const EncoderChoice(ShareEncoder.nvenc, 3));
    });

    testWidgets('has presets only for NVENC', (tester) async {
      calls.encoders = [ShareEncoder.nvenc, ShareEncoder.card];
      await open(tester, startsWithEncoder: const EncoderChoice());
      await pick(tester, encoders, 'AMD or Intel graphics');
      expect(presets, findsNothing);
      expect(textOf(tester, 'Frames per second'), '60');
      await pick(tester, encoders, 'Processor');
      expect(presets, findsNothing);
      expect(textOf(tester, 'Frames per second'), '30');
      await share(tester);
      expect(choice?.encoder?.encoder, ShareEncoder.processor);
    });

    testWidgets('starts as it was left, if it is still there', (tester) async {
      calls.encoders = [ShareEncoder.card];
      const left = EncoderChoice(ShareEncoder.nvenc, 2);
      await open(tester, startsWithEncoder: left);
      expect(find.text('Automatic (AMD or Intel graphics)'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      calls.encoders = [ShareEncoder.nvenc];
      await open(tester, startsWithEncoder: left);
      expect(find.text('P2'), findsOneWidget);
      await share(tester);
      expect(choice?.encoder, left);
    });

    testWidgets('is not offered without one on the card', (tester) async {
      await open(tester, startsWithEncoder: const EncoderChoice());
      expect(encoders, findsNothing);
      await share(tester);
      expect(choice?.encoder, isNull);
    });

    testWidgets('is the processor where sound goes along without the card', (
      tester,
    ) async {
      calls.encoders = [ShareEncoder.nvenc];
      await open(
        tester,
        startsWithSound: false,
        startsWithEncoder: const EncoderChoice(ShareEncoder.nvenc, 3),
        encodesWithSound: false,
      );
      expect(encoders, findsOneWidget);
      final sound = find.widgetWithText(SwitchListTile, 'Share sound too');
      await tester.tap(sound);
      await tester.pumpAndSettle();
      expect(encoders, findsNothing);
      expect(
        find.textContaining('With sound, the processor encodes a stream.'),
        findsOneWidget,
      );
      expect(textOf(tester, 'Frames per second'), '30');
      await tester.tap(sound);
      await tester.pumpAndSettle();
      expect(find.text('P3'), findsOneWidget);
      expect(textOf(tester, 'Frames per second'), '60');
    });

    testWidgets('is not offered in a test call', (tester) async {
      calls.encoders = [ShareEncoder.nvenc];
      await open(tester);
      expect(encoders, findsNothing);
      expect(textOf(tester, 'Frames per second'), '30');
    });
  });

  testWidgets('leaves everything to OBS for a stream', (tester) async {
    await open(tester, startsWithSound: true, offersStream: true);
    expect(field('Picture height'), findsOneWidget);
    await tester.tap(find.text('Stream from OBS'));
    await tester.pumpAndSettle();
    expect(field('Picture height'), findsNothing);
    expect(find.text('Share sound too'), findsNothing);
    expect(find.textContaining('Recommended'), findsNothing);
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(choice?.source, ShareSource.obs);
    // Without a check of the upload, there is nothing to advise.
    expect(choice?.maxKbps, isNull);
  });

  testWidgets('offers no stream where OBS can not send one', (tester) async {
    await open(tester);
    expect(find.text('Stream from OBS'), findsNothing);
  });
}
