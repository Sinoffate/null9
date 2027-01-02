import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/cover.dart';
import 'package:null9/call/share_part.dart';
import 'package:null9/call/share_preview.dart';
import 'package:null9/call/share_support.dart';
import 'package:null9/call/stream_details.dart';

import 'fake_program.dart';

const _limits = PartLimits(frameRate: 60, height: 1080, kbps: 8000);

void main() {
  late FakeProgram program;
  late SharePart part;

  void run(void Function(FakeAsync time) test) => fakeAsync((time) {
    program = FakeProgram();
    part = SharePart(program);
    test(time);
    program.end();
    time.flushMicrotasks();
    expect(time.pendingTimers, isEmpty);
  });

  test('tells the program what to do, in order and numbered', () {
    run((time) {
      final key = Uint8List.fromList(List.generate(32, (i) => i));
      part
        ..choose('a:b:share', _limits)
        ..setKey(3, key)
        ..connect(address: 'wss://a.example', token: 'token', track: 'watch:g')
        ..useSlot(3)
        ..useSlot(null)
        ..forget(3)
        ..limit(const PartLimits(frameRate: 5, height: null, kbps: 500));
      time.flushMicrotasks();
      expect(program.commands, [
        {
          'start': {
            'name': 'a:b:share',
            'cursor': true,
            'limits': {'frame_rate': 60, 'height': 1080, 'kbps': 8000},
          },
        },
        {
          'key': {
            'slot': 3,
            'key':
                '000102030405060708090a0b0c0d0e0f'
                '101112131415161718191a1b1c1d1e1f',
          },
        },
        {
          'connect': {
            'address': 'wss://a.example',
            'token': 'token',
            'track': 'watch:g',
          },
        },
        {
          'use': {'slot': 3},
        },
        {
          'use': {'slot': null},
        },
        {
          'forget': {'slot': 3},
        },
        {
          'limit': {'frame_rate': 5, 'height': null, 'kbps': 500},
        },
      ]);
      expect(program.heard.map((message) => message['n']), [
        1,
        2,
        3,
        4,
        5,
        6,
        7,
      ]);
    });
  });

  test('tells the program what to share and how to encode it', () {
    run((time) {
      expect(part.encoder, ShareEncoder.processor);
      part.choose(
        'a:b:share',
        _limits,
        source: (id: 65552, isWindow: true),
        encoder: const EncoderChoice(ShareEncoder.nvenc, 4),
        withSound: true,
      );
      time.flushMicrotasks();
      expect(program.commands, [
        {
          'start': {
            'name': 'a:b:share',
            'cursor': true,
            'limits': {'frame_rate': 60, 'height': 1080, 'kbps': 8000},
            'what': {'window': 65552},
            'encoder': 'nvenc',
            'preset': 4,
            // Us, because we play the call.
            'sound_without': pid,
          },
        },
      ]);
      program.say({'is': 'encoded_by', 'encoder': 'card'});
      time.flushMicrotasks();
      expect(part.encoder, ShareEncoder.card);
      program.say({'is': 'encoded_by', 'encoder': 'processor'});
      time.flushMicrotasks();
      expect(part.encoder, ShareEncoder.processor);
      expect(program.wasKilled, isFalse);
    });
  });

  test('says from the start whether the person may zoom', () {
    run((time) {
      const choice = EncoderChoice(ShareEncoder.nvenc, 4);
      part.choose('a:b:share', _limits, encoder: choice.zooming(mayZoom: true));
      time.flushMicrotasks();
      expect(
        (program.commands.first! as Map)['start'],
        allOf(containsPair('may_zoom', true), containsPair('preset', 4)),
      );
    });
  });

  test('asks for a newer format, and hears which one it is', () {
    run((time) {
      part.choose(
        'a:b:share',
        _limits,
        encoder: const EncoderChoice(ShareEncoder.nvenc, 5, ShareFormat.h265),
      );
      part.changeFormat(ShareFormat.h264);
      time.flushMicrotasks();
      expect(
        (program.commands.first! as Map)['start'],
        allOf(containsPair('format', 'h265'), isNot(contains('may_zoom'))),
      );
      expect(program.commands.last, {'format': 'h264'});
      program.say({'is': 'encoded_by', 'encoder': 'card', 'format': 'av1'});
      time.flushMicrotasks();
      expect(part.format, ShareFormat.av1);
      program.say({'is': 'encoded_by', 'encoder': 'nvenc'});
      time.flushMicrotasks();
      expect(part.format, ShareFormat.h264);
      expect(program.wasKilled, isFalse);
      program.say({'is': 'encoded_by', 'encoder': 'nvenc', 'format': 'h266'});
      time.flushMicrotasks();
      expect(program.wasKilled, isTrue);
    });
  });

  test('asks which newer formats the encoders make', () {
    run((time) {
      CardFormats? encoders;
      part.encoders().then((work) => encoders = work);
      program
        ..say({
          'is': 'encoders',
          'work': ['nvenc', 'card'],
          'newer': [
            ['nvenc', 'av1'],
            ['card', 'h265'],
            ['nvenc', 'h265'],
            ['nvenc', 'h266'],
          ],
        })
        ..say({'is': 'ended', 'why': 'stopped'});
      time.flushMicrotasks();
      expect(encoders, {
        ShareEncoder.nvenc: {ShareFormat.h265, ShareFormat.av1},
        ShareEncoder.card: {ShareFormat.h265},
      });
    });
  });

  test('asks which encoders work', () {
    run((time) {
      CardFormats? encoders;
      part.encoders().then((work) => encoders = work);
      time.flushMicrotasks();
      expect(program.commands, ['encoders']);
      program
        ..say({
          'is': 'encoders',
          'work': ['nvenc', 'card'],
        })
        ..say({'is': 'ended', 'why': 'stopped'});
      time.flushMicrotasks();
      expect(encoders, {
        ShareEncoder.nvenc: <ShareFormat>{},
        ShareEncoder.card: <ShareFormat>{},
      });
      // The best first.
      expect(encoders!.keys.first, ShareEncoder.nvenc);
    });
  });

  test('says whether it can enlarge what it shares', () {
    for (final (said, zooms) in [(true, true), (false, false), (null, false)]) {
      run((time) {
        part.encoders().ignore();
        program.say({'is': 'encoders', 'work': <Object?>[], 'zooms': ?said});
        time.flushMicrotasks();
        expect(part.zooms, zooms);
      });
    }
  });

  test('no encoder works when the program ends without a word', () {
    run((time) {
      CardFormats? encoders;
      part.encoders().then((work) => encoders = work);
      program.end();
      time.flushMicrotasks();
      expect(encoders, isEmpty);
    });
  });

  test('ends a program that names an unknown encoder', () {
    for (final report in [
      {
        'is': 'encoders',
        'work': ['magic'],
      },
      {'is': 'encoded_by', 'encoder': 'automatic'},
    ]) {
      run((time) {
        program.say(report);
        time.flushMicrotasks();
        expect(program.wasKilled, isTrue);
      });
    }
  });

  group('shows what it captures', () {
    const head = {'is': 'preview', 'width': 2, 'height': 1};
    // One of the bytes is the end of a line.
    const pixels = [1, 2, 0x0a, 255, 4, 5, 6, 255];

    test('only while someone looks', () {
      run((time) {
        List<Object?> asked() => program.commands;
        Map<String, Object?> sized(int width, int height) => {
          'preview': {'width': width, 'height': height},
        };
        part.resizePreviews(480, 270);
        time.flushMicrotasks();
        expect(asked(), isEmpty);
        final first = part.previews.listen((_) {});
        final second = part.previews.listen((_) {});
        time.flushMicrotasks();
        expect(asked(), [sized(480, 270)]);
        first.cancel();
        time.flushMicrotasks();
        expect(asked(), hasLength(1));
        part
          ..resizePreviews(480, 270)
          ..resizePreviews(3840, 2160);
        time.flushMicrotasks();
        expect(asked(), [sized(480, 270), sized(1920, 1080)]);
        second.cancel();
        time.flushMicrotasks();
        expect(asked().last, {'preview': null});
        part.previews.listen((_) {});
        time.flushMicrotasks();
        expect(asked().last, sized(1920, 1080));
      });
    });

    test('however the bytes arrive', () {
      final all = [
        for (var i = 0; i < 2; i++) ...[
          ...utf8.encode('${jsonEncode(head)}\n'),
          ...pixels,
        ],
        ...utf8.encode('${jsonEncode({'is': 'connected'})}\n'),
      ];
      for (final size in [1, 3, 7, all.length]) {
        run((time) {
          final pictures = <PreviewPicture>[];
          final reports = <ShareReport>[];
          part.previews.listen(pictures.add);
          part.reports.listen(reports.add);
          time.flushMicrotasks();
          for (var i = 0; i < all.length; i += size) {
            program.writeBytes(all.skip(i).take(size).toList());
          }
          time.flushMicrotasks();
          expect(pictures, hasLength(2));
          for (final one in pictures) {
            expect((one.width, one.height), (2, 1));
            expect(one.pixels, pixels);
          }
          expect(reports, [ShareReport.connected]);
          expect(program.wasKilled, isFalse);
        });
      }
    });

    test('ends a program that sends one of a wrong size', () {
      for (final (width, height) in [(0, 1), (1, -1), (1921, 1), (1, 1081)]) {
        run((time) {
          program.say({'is': 'preview', 'width': width, 'height': height});
          time.flushMicrotasks();
          expect(program.wasKilled, isTrue);
        });
      }
    });
  });

  group('says how sending goes', () {
    final sent = {
      'is': 'sent',
      'stream': 7,
      'bytes': 1000,
      'frames': 0,
      'width': 0,
      'height': 0,
      'codec': null,
      'round_trip': null,
      'lost': null,
      'limit': null,
      'goal_kbps': null,
      'most_kbps': 8000,
    };
    final later = {
      ...sent,
      'bytes': 251000,
      'frames': 60,
      'width': 2560,
      'height': 1440,
      'codec': 'AV1',
      'round_trip': 0.012,
      'lost': 0,
      'goal_kbps': 8000,
    };

    test('only while someone asks', () {
      run((time) {
        final first = part.counts.listen((_) {});
        final second = part.counts.listen((_) {});
        time.flushMicrotasks();
        expect(program.commands, [
          {'measure': true},
        ]);
        first.cancel();
        time.flushMicrotasks();
        expect(program.commands, hasLength(1));
        second.cancel();
        time.flushMicrotasks();
        expect(program.commands.last, {'measure': false});
      });
    });

    for (final (who, isStream, usesHardware) in [
      ('a graphics card', false, true),
      ('OBS', true, null),
    ]) {
      test('for pictures from $who', () {
        run((time) {
          if (isStream) {
            part.receive('a:b:share', _limits, port: 47009, password: 'p');
          } else {
            program.say({'is': 'encoded_by', 'encoder': 'nvenc'});
          }
          final seen = <StreamDetails?>[];
          final measuring = measureCounts(part.counts).listen(seen.add);
          time.flushMicrotasks();
          program.say(sent);
          time.flushMicrotasks();
          program.say(later);
          time.flushMicrotasks();
          expect(program.wasKilled, isFalse);
          expect((seen.first!.width, seen.first!.codec), (null, null));
          final StreamDetails(:width, :height, :codec, :lost, :roundTrip) =
              seen.last!;
          expect((width, height, codec, lost), (2560, 1440, 'AV1', 0));
          expect(roundTrip, const Duration(milliseconds: 12));
          expect(seen.last!.usesHardware, usesHardware);
          // Nothing goes out any more.
          time.elapse(const Duration(seconds: 5));
          expect(seen, [isNotNull, isNotNull, isNull, isNull]);
          measuring.cancel();
        });
      });
    }

    test('ends a program whose numbers make no sense', () {
      for (final wrong in [
        {'bytes': -1},
        {'frames': 1.5},
        {'lost': -0.1},
        {'codec': 3},
        {'limit': 'magic'},
        {'most_kbps': null},
      ]) {
        run((time) {
          program.say({...sent, ...wrong});
          time.flushMicrotasks();
          expect(program.wasKilled, isTrue, reason: '$wrong');
        });
      }
    });
  });

  group('covers the picture', () {
    const color = CoverColor(1, 2, 3);
    final pixels = Uint8List.fromList([1, 2, 0x0a, 255, 4, 5, 6, 255]);

    test('with a color or a picture, whose pixels follow the line', () {
      run((time) {
        part
          ..cover(const Cover(color: color))
          ..cover(
            Cover(
              color: color,
              picture: CoverPicture(2, 1, pixels),
              keepsSound: true,
            ),
          )
          ..useSlot(1)
          ..cover(null);
        time.flushMicrotasks();
        expect(program.commands, [
          {
            'cover': {
              'color': [1, 2, 3],
              'keeps_sound': false,
            },
          },
          {
            'cover': {
              'color': [1, 2, 3],
              'picture': {'width': 2, 'height': 1},
              'keeps_sound': true,
            },
          },
          {
            'use': {'slot': 1},
          },
          {'cover': null},
        ]);
        expect(program.pixels, pixels);
      });
    });

    test('and only says so about the newest cover', () {
      run((time) {
        final reports = <ShareReport>[];
        part.reports.listen(reports.add);
        part.cover(const Cover(color: color));
        time.flushMicrotasks();
        program.answers = false;
        // This one crosses with the command.
        part.cover(const Cover(color: CoverColor(9, 9, 9)));
        program.say({'is': 'covered'});
        time.flushMicrotasks();
        expect(reports, isEmpty);
        program
          ..say({'is': 'done', 'n': 2})
          ..say({'is': 'covered'});
        time.flushMicrotasks();
        expect(reports, [ShareReport.covered]);
        part.cover(null);
        program
          ..say({'is': 'done', 'n': 3})
          ..say({'is': 'covered'});
        time.flushMicrotasks();
        expect(reports, hasLength(1));
        expect(program.wasKilled, isFalse);
      });
    });

    test('with more time for a picture, also for what is said after it', () {
      run((time) {
        part.useSlot(1);
        time.flushMicrotasks();
        program.answers = false;
        part
          ..cover(Cover(color: color, picture: CoverPicture(2, 1, pixels)))
          ..useSlot(2);
        time.elapse(const Duration(milliseconds: 3900));
        expect(program.wasKilled, isFalse);
        time.elapse(const Duration(milliseconds: 200));
        expect(program.wasKilled, isTrue);
      });
    });
  });

  test('tells the program how to take a stream', () {
    run((time) {
      (int, int)? size;
      part
          .receive('a:b:share', _limits, port: 47009, password: 'p')
          .then((begun) => size = begun);
      part
        ..setKey(3, Uint8List(32)..[0] = 1, Uint8List(32)..[0] = 2)
        ..connect(
          address: 'wss://a.example',
          token: 'token',
          track: 'watch:g',
          sound: 'watch-sound:g',
        )
        ..hold(isHeld: true)
        ..hold(isHeld: false);
      time.flushMicrotasks();
      expect(program.commands, [
        {
          'receive': {
            'name': 'a:b:share',
            'limits': {'frame_rate': 60, 'height': 1080, 'kbps': 8000},
          },
        },
        {
          'open': {'port': 47009, 'password': 'p'},
        },
        {
          'key': {
            'slot': 3,
            'key': '01'.padRight(64, '0'),
            'sound': '02'.padRight(64, '0'),
          },
        },
        {
          'connect': {
            'address': 'wss://a.example',
            'token': 'token',
            'track': 'watch:g',
            'sound': 'watch-sound:g',
          },
        },
        {'hold': true},
        {'hold': false},
      ]);
      expect(size, isNull);
      program.say({'is': 'chosen', 'width': 1920, 'height': 1080});
      time.flushMicrotasks();
      expect(size, (1920, 1080));
    });
  });

  test('asks for nothing that the program would refuse', () {
    expect(
      PartLimits.within(frameRate: 5000, height: 1, kbps: 0),
      const PartLimits(frameRate: 1000, height: 16, kbps: 1),
    );
    expect(
      PartLimits.within(frameRate: 60, height: null, kbps: 8000),
      const PartLimits(frameRate: 60, height: null, kbps: 8000),
    );
  });

  test('says every second that the app is still there', () {
    run((time) {
      time.elapse(const Duration(seconds: 5));
      expect(program.heard.map((message) => message['do']), [
        for (var i = 0; i < 5; i++) 'alive',
      ]);
    });
  });

  test('waits until the program confirms', () {
    run((time) {
      program.answers = false;
      var isDone = false;
      part.useSlot(3).then((_) => isDone = true);
      time.elapse(const Duration(milliseconds: 900));
      expect(isDone, isFalse);
      program.say({'is': 'done', 'n': 1});
      time.flushMicrotasks();
      expect(isDone, isTrue);
      expect(program.wasKilled, isFalse);
    });
  });

  test('ends a program that does not confirm in time', () {
    run((time) {
      part.useSlot(null);
      time.flushMicrotasks();
      program.answers = false;
      var isDone = false;
      ShareEnd? end;
      part.useSlot(3).then((_) => isDone = true);
      part.ended.then((why) => end = why);
      time.elapse(const Duration(milliseconds: 1100));
      expect(program.wasKilled, isTrue);
      // Nothing is sent any more, so whoever waited can go on.
      expect(isDone, isTrue);
      expect(end, ShareEnd.crashed);
    });
  });

  test('gives the program time to start', () {
    run((time) {
      program.answers = false;
      part.choose('a:b:share', _limits);
      time.elapse(const Duration(seconds: 9));
      expect(program.wasKilled, isFalse);

      // From its first answer on, it has to be as quick as ever.
      program.say({'is': 'done', 'n': 1});
      time.elapse(const Duration(milliseconds: 900));
      expect(program.wasKilled, isFalse);
      time.elapse(const Duration(milliseconds: 200));
      expect(program.wasKilled, isTrue);
    });
  });

  test('ends a program that never starts to answer', () {
    run((time) {
      program.answers = false;
      ShareEnd? why;
      part.ended.then((end) => why = end);
      time.elapse(const Duration(seconds: 12));
      expect(program.wasKilled, isTrue);
      expect(why, ShareEnd.crashed);
    });
  });

  test('says what the program reports', () {
    run((time) {
      final reports = <ShareReport>[];
      part.reports.listen(reports.add);
      (int, int)? size;
      part.choose('a:b:share', _limits).then((chosen) => size = chosen);
      program.say({'is': 'chosen', 'width': 640, 'height': 360});
      time.flushMicrotasks();
      expect(size, (640, 360));
      program
        ..say({'is': 'connected'})
        ..say({'is': 'encrypted'})
        ..say({'is': 'lost'})
        ..say({'is': 'problem', 'what': 'service'})
        ..say({'is': 'problem', 'what': 'password'})
        ..say({'is': 'problem', 'what': 'settings'})
        ..say({'is': 'problem', 'what': 'key_frames'})
        ..say({'is': 'encoded_by', 'encoder': 'nvenc'})
        ..say({'is': 'no_sound', 'why': 'is_ours'})
        ..say({'is': 'resized', 'width': 800, 'height': 600})
        ..say({'is': 'app_open', 'app': 3})
        ..say({'is': 'apps_gone'})
        ..say({'is': 'unchecked'});
      time.flushMicrotasks();
      expect(part.openApp, 3);
      expect(reports, [
        for (final report in ShareReport.values)
          if (report != ShareReport.covered) report,
      ]);
      expect(part.whyNoSound, WhyNoSound.isOurs);
      expect(part.screen, (800, 600));
    });
  });

  test('nothing is chosen when the program ends first', () {
    for (final why in ['nothing_chosen', 'cannot_capture']) {
      run((time) {
        (int, int)? size = (1, 1);
        ShareEnd? end;
        part.choose('a:b:share', _limits).then((chosen) => size = chosen);
        part.ended.then((why) => end = why);
        program
          ..say({'is': 'ended', 'why': why})
          ..end();
        time.flushMicrotasks();
        expect(size, isNull);
        expect(end?.name, why == 'nothing_chosen' ? 'nothingChosen' : 'broken');
      });
    }
  });

  test('ends a program that says something unknown', () {
    for (final text in [
      'hello\n',
      '{"is":"dancing"}\n',
      '{"is":"done","n":9}\n',
      '{"is":"ended","why":"boredom"}\n',
      '{"is":"problem","what":"boredom"}\n',
      '{"is":"no_sound","why":"boredom"}\n',
      '{"is":"chosen","width":-1,"height":2}\n',
      '[]\n',
      '{' * 2000,
    ]) {
      run((time) {
        ShareEnd? end;
        part.ended.then((why) => end = why);
        program.write(text);
        time.flushMicrotasks();
        expect(program.wasKilled, isTrue, reason: text);
        expect(end, ShareEnd.crashed, reason: text);
      });
    }
  });

  test('stops, and ends the program if that takes too long', () {
    for (final isSlow in [false, true]) {
      run((time) {
        var isStopped = false;
        ShareEnd? end;
        part.ended.then((why) => end = why);
        part.stop().then((_) => isStopped = true);
        time.flushMicrotasks();
        expect(program.commands, ['stop']);
        expect(isStopped, isFalse);
        if (!isSlow) {
          program
            ..say({'is': 'ended', 'why': 'stopped'})
            ..end();
        }
        time.elapse(const Duration(seconds: 3));
        expect(isStopped, isTrue);
        expect(end, ShareEnd.stopped);
      });
    }
  });

  test('says nothing more to a program that has ended', () {
    run((time) {
      program.end();
      time.flushMicrotasks();
      final count = program.heard.length;
      var isDone = false;
      part.useSlot(1).then((_) => isDone = true);
      time.elapse(const Duration(seconds: 3));
      expect(isDone, isTrue);
      expect(program.heard, hasLength(count));
    });
  });
}
