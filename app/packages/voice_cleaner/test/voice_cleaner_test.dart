// The cleaning itself is tested in rust/. This tests that Dart can use it.
import 'dart:ffi';
import 'dart:math';

import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voice_cleaner/src/library.dart' as rust;
import 'package:voice_cleaner/voice_cleaner.dart';

void main() {
  test('opens only the glue that came with the app', () {
    expect(
      gluePath('linux', '/opt/null9/null9'),
      '/opt/null9/lib/libvoice_cleaner_plugin.so',
    );
    expect(
      gluePath('windows', r'C:\Apps\Null9\null9.exe'),
      r'C:\Apps\Null9\voice_cleaner_plugin.dll',
    );
  });

  test('works on desktops only', () {
    expect(VoiceCleaner(system: 'linux').isSupported, isTrue);
    expect(VoiceCleaner(system: 'windows').isSupported, isTrue);
    expect(VoiceCleaner(system: 'android').isSupported, isFalse);
  });

  test('has failed when it cannot reach the microphone', () {
    final cleaner = VoiceCleaner(system: 'linux', connect: (_) => false);
    expect(cleaner.status, CleanerStatus.off);
    cleaner.start();
    expect(cleaner.status, CleanerStatus.failed);
    cleaner.stop();
    expect(cleaner.status, CleanerStatus.off);
  });

  test('takes the noise out of what WebRTC hands over', () async {
    late Pointer<NativeFunction<rust.ProcessFunction>> process;
    final cleaner = VoiceCleaner(
      system: 'linux',
      connect: (function) {
        process = function;
        return true;
      },
    )..start();
    while (cleaner.status == CleanerStatus.starting) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(cleaner.status, CleanerStatus.cleaning);

    final sound = calloc<Float>(480);
    addTearDown(() => calloc.free(sound));
    final random = Random(1);
    var loudest = 0.0;
    for (var piece = 0; piece < 200; piece++) {
      final samples = sound.asTypedList(480);
      for (var i = 0; i < 480; i++) {
        samples[i] = random.nextDouble() * 2000 - 1000;
      }
      process.asFunction<void Function(Pointer<Float>, int)>()(sound, 480);
      if (piece >= 150) loudest = max(loudest, samples.reduce(max));
    }
    expect(loudest, lessThan(200));
    expect(cleaner.slowest, greaterThan(Duration.zero));

    // It lets this pass, because it is much like a voice.
    var time = 0;
    double after(int pieces) {
      final samples = sound.asTypedList(480);
      for (var piece = 0; piece < pieces; piece++) {
        for (var i = 0; i < 480; i++, time++) {
          samples[i] = 0;
          for (var tone = 1; tone <= 20; tone++) {
            samples[i] += 3000 / tone * sin(2 * pi * 150 * tone * time / 48000);
          }
        }
        process.asFunction<void Function(Pointer<Float>, int)>()(sound, 480);
      }
      return samples.map((one) => one.abs()).reduce(max);
    }

    expect(after(20), greaterThan(100));
    VoiceCleaner.rest(true, system: 'android');
    expect(after(1), greaterThan(100));
    VoiceCleaner.rest(true);
    expect(after(20), 0);
    VoiceCleaner.rest(false);
    expect(after(5), greaterThan(100));

    VoiceCleaner(system: 'linux', connect: (_) => true).stop();
    expect(cleaner.status, CleanerStatus.cleaning);
    cleaner.stop();
    expect(cleaner.status, CleanerStatus.off);
  });

  group('listening for trouble', () {
    test('is there on desktops only', () {
      final listener = TroubleListener(
        system: 'android',
        connect: (_) => fail('there is nothing to connect to'),
      )..listen(true);
      expect(listener.heard, isNull);
    });

    test('has nothing to say when it cannot reach the microphone', () {
      final listener = TroubleListener(system: 'linux', connect: (_) => false)
        ..listen(true);
      expect(listener.heard, isNull);
    });

    test('connects only once someone wants it', () {
      var connected = 0;
      final listener = TroubleListener(
        system: 'linux',
        connect: (_) {
          connected++;
          return true;
        },
      )..listen(false);
      expect(connected, 0);
      listener
        ..listen(true)
        ..listen(false)
        ..listen(true)
        ..listen(false);
      expect(connected, 1);
    });

    test('hears a voice that is cut off, and only while it listens', () {
      late Pointer<NativeFunction<rust.ProcessFunction>> process;
      final listener = TroubleListener(
        system: 'linux',
        connect: (function) {
          process = function;
          return true;
        },
      )..listen(true);
      final sound = calloc<Float>(480);
      addTearDown(() => calloc.free(sound));
      Heard play() {
        for (var time = 0; time < 48000; time++) {
          sound[time % 480] = time ~/ 160 % 2 == 0 ? 9000 : -9000;
          if (time % 480 == 479) {
            process.asFunction<void Function(Pointer<Float>, int)>()(
              sound,
              480,
            );
          }
        }
        return listener.heard!;
      }

      final before = listener.heard!;
      final after = play();
      expect(after.loud - before.loud, greaterThan(45));
      expect(after.flat - before.flat, greaterThan(45));
      expect(after.voiced - before.voiced, greaterThan(45));
      listener.listen(false);
      expect(play(), after);
    });
  });

  group('the lift for a soft voice', () {
    late Pointer<NativeFunction<rust.ProcessFunction>> process;
    VoiceLift lift({String system = 'linux', bool connects = true}) =>
        VoiceLift(
          system: system,
          connect: (function) {
            process = function;
            return connects;
          },
        );

    /// How loud a quiet tone is after a second of it.
    double loudest() {
      final sound = calloc<Float>(480);
      var loudest = 0.0;
      for (var piece = 0; piece < 100; piece++) {
        final samples = sound.asTypedList(480);
        for (var i = 0; i < 480; i++) {
          samples[i] = 100 * sin(i * 2 * pi / 48);
        }
        process.asFunction<void Function(Pointer<Float>, int)>()(sound, 480);
        loudest = samples.fold(0, (most, sample) => max(most, sample.abs()));
      }
      calloc.free(sound);
      return loudest;
    }

    test('makes only an open microphone louder, until it stops', () {
      final night = lift();
      addTearDown(() => VoiceLift.setOpen(false, system: 'linux'));
      expect(night.status, NightStatus.off);
      expect(night.start(), isTrue);
      addTearDown(night.stop);
      expect(night.status, NightStatus.on);
      expect(loudest(), closeTo(100, 1));
      VoiceLift.setOpen(true, system: 'linux');
      final lifted = loudest();
      expect(lifted, greaterThan(300));
      expect(lifted / VoiceLift.now, closeTo(100, 2));
      expect(night.isRoomLoud, isTrue);
      night.stop();
      expect(night.status, NightStatus.off);
      expect(night.isRoomLoud, isFalse);
      loudest();
      expect(loudest(), closeTo(100, 1));
      expect(VoiceLift.now, 1);
    });

    test('says that it did not start', () {
      expect(lift(connects: false).start(), isFalse);
      final phone = lift(system: 'android');
      expect(phone.isSupported, isFalse);
      expect(phone.start(), isFalse);
    });
  });
}
