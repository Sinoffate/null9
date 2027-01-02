import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/call_access.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/cover.dart';
import 'package:null9/call/media_keys.dart';
import 'package:null9/call/pointing.dart';
import 'package:null9/call/screen_part.dart';
import 'package:null9/call/separate_share.dart';
import 'package:null9/call/share_part.dart';
import 'package:null9/call/share_preview.dart';
import 'package:null9/call/share_support.dart';

import 'fake_program.dart';

const _limits = PartLimits(frameRate: 30, height: null, kbps: 8000);
const _place = (server: 'wss://a.example', token: 'token');

void main() {
  late FakeProgram program;
  late MediaKeys keys;
  late SeparateShare share;
  late Future<SharePlace?> Function() askForPlace;
  late int asked;
  late int changes;

  /// Whether the program can enlarge what it shares.
  late Completer<bool> zooms;
  late List<String> problems;

  /// How it ended: what to tell the person, or 'nothing'. Null while it runs.
  String? end;

  /// The keys of a watch group.
  MediaKeys keysOf(String name, int key) => MediaKeys(
    me: name,
    write: (_, _, _) async {},
    use: (_) async {},
    onFailed: () => fail('A key was refused.'),
  )..load(0, {name: Uint8List(32)..[0] = key});

  void run(void Function(FakeAsync time) test) => fakeAsync((time) {
    program = FakeProgram();
    asked = changes = 0;
    end = null;
    problems = [];
    zooms = Completer();
    askForPlace = () async => _place;
    keys = keysOf('watch:g', 7);
    share = SeparateShare(
      name: 'me:share',
      part: SharePart(program),
      askForPlace: () {
        asked++;
        return askForPlace();
      },
      onChanged: () => changes++,
      canZoom: () => zooms.future,
      onProblem: problems.add,
    );
    share.ended.then((why) => end = why ?? 'nothing');
    time.flushMicrotasks();
    test(time);
    keys.clear();
    program.end();
    time.elapse(const Duration(seconds: 1));
    expect(time.pendingTimers, isEmpty);
  });

  void choose(FakeAsync time, {bool mayZoom = true}) {
    final encoder = const EncoderChoice().zooming(mayZoom: mayZoom);
    share
        .start(_limits, encoder: encoder)
        .then((_) => share.use(keys))
        .ignore();
    program.say({'is': 'chosen', 'width': 1920, 'height': 1440});
    time.flushMicrotasks();
  }

  void connect(FakeAsync time) {
    choose(time);
    program
      ..say({'is': 'connected'})
      ..say({'is': 'encrypted'});
    time.flushMicrotasks();
  }

  String nameOf(Object? command) =>
      command is Map ? command.keys.single as String : '$command';

  group('looks for apps on the screen', () {
    const mail = CoveringApp(file: 'mail.exe', name: 'Mail');
    const bank = CoveringApp(file: 'bank.exe', name: 'Bank');

    void start(FakeAsync time, {bool isWindow = false}) {
      share
          .start(
            _limits,
            source: (id: 0, isWindow: isWindow),
            encoder: const EncoderChoice(),
            apps: const [mail],
          )
          .ignore();
      time.flushMicrotasks();
      program.say({'is': 'chosen', 'width': 1920, 'height': 1440});
      time.flushMicrotasks();
    }

    Object? startOf(Object? command) =>
        ((command! as Map)['start']! as Map)['apps'];

    test('from the first picture on, and says what it finds', () {
      run((time) {
        start(time);
        expect(startOf(program.commands.first), [
          {'file': 'mail.exe', 'name': 'Mail'},
        ]);
        expect(share.check, ScreenCheck.clean);
        program.say({'is': 'app_open', 'app': 0});
        time.flushMicrotasks();
        expect(share.check, const ScreenCheck.open(mail));
        program.say({'is': 'app_open', 'app': null});
        time.flushMicrotasks();
        expect(share.check, const ScreenCheck.open(null));
        program.say({'is': 'apps_gone'});
        time.flushMicrotasks();
        expect(share.check, ScreenCheck.clean);
      });
    });

    test('goes on after a failed check only if asked', () {
      run((time) {
        start(time);
        share.checkAgain();
        time.flushMicrotasks();
        expect(program.commands.last, isNot('check_again'));
        program.say({'is': 'unchecked'});
        time.flushMicrotasks();
        expect(share.check, ScreenCheck.failed);
        share.checkAgain();
        time.flushMicrotasks();
        expect(program.commands.last, 'check_again');
        expect(share.check, ScreenCheck.failed);
      });
    });

    test('takes another list, and stays covered until the app is gone', () {
      run((time) {
        start(time);
        program.say({'is': 'app_open', 'app': 0});
        time.flushMicrotasks();
        share.coverFor(const []);
        time.flushMicrotasks();
        expect(program.commands.last, {'apps': <Object?>[]});
        expect(share.check.isOpen, isTrue);
        program.say({'is': 'apps_gone'});
        time.flushMicrotasks();
        expect(share.check, ScreenCheck.none);
        share.coverFor(const [bank]);
        expect(share.check, ScreenCheck.clean);
      });
    });

    test('but not for a window', () {
      run((time) {
        start(time, isWindow: true);
        expect(startOf(program.commands.first), isNull);
        share.coverFor(const [bank]);
        time.flushMicrotasks();
        expect(program.commands, hasLength(1));
        expect(share.check, ScreenCheck.none);
      });
    });
  });

  group('is covered', () {
    const cover = Cover(color: CoverColor(1, 2, 3));

    test('only once the program says that viewers see it', () {
      run((time) {
        connect(time);
        expect(share.covering, Covering.off);
        share.cover(cover);
        time.flushMicrotasks();
        expect(nameOf(program.commands.last), 'cover');
        expect(share.covering, Covering.coming);
        final before = changes;
        program.say({'is': 'covered'});
        time.flushMicrotasks();
        expect(share.covering, Covering.shown);
        expect(changes, greaterThan(before));
        // The program keeps it while the connection comes back.
        program.say({'is': 'lost'});
        time.elapse(const Duration(seconds: 2));
        expect(share.covering, Covering.shown);
        share.cover(null);
        time.flushMicrotasks();
        expect(program.commands.last, {'cover': null});
        expect(share.covering, Covering.off);
      });
    });

    test('not if it is a stream from OBS, which the program would end', () {
      run((time) {
        share.receive(_limits, port: 47009, password: 'p').ignore();
        program.say({'is': 'chosen', 'width': 1920, 'height': 1080});
        time.flushMicrotasks();
        share.cover(cover);
        time.flushMicrotasks();
        expect(program.commands.map(nameOf), isNot(contains('cover')));
        expect(share.covering, Covering.off);
      });
    });
  });

  group('shows only a part of a screen', () {
    const cover = Cover(color: CoverColor(1, 2, 3));
    final part = ScreenPart.leftHalf((width: 1920, height: 1440));
    final other = ScreenPart.rightHalf(part.of);
    late Completer<ScreenPart?> chosen;

    /// Lets the person look at the screen. Nothing of it may go out yet.
    void look(FakeAsync time, {PartSource? source}) {
      chosen = Completer();
      share
          .start(
            _limits,
            source: source,
            encoder: const EncoderChoice(),
            pickPart: (_) => chosen.future,
          )
          .then((hasBegun) {
            if (hasBegun) share.use(keys);
          })
          .ignore();
      program.say({'is': 'chosen', 'width': 1920, 'height': 1440});
      time.flushMicrotasks();
    }

    void choose(FakeAsync time, ScreenPart? part) {
      chosen.complete(part);
      time.flushMicrotasks();
    }

    List<String> said() => [for (final one in program.commands) nameOf(one)];

    void resize(FakeAsync time, int width, int height) {
      program.say({'is': 'resized', 'width': width, 'height': height});
      time.flushMicrotasks();
    }

    test('and connects only once the person has chosen it', () {
      run((time) {
        look(time);
        expect(program.commands.first, {
          'start': containsPair('in_part', true),
        });
        time.elapse(const Duration(minutes: 1));
        expect(said(), isNot(contains('connect')));
        expect(share.sharedPart, isNull);
        choose(time, part);
        expect(
          program.commands,
          contains(
            equals({
              'area': {
                'left': 0,
                'top': 0,
                'width': 960,
                'height': 1440,
                'of': [1920, 1440],
              },
            }),
          ),
        );
        expect(said().indexOf('area'), lessThan(said().indexOf('connect')));
        expect(share.framing, Framing.part);
        expect(share.size, part.size);
        expect(share.area, const Rect.fromLTRB(0, 0, 0.5, 1));
      });
    });

    test('and ends if the person goes back', () {
      run((time) {
        look(time);
        choose(time, null);
        expect(said(), contains('stop'));
        expect(said(), isNot(contains('connect')));
        program.end();
        time.elapse(const Duration(seconds: 1));
        expect(end, 'nothing');
      });
    });

    test('and moves it only while it is covered', () {
      run((time) {
        look(time);
        choose(time, part);
        final before = program.commands.length;
        share.sharedPart!.place(other);
        time.flushMicrotasks();
        expect(program.commands, hasLength(before));
        share.cover(cover);
        share.sharedPart!.place(other);
        time.flushMicrotasks();
        expect(said().sublist(before), ['cover', 'area']);
        expect(share.sharedPart!.part, other);
      });
    });

    test('until the screen changes, also if the old size comes back', () {
      run((time) {
        look(time);
        choose(time, part);
        final before = changes;
        resize(time, 1280, 1024);
        expect(changes, greaterThan(before));
        expect(share.framing, Framing.lost);
        expect(share.look!.size.value, (width: 1280, height: 1024));
        expect(share.area, isNull);
        resize(time, 1920, 1440);
        expect(share.framing, Framing.lost);
        share.cover(cover);
        share.sharedPart!.place(ScreenPart.middle((width: 1280, height: 1024)));
        expect(share.framing, Framing.lost);
        share.sharedPart!.place(part);
        expect(share.framing, Framing.part);
      });
    });

    test('and shows the person all of it only while they look', () {
      run((time) {
        look(time);
        final seen = <PreviewPicture>[];
        final pictures = share.look!.pictures.listen(seen.add);
        time.flushMicrotasks();
        expect(program.commands.last, {'look': true});
        program
          ..say({'is': 'preview', 'width': 2, 'height': 1})
          ..writeBytes(List.filled(8, 7));
        time.flushMicrotasks();
        expect(seen.single.width, 2);
        pictures.cancel();
        time.flushMicrotasks();
        expect(program.commands, contains(equals({'look': false})));
        expect(program.commands, contains(equals({'preview': null})));
      });
    });
  });

  group('is enlarged', () {
    const source = (id: 1, isWindow: false);

    test('once the program can, and only when that changes', () {
      run((time) {
        connect(time);
        share.zoom(isOn: true);
        expect(share.zooming, Zooming.impossible);
        final before = changes;
        zooms.complete(true);
        time.flushMicrotasks();
        expect(share.zooming, Zooming.off);
        expect(changes, greaterThan(before));
        share
          ..zoom(isOn: true)
          ..zoom(isOn: true);
        time.flushMicrotasks();
        expect(program.commands.last, {'zoom': true});
        expect(share.zooming, Zooming.on);
        expect(share.area, isNull);
        share.zoom(isOn: false);
        time.flushMicrotasks();
        expect(share.zooming, Zooming.off);
        expect(share.area, PointedDot.everything);
        expect(program.commands.where((command) => nameOf(command) == 'zoom'), [
          {'zoom': true},
          {'zoom': false},
        ]);
        share.stop();
        expect(share.zooming, Zooming.impossible);
      });
    });

    test('not if nobody asked for it at the start', () {
      run((time) {
        zooms.complete(true);
        choose(time, mayZoom: false);
        share.zoom(isOn: true);
        time.flushMicrotasks();
        expect(share.zooming, Zooming.impossible);
        expect(program.commands.map(nameOf), isNot(contains('zoom')));
      });
    });

    test('not where the program can not', () {
      run((time) {
        zooms.complete(false);
        connect(time);
        share.zoom(isOn: true);
        time.flushMicrotasks();
        expect(share.zooming, Zooming.impossible);
        expect(program.commands.map(nameOf), isNot(contains('zoom')));
      });
    });

    test('with what the person picked from our list only by the card', () {
      run((time) {
        zooms.complete(true);
        final encoder = const EncoderChoice().zooming(mayZoom: true);
        share.start(_limits, source: source, encoder: encoder).ignore();
        program.say({'is': 'encoded_by', 'encoder': 'nvenc'});
        program.say({'is': 'chosen', 'width': 1920, 'height': 1080});
        time.flushMicrotasks();
        expect(share.zooming, Zooming.off);
        program.say({'is': 'encoded_by', 'encoder': 'processor'});
        time.flushMicrotasks();
        expect(share.zooming, Zooming.impossible);
      });
    });

    test('not if it is a stream from OBS, which the program would end', () {
      run((time) {
        zooms.complete(true);
        share.receive(_limits, port: 47009, password: 'p').ignore();
        program.say({'is': 'chosen', 'width': 1920, 'height': 1080});
        time.flushMicrotasks();
        share.zoom(isOn: true);
        time.flushMicrotasks();
        expect(share.zooming, Zooming.impossible);
        expect(program.commands.map(nameOf), isNot(contains('zoom')));
      });
    });
  });

  test('says what encodes the picture, also when that changes', () {
    run((time) {
      program.say({'is': 'encoded_by', 'encoder': 'nvenc'});
      connect(time);
      expect(share.encoder, ShareEncoder.nvenc);
      expect(share.sentAs, ShareFormat.h264);
      final before = changes;
      program
        ..say({'is': 'encoded_by', 'encoder': 'processor'})
        ..say({'is': 'lost'});
      time.flushMicrotasks();
      expect(share.encoder, ShareEncoder.processor);
      expect(share.isEncrypted, isFalse);
      expect(changes, greaterThan(before));
      time.elapse(const Duration(seconds: 1));
      expect(asked, 2);
    });
  });

  group('in a newer format', () {
    const h265 = {ShareFormat.h265};
    const choice = EncoderChoice(ShareEncoder.nvenc, 5, ShareFormat.h265);
    List<Object?> changes() => [
      for (final command in program.commands)
        if (command case {'format': final String format}) format,
    ];

    void begin(FakeAsync time) {
      share.start(_limits, encoder: choice).then((_) => share.use(keys));
      program
        ..say({'is': 'chosen', 'width': 1920, 'height': 1080})
        ..say({'is': 'encoded_by', 'encoder': 'nvenc', 'format': 'h265'});
      time.flushMicrotasks();
      program
        ..say({'is': 'connected'})
        ..say({'is': 'encrypted'});
      time.flushMicrotasks();
    }

    test('goes on as H.264 at once for a viewer who needs that', () {
      run((time) {
        begin(time);
        share.fitViewers(h265);
        expect(share.format!.now, ShareFormat.h265);
        expect(share.sentAs, ShareFormat.h265);
        expect(changes(), isEmpty);
        share
          ..fitViewers(const {ShareFormat.av1})
          ..fitViewers(const {});
        time.flushMicrotasks();
        expect(changes(), ['h264']);
        expect(share.format!.isForViewers, isTrue);
        program
          ..say({'is': 'encoded_by', 'encoder': 'nvenc'})
          ..say({'is': 'lost'});
        time.flushMicrotasks();
        expect(share.isEncrypted, isFalse);
        expect(share.format!.now, ShareFormat.h264);
        expect(share.sentAs, ShareFormat.h264);
        // It needs a new token.
        time.elapse(const Duration(seconds: 1));
        expect(asked, 2);
      });
    });

    test('comes back to it once nobody needs H.264 for a while', () {
      run((time) {
        begin(time);
        share
          ..fitViewers(const {})
          ..fitViewers(h265);
        time.elapse(const Duration(seconds: 29));
        // Someone else came, so the time starts again.
        share
          ..fitViewers(const {})
          ..fitViewers(h265);
        time.elapse(const Duration(seconds: 29));
        expect(changes(), ['h264']);
        time.elapse(const Duration(seconds: 1));
        expect(changes(), ['h264', 'h265']);
        expect(share.format!.isForViewers, isFalse);
        time.elapse(const Duration(minutes: 1));
        expect(changes(), hasLength(2));
      });
    });

    test('changes nothing after its end', () {
      run((time) {
        begin(time);
        share
          ..fitViewers(const {})
          ..fitViewers(h265)
          ..stop();
        time.flushMicrotasks();
        share.fitViewers(const {});
        program.end();
        time.elapse(const Duration(minutes: 1));
        expect(changes(), ['h264']);
      });
    });

    test('is only for those who chose one', () {
      run((time) {
        connect(time);
        share
          ..fitViewers(const {})
          ..fitViewers(h265);
        time.elapse(const Duration(minutes: 1));
        expect(changes(), isEmpty);
        expect(share.format, isNull);
      });
    });
  });

  test('asks the server for a place only once something is chosen', () {
    run((time) {
      bool? hasChosen;
      share.start(_limits).then((chosen) => hasChosen = chosen);
      time.flushMicrotasks();
      expect(program.commands.map(nameOf), ['start']);
      expect(asked, 0);
      expect(share.height, isNull);
      program.say({'is': 'chosen', 'width': 1920, 'height': 1440});
      time.flushMicrotasks();
      expect(share.height, 1440);
      expect(hasChosen, isTrue);
      expect(program.commands.map(nameOf), ['start']);
      share.use(keys);
      time.flushMicrotasks();
      expect(asked, 1);
      final commands = program.commands.map(nameOf).toList();
      expect(commands, unorderedEquals(['start', 'key', 'use', 'connect']));
      expect(commands.indexOf('use'), greaterThan(commands.indexOf('key')));
      expect(
        program.commands,
        contains(
          equals({
            'connect': {
              'address': 'wss://a.example',
              'token': 'token',
              'track': 'watch:g',
            },
          }),
        ),
      );
    });
  });

  group('a stream from OBS', () {
    /// Waits for it, and then lets it begin.
    void stream(FakeAsync time, {bool begins = true}) {
      share
          .receive(_limits, port: 47009, password: 'p')
          .then((_) => share.use(keys, sound: 'watch-sound:g'))
          .ignore();
      time.flushMicrotasks();
      if (!begins) return;
      program.say({'is': 'chosen', 'width': 1920, 'height': 1080});
      time.flushMicrotasks();
      program
        ..say({'is': 'connected'})
        ..say({'is': 'encrypted'});
      time.flushMicrotasks();
    }

    test('connects once it has begun, with its sound', () {
      run((time) {
        stream(time, begins: false);
        expect(share.isStream, isTrue);
        expect(asked, 0);
        expect(program.commands.map(nameOf), ['receive', 'open']);
        stream(time);
        expect(share.height, 1080);
        expect(share.isEncrypted, isTrue);
        expect('${program.commands}', contains('sound: watch-sound:g'));
      });
    });

    test('says what to change in OBS, and goes on', () {
      run((time) {
        stream(time, begins: false);
        for (final (what, words) in [
          ('service', 'Service to WHIP'),
          ('password', 'Bearer Token'),
          ('settings', 'H.264'),
          ('key_frames', 'Keyframe Interval'),
        ]) {
          program.say({'is': 'problem', 'what': what});
          time.flushMicrotasks();
          expect(problems.last, contains(words));
        }
        expect(end, isNull);
      });
    });

    test('says why it ended, unless the person ended it in OBS', () {
      for (final (why, words) in [
        ('stream_ended', 'nothing'),
        ('port_taken', 'Another program'),
        ('too_tall', '720 lines'),
        ('too_fast', '30 frames'),
        ('too_much_data', '8000 kilobits'),
        ('not_understood', 'takes your stream'),
      ]) {
        run((time) {
          stream(time);
          share.limit(const PartLimits(frameRate: 30, height: 720, kbps: 8000));
          program
            ..say({'is': 'ended', 'why': why})
            ..end();
          time.flushMicrotasks();
          expect(end, contains(words));
        });
      }
    });

    test('pauses and goes on', () {
      run((time) {
        stream(time);
        program.heard.clear();
        for (final isHeld in [false, true, true, false]) {
          share.hold(isHeld: isHeld);
        }
        time.flushMicrotasks();
        expect(program.commands, [
          {'hold': true},
          {'hold': false},
        ]);
      });
    });

    test('connects again when more is allowed', () {
      run((time) {
        stream(time);
        program.heard.clear();
        share.connectAgain();
        time.flushMicrotasks();
        expect(asked, 2);
        expect(program.commands.map(nameOf), ['connect']);
        share
          ..stop()
          ..connectAgain();
        time.flushMicrotasks();
        expect(asked, 2);
      });
    });
  });

  test('is encrypted only while the program says so', () {
    run((time) {
      connect(time);
      expect(share.isEncrypted, isTrue);
      expect(changes, greaterThan(0));
      changes = 0;
      program.say({'is': 'lost'});
      time.flushMicrotasks();
      expect(share.isEncrypted, isFalse);
      expect(changes, 1);
    });
  });

  test('is not encrypted while the app has no keys', () {
    run((time) {
      connect(time);
      keys.clear();
      expect(share.isEncrypted, isFalse);
      keys.load(0, {'watch:g': Uint8List(32)});
      time.flushMicrotasks();
      expect(share.isEncrypted, isTrue);
      keys.isLendingPaused = true;
      expect(share.isEncrypted, isFalse);
    });
  });

  test('goes on in the next group with nothing left of the last one', () {
    run((time) {
      connect(time);
      program.heard.clear();
      keys.clear();
      share.use(null);
      expect(share.isEncrypted, isFalse);
      time.flushMicrotasks();
      expect(program.commands.map(nameOf).toSet(), {'use', 'forget'});
      expect(program.commands.first, {
        'use': {'slot': null},
      });
      expect(nameOf(program.commands.last), 'forget');
      program.heard.clear();
      final next = keysOf('watch:h', 9);
      share.use(next);
      time.flushMicrotasks();
      final commands = program.commands.map(nameOf).toList();
      expect(commands, unorderedEquals(['key', 'use', 'connect']));
      expect(commands.indexOf('use'), greaterThan(commands.indexOf('key')));
      expect('${program.commands}', contains('track: watch:h'));
      expect(share.isEncrypted, isFalse);
      program.say({'is': 'encrypted'});
      time.flushMicrotasks();
      expect(share.isEncrypted, isTrue);
      next.clear();
      time.flushMicrotasks();
    });
  });

  test('gets no key of the next group before its place', () {
    run((time) {
      connect(time);
      askForPlace = () async => null;
      program.heard.clear();
      final next = keysOf('watch:h', 9);
      share.use(next);
      time.elapse(const Duration(seconds: 3));
      expect(program.commands.map(nameOf), isNot(contains('key')));
      askForPlace = () async => _place;
      time.elapse(const Duration(seconds: 1));
      expect(program.commands.map(nameOf).last, 'connect');
      expect(program.commands.map(nameOf), contains('key'));
      next.clear();
      time.flushMicrotasks();
    });
  });

  test('uses only the newest group when they change quickly', () {
    run((time) {
      connect(time);
      program.heard.clear();
      final skipped = keysOf('watch:h', 8);
      final next = keysOf('watch:i', 9);
      share
        ..use(skipped)
        ..use(next);
      time.flushMicrotasks();
      expect(
        program.commands.where((one) => nameOf(one) == 'connect').toString(),
        allOf(contains('watch:i'), isNot(contains('watch:h'))),
      );
      expect(asked, 2);
      next.clear();
      skipped.clear();
      time.flushMicrotasks();
    });
  });

  test('gets a new place when the connection is lost', () {
    run((time) {
      connect(time);
      program.say({'is': 'lost'});
      time.elapse(const Duration(seconds: 2));
      expect(asked, 2);
      expect(nameOf(program.commands.last), 'connect');
    });
  });

  test('keeps asking while the server has no place for it now', () {
    run((time) {
      askForPlace = () async => asked < 3 ? null : _place;
      choose(time);
      expect(program.commands.map(nameOf), isNot(contains('connect')));
      time.elapse(const Duration(seconds: 5));
      expect(asked, 3);
      expect(nameOf(program.commands.last), 'connect');
      expect(end, isNull);
    });
  });

  test('gives up when it can not connect for long', () {
    run((time) {
      connect(time);
      askForPlace = () async => null;
      program.say({'is': 'lost'});
      time.elapse(const Duration(seconds: 29));
      expect(program.commands, isNot(contains('stop')));
      time.elapse(const Duration(seconds: 2));
      expect(program.commands, contains('stop'));
      program.end();
      time.flushMicrotasks();
      expect(end, contains('connection'));
    });
  });

  test('never connects to an address that is not protected', () {
    run((time) {
      askForPlace = () async => throw const CallAccessException('No.');
      choose(time);
      expect(program.commands, contains('stop'));
      program.end();
      time.flushMicrotasks();
      expect(end, 'No.');
    });
  });

  test('ends when the person may not share any more', () {
    run((time) {
      connect(time);
      askForPlace = () async => throw const CallException('You may not.');
      program.say({'is': 'lost'});
      time.elapse(const Duration(seconds: 2));
      expect(program.commands, contains('stop'));
      program.end();
      time.flushMicrotasks();
      expect(end, 'You may not.');
      final before = asked;
      time.elapse(const Duration(minutes: 1));
      expect(asked, before);
    });
  });

  test('says nothing when the person chose nothing or closed the window', () {
    for (final why in ['nothing_chosen', 'capture_ended', 'stopped']) {
      run((time) {
        if (why == 'nothing_chosen') {
          share.start(_limits).ignore();
        } else {
          connect(time);
        }
        program
          ..say({'is': 'ended', 'why': why})
          ..end();
        time.flushMicrotasks();
        expect(end, 'nothing', reason: why);
      });
    }
  });

  test('says why a share ended by itself', () {
    for (final (why, words) in [
      ('not_encrypted', 'encryption'),
      ('cannot_capture', 'stopped working'),
    ]) {
      run((time) {
        connect(time);
        program
          ..say({'is': 'ended', 'why': why})
          ..end();
        time.flushMicrotasks();
        expect(end, contains(words));
        expect(share.isEncrypted, isFalse);
      });
    }
  });

  test('gives the key back only once the program has ended', () {
    run((time) {
      connect(time);
      final next = SharePart(FakeProgram());
      share.stop();
      time.flushMicrotasks();
      expect(() => keys.lend(next, 'x'), throwsStateError);
      program.end();
      time.flushMicrotasks();
      expect(end, 'nothing');
      keys
        ..lend(next, 'x')
        ..takeBack(next);
      next.stop();
      time.elapse(const Duration(seconds: 3));
    });
  });

  test('takes no key when it is stopped while the person chooses', () {
    run((time) {
      share.start(_limits).ignore();
      time.flushMicrotasks();
      share.stop();
      program.say({'is': 'chosen', 'width': 1920, 'height': 1440});
      time.flushMicrotasks();
      expect(program.commands.map(nameOf), ['start', 'stop']);
      expect(asked, 0);
    });
  });

  test('sends a light size only if the upload has room for it', () {
    const limits = PartLimits(
      frameRate: 30,
      height: null,
      kbps: 8000,
      hasLight: true,
    );
    Object? light(Object? command) =>
        // ignore: avoid_dynamic_calls
        ((command! as Map).values.single as Map)['limits']?['light'] ??
        ((command as Map).values.single as Map)['light'];
    for (final inTwoSizes in [false, true]) {
      run((time) {
        share
            .start(
              limits,
              encoder: EncoderChoice(
                ShareEncoder.automatic,
                EncoderChoice.bestPreset,
                ShareFormat.h264,
                inTwoSizes,
              ),
            )
            .ignore();
        time.flushMicrotasks();
        final sent = {'height': 540, 'kbps': 1200};
        expect(light(program.commands.last), inTwoSizes ? sent : null);
        if (!inTwoSizes) return;
        share.limit(limits.withoutLight);
        time.flushMicrotasks();
        expect(light(program.commands.last), isNull);
      });
    }
  });

  test('says new limits to the program only when they change', () {
    run((time) {
      connect(time);
      const less = PartLimits(frameRate: 30, height: 720, kbps: 4000);
      share
        ..limit(_limits)
        ..limit(less)
        ..limit(less);
      time.flushMicrotasks();
      expect(program.commands.map(nameOf).where((one) => one == 'limit'), [
        'limit',
      ]);
    });
  });
}
