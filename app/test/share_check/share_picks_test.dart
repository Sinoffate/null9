import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/share_support.dart';
import 'package:null9/share_check/share_advice.dart';
import 'package:null9/share_check/share_picks.dart';
import 'package:null9/state/settings.dart';

import '../fake_settings_store.dart';

void main() {
  test('are the advice for smooth motion in a new app', () {
    final picks = SharePicks.load(Settings(FakeSettingsStore()));
    expect(picks, const SharePicks());
    expect(picks.aim, ShareAim.motion);
    expect((picks.size, picks.frameRate), (null, null));
  });

  for (final picks in const [
    SharePicks(aim: ShareAim.detail),
    SharePicks(size: (width: 2560, height: 1440), frameRate: 144),
    SharePicks(size: (width: null, height: 1234)),
    SharePicks(size: fullSize, frameRate: 75),
    SharePicks(format: ShareFormat.h265),
  ]) {
    test('come back after a restart: $picks', () async {
      final store = FakeSettingsStore();
      picks.save(Settings(store));
      await pumpEventQueue();
      final settings = Settings(store);
      await settings.load();
      expect(SharePicks.load(settings), picks);
    });
  }

  test('go back to the advice', () {
    final settings = Settings(FakeSettingsStore());
    const SharePicks(
      aim: ShareAim.detail,
      size: fullSize,
      frameRate: 60,
      format: ShareFormat.av1,
    ).save(settings);
    const SharePicks().save(settings);
    expect(SharePicks.load(settings), const SharePicks());
    expect(settings.choicesWith('share.'), isEmpty);
  });

  test('that make no sense are left out', () {
    for (final size in ['', 'x', '0', '-5', '1x', '1920x0', '1920x1080x3']) {
      final settings = Settings(FakeSettingsStore())
        ..setChoice('share.aim', 'speed')
        ..setChoice('share.size', size)
        ..setChoice('share.frame_rate', 0)
        ..setChoice('share.format', 'h266');
      expect(SharePicks.load(settings), const SharePicks(), reason: size);
    }
  });
}
