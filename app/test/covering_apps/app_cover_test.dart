import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/streaming.dart';
import 'package:null9/covering_apps/app_cover.dart';
import 'package:null9/covering_apps/app_list.dart';
import 'package:null9/pause_card/pause_card.dart';
import 'package:null9/state/settings.dart';

import '../fake_call_service.dart';
import '../fake_settings_store.dart';
import 'fake_app_finder.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeCallService calls;
  late Settings settings;
  late PauseCard card;
  late AppCover cover;

  setUp(() {
    calls = FakeCallService();
    settings = Settings(FakeSettingsStore())
      ..isTestVersion = true
      ..triesLater = true;
    AppList.add(settings, mail);
    card = PauseCard(calls);
    cover = AppCover(
      calls,
      calls.state,
      card,
      settings,
      hasChannel: (id) => id == 'room',
    );
    addTearDown(() => cover.dispose());
  });

  void share() => calls.state.value = const CallState(
    phase: CallPhase.inCall,
    check: ScreenCheck.clean,
    shares: [CallShare(id: 'x', name: 'Ana', isMine: true, isEncrypted: true)],
  );

  const open = ScreenCheck.open(mail);

  test('the list counts at once, also while something is shared', () {
    expect(calls.coversFor, [mail]);
    share();
    AppList.add(settings, bank);
    expect(calls.coversFor, [mail, bank]);
    expect(calls.streaming.coversFor, [mail, bank]);
    // It is not released yet.
    settings.triesLater = false;
    expect(calls.coversFor, isEmpty);
  });

  testWidgets('an app covers the screen until it is gone', (tester) async {
    share();
    calls.showCheck(open);
    expect(card.covering.isOn, isTrue);
    // No key and no other program takes the card away.
    card.uncover();
    expect(card.covering.isOn, isTrue);
    expect(cover.isBack, isFalse);

    calls.showCheck(ScreenCheck.clean);
    expect(card.covering.isOn, isFalse);
    expect(cover.isBack, isTrue);
    await tester.pump(const Duration(seconds: 5));
    expect(cover.isBack, isFalse);
  });

  testWidgets("the person's own card stays", (tester) async {
    share();
    await tester.runAsync(() => card.cover(settings));
    calls.showCheck(open);
    calls.showCheck(ScreenCheck.clean);
    expect(card.covering.isOn, isTrue);
    expect(cover.isBack, isFalse);
    card.uncover();
    expect(card.covering.isOn, isFalse);
  });

  testWidgets('another reason keeps the card after the app is gone', (
    tester,
  ) async {
    var isMoving = true;
    card.stayWhile(() => isMoving);
    share();
    calls.showCheck(open);
    calls.showCheck(ScreenCheck.clean);
    expect(card.covering.isOn, isTrue);
    expect(cover.isBack, isFalse);
    isMoving = false;
    card.uncoverByItself();
    expect(card.covering.isOn, isFalse);
  });

  testWidgets('a failed check waits for the person', (tester) async {
    share();
    calls.showCheck(open);
    calls.showCheck(ScreenCheck.failed);
    card.uncover();
    expect(card.covering.isOn, isTrue);
    cover.checkAgain();
    expect(calls.checkAgainCount, 1);
    calls.showCheck(ScreenCheck.clean);
    expect(card.covering.isOn, isFalse);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('nothing is said once the share is over', (tester) async {
    share();
    calls.showCheck(open);
    calls.state.value = const CallState(phase: CallPhase.inCall);
    expect(cover.isBack, isFalse);
  });

  testWidgets('a stream has the same, but not one of another server', (
    tester,
  ) async {
    void stream(String channel) => calls.streaming.state.value = StreamState(
      phase: StreamPhase.live,
      channelId: channel,
      check: open,
    );
    stream('elsewhere');
    expect(cover.check, ScreenCheck.none);
    expect(card.covering.isOn, isFalse);
    stream('room');
    expect(card.covering.isOn, isTrue);
    cover.checkAgain();
    expect(calls.streaming.checkAgainCount, 1);
    calls.streaming.state.value = const StreamState();
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('says when a share runs that nobody looks at', (tester) async {
    expect(cover.isLate, isFalse);
    share();
    expect(cover.isLate, isFalse);
    calls.showCheck(ScreenCheck.none);
    expect(cover.isLate, isTrue);
    AppList.remove(settings, mail);
    expect(cover.isLate, isFalse);
  });
}
