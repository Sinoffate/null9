import 'package:flutter_test/flutter_test.dart';
import 'package:null9/interfaces/grim/drawings.dart';
import 'package:null9/interfaces/grim/grim_colours.dart';
import 'package:null9/interfaces/grim/grim_state.dart';
import 'package:null9/theme/palette.dart' show contrast;

void main() {
  late GrimState state;
  setUp(() => state = GrimState());
  tearDown(() => state.dispose());

  test('Has sixty switches, each with a name of its own', () {
    expect({for (final one in grimSwitches) one.name}, hasLength(60));
  });

  test('A switch says something both ways, and owes a skull each time', () {
    final before = state.skulls;
    state.flick(grimSwitches.firstWhere((one) => one.name == 'Crows'));
    expect(state.isOn('Crows'), isTrue);
    expect(state.lines.first, 'The crows are awake.');
    state.flick(grimSwitches.firstWhere((one) => one.name == 'Crows'));
    expect(state.isOn('Crows'), isFalse);
    expect(state.lines.first, 'The crows went home. They will remember.');
    expect(state.skulls, before + 2);
    expect(state.lines, hasLength(3));
  });

  test('Snuffed candles darken the screen by half at most', () {
    expect(state.darkness, 0);
    for (var n = 0; n < 40; n++) {
      state.snuffOrLight(n);
    }
    expect(state.darkness, 0.5);
    state.snuffOrLight(0);
    expect(state.isLit(0), isTrue);
  });

  test('The femur moves only with a signed writ and a seal', () {
    expect(state.pullFor('lounge'), isFalse);
    expect(state.lines.first, 'The femur will not move without Writ IX.');
    state.signFor('lounge');
    expect(state.pullFor('lounge'), isFalse);
    expect(state.lines.first, 'The writ has no seal. The femur is offended.');
    state.sealFor('lounge');
    expect(state.pullFor('lounge'), isTrue);
    expect(state.isReadyFor('lounge'), isFalse, reason: 'it is used up');
  });

  test('A writ for one room never moves anyone to another', () {
    state
      ..signFor('lounge')
      ..sealFor('lounge');
    expect(state.pullFor('raid'), isFalse);
    expect(state.isReadyFor('lounge'), isTrue);
    state.turnWheelTo('raid');
    expect(state.isReadyFor('lounge'), isFalse);
    expect(state.isReadyFor('raid'), isFalse);
  });

  test('Every text of the engine can be read on what is behind it', () {
    for (final (ink, back) in GrimColours.texts) {
      expect(
        contrast(ink, back),
        greaterThanOrEqualTo(4.5),
        reason: '$ink $back',
      );
    }
  });

  test('Reads the path of a drawing', () {
    final path = readPath('M0 0H10V10L0 10ZM20 0A5 5 0 0 1 30 0');
    expect(path.contains(const Offset(5, 5)), isTrue);
    expect(path.contains(const Offset(15, 5)), isFalse);
    expect(path.getBounds().right, closeTo(30, 0.5));
    expect(() => readPath('M0 0R4'), throwsFormatException);
  });
}
