import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/state/stream_password.dart';
import 'package:null9/ui/stream_dialog.dart';

import '../fake_call_service.dart';
import '../fake_secret_store.dart';

void main() {
  late FakeCallService calls;
  late FakeSecretStore store;
  late List<Object?> copied;
  bool? tells;

  setUp(() {
    calls = FakeCallService();
    store = FakeSecretStore();
    tells = null;
  });

  Future<void> open(WidgetTester tester) async {
    copied = [];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text']);
        }
        return null;
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => StreamDialog(
                calls: calls,
                password: StreamPassword(store),
                kbps: 7000,
                limitsInWords: 'This server allows at most 1080 lines.',
                tellsFollowers: tells,
                onTellsFollowers: (tell) => tells = tell,
              ),
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    // The bar never stops moving.
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.ensureVisible(find.text(text).first);
    await tester.tap(find.text(text).first);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  final dialog = find.byType(StreamDialog);

  testWidgets('can tell followers until the stream begins', (tester) async {
    await open(tester);
    expect(find.text('Tell people who follow me'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    tells = true;
    await open(tester);
    await tap(tester, 'Tell people who follow me');
    expect(tells, isFalse);
  });

  testWidgets('waits at once, and closes when the stream begins', (
    tester,
  ) async {
    await open(tester);
    expect(calls.streamPassword, hasLength(43));
    expect(find.text('http://127.0.0.1:47009/obs'), findsOneWidget);
    expect(find.textContaining('only need step 3'), findsOneWidget);
    expect(find.text('Service: WHIP', findRichText: true), findsOneWidget);
    expect(
      find.text('Keyframe Interval: 1 s', findRichText: true),
      findsOneWidget,
    );
    expect(
      find.textContaining('up to 7000 Kbps', findRichText: true),
      findsOneWidget,
    );
    expect(find.textContaining('at most 1080 lines'), findsOneWidget);
    calls.stream!.complete(true);
    await tester.pumpAndSettle();
    expect(dialog, findsNothing);
  });

  testWidgets('hides the token until asked, and copies it', (tester) async {
    await open(tester);
    final token = calls.streamPassword!;
    expect(find.text(token), findsNothing);
    await tester.tap(find.text('Copy').last);
    await tester.pump();
    expect(copied, [token]);
    expect(find.text('Copied'), findsOneWidget);
    await tester.tap(find.byTooltip('Show'));
    await tester.pump();
    expect(find.text(token), findsOneWidget);
  });

  testWidgets('stops waiting when it is closed', (tester) async {
    await open(tester);
    await tap(tester, 'Cancel');
    expect(dialog, findsNothing);
    expect(await calls.stream!.future, isFalse);
  });

  testWidgets('does not end a stream that has begun', (tester) async {
    await open(tester);
    calls.state.value = const CallState(
      shares: [
        CallShare(id: 'x', name: 'Ana', isMine: true, isEncrypted: true),
      ],
    );
    calls.stream!.complete(true);
    await tester.pumpAndSettle();
    expect(calls.state.value.shares, hasLength(1));
  });

  testWidgets('waits with another token after making a new one', (
    tester,
  ) async {
    await open(tester);
    final (first, waited) = (calls.streamPassword, calls.stream!);
    await tap(tester, 'New token');
    expect(await waited.future, isFalse);
    expect(dialog, findsOneWidget);
    expect(calls.streamPassword, isNot(first));
    expect(calls.stream!.isCompleted, isFalse);
  });

  testWidgets('says what is wrong in OBS, and goes on waiting', (tester) async {
    await open(tester);
    calls.sayProblem('Another token.');
    await tester.pump();
    expect(find.text('Another token.'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
  });

  testWidgets('says why it can not wait, and tries again', (tester) async {
    await open(tester);
    final first = calls.streamPassword;
    calls.stream!.completeError(const CallException('The port is taken.'));
    await tester.pumpAndSettle();
    expect(find.text('The port is taken.'), findsOneWidget);
    await tap(tester, 'Try again');
    expect(find.text('The port is taken.'), findsNothing);
    expect(calls.stream!.isCompleted, isFalse);
    expect(calls.streamPassword, first);
  });

  testWidgets('says that a token is not kept', (tester) async {
    store.isBroken = true;
    await open(tester);
    expect(find.textContaining('a new token each time'), findsOneWidget);
    expect(find.textContaining('only need step 3'), findsNothing);
  });
}
