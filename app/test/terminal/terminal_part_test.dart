import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/terminal/terminal_part.dart';

import 'fake_terminal.dart';

void main() {
  late FakeTerminalProgram program;
  late List<PartAnswer> answers;
  late TerminalPart part;

  /// Runs a test on a clock that only moves when told to.
  void testPart(String name, Future<void> Function(WidgetTester) body) =>
      testWidgets(name, (tester) async {
        program = FakeTerminalProgram();
        answers = [];
        part = TerminalPart(program, answers.add);
        await body(tester);
        part.close();
        program.end();
        await tester.pump(const Duration(seconds: 5));
      });

  testPart('says what the person does', (tester) async {
    part
      ..begin(80, 24)
      ..resize(100, 30)
      ..press(const TerminalKey.char('c', ctrl: true))
      ..press(const TerminalKey(TerminalKeyName.pageUp, shift: true))
      ..press(const TerminalKey.f(5, alt: true))
      ..type('é')
      ..paste('a\nb')
      ..askForPicture(PictureFor.window)
      ..askForPicture(PictureFor.call, whole: true)
      ..look()
      ..show(7)
      ..showEmpty()
      ..hide()
      ..askIfBusy();
    await tester.pump();
    // As in the tests of `app/terminal_part/src/protocol.rs`.
    expect(program.heard, [
      {
        'start': {'columns': 80, 'rows': 24},
      },
      {
        'size': {'columns': 100, 'rows': 30},
      },
      {
        'key': {
          'name': {'char': 'c'},
          'ctrl': true,
        },
      },
      {
        'key': {'name': 'page_up', 'shift': true},
      },
      {
        'key': {
          'name': {'f': 5},
          'alt': true,
        },
      },
      {'text': 'é'},
      {'paste': 'a\nb'},
      {
        'picture': {'for': 'window'},
      },
      {
        'picture': {'for': 'call', 'whole': true},
      },
      'look',
      {
        'show': {'looked_at': 7},
      },
      {'show': 'empty'},
      'hide',
      'busy',
    ]);
  });

  testPart('understands every answer, also in pieces', (tester) async {
    final all = [
      ...[0, 0, 0, 0, 0],
      ...[1, 2, 0, 0, 0, 8, 9],
      ...[2, 1, 0, 0, 0, 7],
      ...[6, 1, 0, 0, 0, 6],
      ...[3, 1, 0, 0, 0, 2],
      ...[4, 1, 0, 0, 0, 1],
      ...[5, 1, 0, 0, 0, 0],
      // Nothing after its end counts.
      ...[0, 0, 0, 0, 0],
    ];
    for (final byte in all) {
      program.sayBytes([byte]);
    }
    void check() {
      expect(answers, hasLength(7));
      expect(answers[0], isA<PartStarted>());
      expect(
        [
          for (final one in answers.whereType<PartPicture>())
            (one.what, '${one.bytes}'),
        ],
        [
          (PictureFor.window, '[8, 9]'),
          (PictureFor.call, '[7]'),
          (PictureFor.look, '[6]'),
        ],
      );
      expect((answers[4] as PartHidden).why, WhyHidden.changed);
      expect((answers[5] as PartBusy).isBusy, isTrue);
      expect((answers[6] as PartEnded).why, PartEnd.shell);
    }

    check();
    program.end();
    await tester.pump(const Duration(seconds: 5));
    check();
    expect(program.wasKilled, isFalse);
  });

  testPart('ends it for what makes no sense', (tester) async {
    for (final wrong in [
      [7, 0, 0, 0, 0],
      [0, 1, 0, 0, 0, 1],
      [1, 0, 0, 0, 0],
      [1, 1, 240, 0, 0],
      [2, 255, 255, 255, 255],
      [3, 1, 0, 0, 0, 3],
      [4, 1, 0, 0, 0, 2],
      [5, 1, 0, 0, 0, 4],
    ]) {
      final program = FakeTerminalProgram();
      final answers = <PartAnswer>[];
      final part = TerminalPart(program, answers.add);
      program.sayBytes(wrong);
      expect(program.wasKilled, isTrue, reason: '$wrong');
      expect((answers.single as PartEnded).why, PartEnd.crashed);
      part.type('nobody hears this');
      await tester.pump(const Duration(seconds: 5));
      expect(answers, hasLength(1));
      expect(program.heard, isEmpty);
    }
  });

  testPart('survives any bytes', (tester) async {
    // The same each time, and unlike each other.
    var next = 12345;
    int byte() => (next = (next * 1103515245 + 12345) & 0x7fffffff) >> 16 & 255;
    for (var i = 0; i < 500; i++) {
      final program = FakeTerminalProgram();
      final answers = <PartAnswer>[];
      TerminalPart(program, answers.add);
      program
        ..sayBytes(Uint8List.fromList([byte() % 8, byte() % 3, 0, 0, 0]))
        ..sayBytes(Uint8List.fromList([for (var j = 0; j < 40; j++) byte()]))
        ..end();
      await tester.pump(const Duration(seconds: 5));
      expect(answers.whereType<PartEnded>(), hasLength(1));
      expect(answers.last, isA<PartEnded>());
    }
  });

  testPart('says that it is over when the program just ends', (tester) async {
    program.say(0);
    program.end();
    await tester.pump(const Duration(seconds: 5));
    expect((answers.last as PartEnded).why, PartEnd.crashed);
    expect(answers, hasLength(2));
  });

  testPart('closes the pipe, and kills it only if it stays', (tester) async {
    part.close();
    await tester.pump(const Duration(seconds: 3));
    expect(program.isClosed, isTrue);
    expect(program.wasKilled, isFalse);
    await tester.pump(const Duration(seconds: 2));
    expect(program.wasKilled, isTrue);
    expect(answers, hasLength(1));
  });

  test('the shell gets our environment without what is about Null9', () {
    expect(
      TerminalPart.environmentFrom({
        'PATH': '/bin',
        'NULL9_SECRET': 'x',
        'Null9_Other': 'y',
        'MY_NULL9_': 'z',
      }),
      {'PATH': '/bin', 'MY_NULL9_': 'z'},
    );
  });
}
