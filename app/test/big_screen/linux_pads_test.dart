@TestOn('linux')
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/big_screen/linux_pads.dart';
import 'package:null9/big_screen/pads.dart';

/// Folders like those of the kernel, with a plain file in place of each device.
class FakeKernel {
  FakeKernel() : root = Directory.systemTemp.createTempSync('pads') {
    Directory('${root.path}/dev').createSync();
    addTearDown(() => root.deleteSync(recursive: true));
  }

  final Directory root;

  late final pads = LinuxPads(
    devices: '${root.path}/dev',
    about: '${root.path}/sys',
  );

  static const gamepadKeys = '7cdb000000000000 0 0 0 0';
  static const keyboardKeys = 'fffffffffffffffe';

  void plugIn(
    String name, {
    String vendor = '1234',
    String product = '1',
    String keys = gamepadKeys,
  }) {
    final about = '${root.path}/sys/$name/device';
    for (final (file, text) in [
      ('capabilities/key', keys),
      ('id/vendor', vendor),
      ('id/product', product),
    ]) {
      File('$about/$file')
        ..createSync(recursive: true)
        ..writeAsStringSync('$text\n');
    }
    File('${root.path}/dev/$name').createSync();
  }

  void pullOut(String name) => File('${root.path}/dev/$name').deleteSync();

  void send(String name, int type, int code, int value) {
    final event = ByteData(24)
      ..setUint16(16, type, Endian.host)
      ..setUint16(18, code, Endian.host)
      ..setInt32(20, value, Endian.host);
    File('${root.path}/dev/$name')
        .writeAsBytesSync(event.buffer.asUint8List(), mode: FileMode.append);
  }

  /// What this program has open.
  Iterable<String> get openFiles => [
    for (final one in Directory('/proc/self/fd').listSync(followLinks: false))
      if (one is Link) ?_targetOf(one),
  ];

  static String? _targetOf(Link link) {
    try {
      return link.targetSync();
    } on FileSystemException {
      return null;
    }
  }

  void key(String name, int code, int value) => send(name, 1, code, value);
}

void main() {
  late FakeKernel kernel;
  late List<String> heard;

  String say(PadPress press) =>
      '${press.button.name} ${press.isDown ? 'down' : 'up'}';

  setUp(() {
    kernel = FakeKernel();
    heard = [];
    kernel.pads.presses.listen((press) => heard.add(say(press)));
    addTearDown(kernel.pads.dispose);
  });

  test('hears the four buttons by their place', () {
    kernel.plugIn('event3', vendor: '054c');
    kernel.pads.open();
    for (final code in [0x130, 0x131, 0x133, 0x134]) {
      kernel.key('event3', code, 1);
    }
    kernel.pads.poll();
    expect(heard, ['select down', 'back down', 'deafen down', 'mute down']);
    expect(kernel.pads.signs.value, PadSigns.shapes);
  });

  test('knows that Xbox gamepads have two of them swapped', () {
    kernel.plugIn('event3', vendor: '045e');
    kernel.pads.open();
    kernel.key('event3', 0x133, 1);
    kernel.key('event3', 0x134, 1);
    kernel.pads.poll();
    expect(heard, ['mute down', 'deafen down']);
    expect(kernel.pads.signs.value, PadSigns.letters);
  });

  test('hears nothing before it is opened and after it is closed', () {
    kernel.plugIn('event3');
    kernel.pads.open();
    kernel.key('event3', 0x130, 1);
    kernel.pads.poll();
    expect(heard, ['select down']);
    kernel.pads.close();
    // Whatever was held is let go.
    expect(heard, ['select down', 'select up']);
    expect(kernel.pads.signs.value, isNull);
    // It is not even open any more, so a press in a game can't be read.
    expect(kernel.openFiles, isNot(contains(endsWith('/dev/event3'))));
    kernel.key('event3', 0x133, 1);
    kernel.pads.presses.listen((_) => fail('It is closed'));
    expect(heard, hasLength(2));
  });

  test('never opens a keyboard', () {
    kernel.plugIn('event0', keys: FakeKernel.keyboardKeys);
    kernel.pads.open();
    expect(kernel.openFiles, isNot(contains(endsWith('/dev/event0'))));
    expect(kernel.pads.signs.value, isNull);
  });

  test('takes the pad and the stick as directions', () {
    kernel.plugIn('event3');
    kernel.pads.open();
    kernel
      ..send('event3', 3, 0x11, -1)
      ..send('event3', 3, 0x11, 0)
      ..send('event3', 3, 0x00, 30000)
      // A thumb that shakes.
      ..send('event3', 3, 0x00, 18000)
      ..send('event3', 3, 0x00, 25000)
      ..send('event3', 3, 0x00, 2000);
    kernel.pads.poll();
    expect(heard, ['up down', 'up up', 'right down', 'right up']);
  });

  test('uses only the gamepad of Steam if there is one', () {
    kernel
      ..plugIn('event3', vendor: '054c')
      ..plugIn('event4', vendor: '28de', product: '11ff');
    kernel.pads.open();
    kernel.key('event4', 0x130, 1);
    kernel.pads.poll();
    expect(heard, ['select down']);
    expect(kernel.openFiles, isNot(contains(endsWith('/dev/event3'))));
  });

  test('lets go when the gamepad is gone', () async {
    kernel.plugIn('event3');
    kernel.pads.open();
    kernel.key('event3', 0x133, 1);
    kernel.pads.poll();
    kernel.pullOut('event3');
    await Future<void>.delayed(const Duration(milliseconds: 700));
    expect(heard, ['deafen down', 'deafen up']);
    expect(kernel.pads.signs.value, isNull);
  });

  test('finds a gamepad that took the name of a keyboard', () async {
    kernel.plugIn('event3', keys: FakeKernel.keyboardKeys);
    kernel.pads.open();
    await Future<void>.delayed(const Duration(milliseconds: 600));
    expect(kernel.pads.signs.value, isNull);
    kernel.plugIn('event3');
    await Future<void>.delayed(const Duration(milliseconds: 2200));
    expect(kernel.pads.signs.value, isNotNull);
  });
}
