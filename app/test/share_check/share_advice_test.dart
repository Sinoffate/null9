import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/share_support.dart';
import 'package:null9/share_check/share_advice.dart';

void main() {
  const fast = 1 << 40;
  const fullHd = Size(1920, 1080);
  const quadHd = Size(2560, 1440);

  (int, int, ShareBound?) best(
    ShareAim aim, {
    Size? source = fullHd,
    ShareLimits limits = const ShareLimits(),
    int? upload,
    int? computer,
  }) {
    final advice = ShareAdvice.work(
      aim: aim,
      source: source,
      limits: limits,
      uploadKbps: upload,
      pixelsPerSecond: computer,
    );
    return (advice.height, advice.frameRate, advice.bound);
  }

  test('stays at a safe setting until the computer is measured', () {
    for (final aim in ShareAim.values) {
      expect(best(aim, source: null), (1080, 30, ShareBound.computer));
      expect(best(aim), (1080, 30, ShareBound.computer));
    }
    expect(best(ShareAim.motion, source: quadHd).$1, 1080);
  });

  test('follows the source when nothing stands in the way', () {
    for (final aim in ShareAim.values) {
      expect(best(aim, source: quadHd, computer: fast), (1440, 60, null));
      expect(best(aim, source: const Size(800, 500), computer: fast), (
        500,
        60,
        null,
      ));
    }
  });

  test('a wide screen takes more of the computer', () {
    const wide = Size(3840, 1080);
    const enough = 1920 * 1080 * 60;
    expect(best(ShareAim.detail, computer: enough), (1080, 60, null));
    expect(best(ShareAim.detail, source: wide, computer: enough), (
      1080,
      30,
      ShareBound.computer,
    ));
  });

  test('gives up detail for motion, and motion for detail', () {
    expect(best(ShareAim.motion, upload: 12000, computer: fast), (
      720,
      60,
      ShareBound.upload,
    ));
    expect(best(ShareAim.detail, upload: 12000, computer: fast), (
      1080,
      30,
      ShareBound.upload,
    ));
    expect(best(ShareAim.detail, upload: 7000, computer: fast), (
      1080,
      15,
      ShareBound.upload,
    ));
    expect(best(ShareAim.motion, upload: 3500, computer: fast), (
      540,
      30,
      ShareBound.upload,
    ));
  });

  test('stays within every limit of the server', () {
    const limits = ShareLimits(maxHeight: 900, maxFrameRate: 24);
    for (final aim in ShareAim.values) {
      expect(best(aim, limits: limits, computer: fast), (
        900,
        24,
        ShareBound.server,
      ));
    }
    final advice = ShareAdvice.work(
      aim: ShareAim.motion,
      limits: const ShareLimits(maxKbps: 4000),
      uploadKbps: 50000,
    );
    expect((advice.height, advice.frameRate), (720, 30));
    expect(advice.kbps, 4000);
    expect(advice.bound, ShareBound.server);
  });

  test('leaves room to spare, whatever the upload', () {
    for (var upload = 100; upload < 80000; upload += 700) {
      for (final aim in ShareAim.values) {
        final advice = ShareAdvice.work(
          aim: aim,
          source: const Size(3840, 2160),
          uploadKbps: upload,
          pixelsPerSecond: fast,
        );
        final room = upload * 7 ~/ 10;
        expect(advice.kbps, lessThanOrEqualTo(room < 150 ? 150 : room));
        expect(advice.frameRate, greaterThanOrEqualTo(15));
      }
    }
  });

  test(
    'the fastest upload that is checked is enough for the largest share',
    () {
      final advice = ShareAdvice.work(
        aim: ShareAim.motion,
        source: const Size(3840, 2160),
        uploadKbps: 57200,
        pixelsPerSecond: fast,
      );
      expect((advice.height, advice.frameRate), (2160, 60));
      expect((advice.kbps, advice.bound), (40000, null));
    },
  );

  for (final source in const [
    Size(1920, 1080),
    Size(2560, 1440),
    Size(3840, 2160),
    Size(2560, 1080),
    Size(3440, 1440),
    Size(3840, 1600),
    Size(5120, 2160),
  ]) {
    test('a graphics card gets 1080 lines at 60 for games from $source', () {
      final advice = ShareAdvice.work(
        aim: ShareAim.motion,
        source: source,
        pixelsPerSecond: ShareAdvice.pixelsOnCard,
      );
      expect((advice.height, advice.frameRate), (1080, 60));
    });
  }

  test(
    'a graphics card keeps the text of an ultrawide screen at full size',
    () {
      final advice = ShareAdvice.work(
        aim: ShareAim.detail,
        source: const Size(3440, 1440),
        pixelsPerSecond: ShareAdvice.pixelsOnCard,
      );
      expect((advice.height, advice.frameRate), (1440, 30));
    },
  );
}
