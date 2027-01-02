import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/picture_sizes.dart';

void main() {
  late SizePicker picker;
  late Duration now;
  late int frames;
  setUp(() {
    picker = SizePicker();
    now = Duration.zero;
    frames = 0;
  });

  bool isLight({
    PictureChoice choice = PictureChoice.automatic,
    double? lines = 1000,
    bool isOneOfMany = false,
    bool mustSave = false,
  }) => picker.wantsLight(
    choice,
    lines: lines,
    isOneOfMany: isOneOfMany,
    mustSave: mustSave,
    now: now,
  );

  /// Half a second with pictures, or without.
  void pass({int rate = 30, int halves = 1}) {
    for (var i = 0; i < halves; i++) {
      now += const Duration(milliseconds: 500);
      frames += rate ~/ 2;
      picker.count(frames, now);
    }
  }

  test('the size goes by the place on the screen', () {
    expect(isLight(lines: 600), isTrue);
    picker = SizePicker();
    expect(isLight(lines: 1080), isFalse);
  });

  test('before anyone knows the place, many begin light', () {
    expect(isLight(lines: null), isFalse);
    expect(isLight(lines: null, isOneOfMany: true), isTrue);
    // What is known then counts at once.
    expect(isLight(isOneOfMany: true), isFalse);
  });

  test('dragging a window does not make the picture jump', () {
    expect(isLight(), isFalse);
    expect(isLight(lines: 300), isFalse);
    now += const Duration(seconds: 2);
    expect(isLight(), isFalse);
    expect(isLight(lines: 300), isFalse);
    now += const Duration(seconds: 2);
    expect(isLight(lines: 300), isFalse, reason: 'it was large in between');
    now += const Duration(seconds: 1);
    expect(isLight(lines: 300), isTrue);
    expect(isLight(lines: 700), isTrue, reason: 'hardly larger');
    expect(isLight(), isTrue);
    now += const Duration(milliseconds: 500);
    expect(isLight(), isFalse);
    now += const Duration(seconds: 9);
    expect(isLight(lines: 700), isFalse, reason: 'hardly smaller');
  });

  test('the person can choose', () {
    expect(isLight(choice: PictureChoice.light), isTrue);
    expect(isLight(choice: PictureChoice.sharp, lines: 200), isFalse);
    expect(isLight(choice: PictureChoice.sharp, mustSave: true), isFalse);
    expect(isLight(mustSave: true), isTrue);
  });

  test('the other size comes when the pictures stop, for a while', () {
    for (final choice in [PictureChoice.sharp, PictureChoice.light]) {
      picker = SizePicker();
      final usual = choice == PictureChoice.light;
      pass(halves: 4);
      expect(isLight(choice: choice), usual);
      pass(rate: 0);
      expect(isLight(choice: choice), !usual);
      pass(halves: 19);
      expect(isLight(choice: choice), !usual);
      pass();
      expect(isLight(choice: choice), usual);
    }
  });

  test('it stays longer when going back was too early', () {
    pass(halves: 4);
    pass(rate: 0);
    pass(halves: 21);
    expect(isLight(), isFalse);
    pass(rate: 0);
    expect(isLight(), isTrue);
    pass(halves: 30);
    expect(isLight(), isTrue);
    pass(halves: 10);
    expect(isLight(), isFalse);
    // After a good while it is as at first.
    pass(halves: 100);
    pass(rate: 0);
    pass(halves: 20);
    expect(isLight(), isFalse);
  });

  test('a line that carries nothing does not go back and forth', () {
    pass(halves: 4);
    final sizes = <bool>{};
    pass(rate: 0);
    for (var i = 0; i < 18; i++) {
      pass(rate: 0);
      sizes.add(isLight());
    }
    expect(sizes, {true});
  });

  test('a gap says nothing when few pictures come, or none should', () {
    pass(rate: 4, halves: 4);
    pass(rate: 0);
    expect(isLight(), isFalse);
    pass(halves: 4);
    picker.rest();
    pass(rate: 0, halves: 2);
    expect(isLight(), isFalse);
    // A new track counts from the start.
    pass(halves: 4);
    frames = 0;
    pass(rate: 0, halves: 3);
    expect(isLight(), isFalse);
  });
}
