import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'pads.dart';

/// Gamepads under Linux, as the kernel tells about them.
///
/// Every app may read these files all the time, also behind a game. So whoever opens this
/// has to close it once Null9 is not in front.
class LinuxPads extends PolledPads {
  /// The folders are other ones in tests.
  LinuxPads({this._devices = '/dev/input', this._about = '/sys/class/input'});

  final String _devices;
  final String _about;
  final _pads = <String, _Pad>{};
  final _sinceLook = Stopwatch();

  /// The devices that are no gamepads, so that they aren't read about at every look. Another
  /// device can take the name of one in between, so they are asked again now and then.
  final _others = <String>{};
  int _looks = 0;
  static const _askAgain = 4;

  /// How often to look for gamepads that came or went.
  static const _look = Duration(milliseconds: 500);

  static const _size = 24, _most = 64;
  late final Pointer<Uint8> _buffer = malloc<Uint8>(_size * _most);
  var _hasBuffer = false;

  @override
  void poll() {
    if (!_sinceLook.isRunning || _sinceLook.elapsed >= _look) {
      _sinceLook
        ..reset()
        ..start();
      _lookForPads();
    }
    _pads.values.toList().forEach(_read);
  }

  @override
  void forgetAll() {
    for (final pad in _pads.values) {
      _Libc.close(pad.file);
    }
    _pads.clear();
    _others.clear();
    _looks = 0;
    _sinceLook
      ..stop()
      ..reset();
  }

  @override
  void dispose() {
    super.dispose();
    if (_hasBuffer) malloc.free(_buffer);
    _hasBuffer = false;
  }

  void _lookForPads() {
    final names = <String>{};
    try {
      for (final file in Directory(_devices).listSync(followLinks: false)) {
        final name = file.uri.pathSegments.lastWhere((part) => part.isNotEmpty);
        if (name.startsWith('event')) names.add(name);
      }
    } on FileSystemException {
      // There are none, or a sandbox hides them.
    }
    if (_looks++ % _askAgain == 0) _others.clear();
    var about = {
      for (final name in names)
        if (!_others.contains(name))
          name: ?_pads[name]?.about ?? PadAbout.read('$_about/$name/device'),
    };
    _others
      ..clear()
      ..addAll(names.where((name) => !about.containsKey(name)));
    // Steam makes gamepads of its own from the real ones, and both would count.
    if (about.values.any((one) => one.isFromSteam)) {
      about = {
        for (final MapEntry(:key, :value) in about.entries)
          if (value.isFromSteam) key: value,
      };
    }
    for (final name in _pads.keys.toList()) {
      if (about.containsKey(name)) continue;
      _Libc.close(_pads.remove(name)!.file);
      letGo(name);
    }
    for (final MapEntry(key: name, value: one) in about.entries) {
      if (_pads.containsKey(name)) continue;
      final file = _Libc.open('$_devices/$name');
      // Without the right to read it, it is as if it wasn't there.
      if (file < 0) continue;
      _pads[name] = _Pad(name, file, one)..measure();
    }
    if (_pads.isEmpty) {
      signs.value = null;
    } else if (signs.value == null) {
      signs.value = _pads.values.first.about.signs;
    }
  }

  void _read(_Pad pad) {
    _hasBuffer = true;
    final got = _Libc.read(pad.file, _buffer.cast(), _size * _most);
    if (got < _size) return;
    final data = ByteData.sublistView(
      Uint8List.fromList(_buffer.asTypedList(got)),
    );
    for (var at = 0; at + _size <= got; at += _size) {
      // The first 16 bytes are the time.
      final type = data.getUint16(at + 16, Endian.host);
      final code = data.getUint16(at + 18, Endian.host);
      final value = data.getInt32(at + 20, Endian.host);
      _take(pad, type, code, value);
    }
  }

  static const _isNews = 0, _isKey = 1, _isAxis = 3, _dropped = 3;

  void _take(_Pad pad, int type, int code, int value) {
    switch (type) {
      // Some presses got lost, so nobody knows what is held.
      case _isNews when code == _dropped:
        letGo(pad.name);
      case _isKey:
        final button = pad.about.buttonOf(code);
        // 2 is the system's own repeating.
        if (button == null || value == 2) return;
        if (value == 1) signs.value = pad.about.signs;
        set(pad.name, button, isDown: value == 1);
      case _isAxis:
        final axis = pad.axes[code];
        if (axis == null) return;
        axis.take(value);
        if (axis.stick.isBack || axis.stick.isAhead) {
          signs.value = pad.about.signs;
        }
        // The pad and the stick can both be out.
        for (final isUpDown in [false, true]) {
          final ways = [
            for (final one in pad.axes.values)
              if (one.isUpDown == isUpDown) one.stick,
          ];
          set(
            pad.name,
            isUpDown ? PadButton.up : PadButton.left,
            isDown: ways.any((one) => one.isBack),
          );
          set(
            pad.name,
            isUpDown ? PadButton.down : PadButton.right,
            isDown: ways.any((one) => one.isAhead),
          );
        }
    }
  }
}

/// What the system says about a gamepad, without opening it.
class PadAbout {
  const PadAbout({
    required this.signs,
    this.isFromSteam = false,
    this.isXbox = false,
  });

  final PadSigns signs;

  /// Whether it is one that Steam makes from a real one.
  final bool isFromSteam;

  /// Whether the names of the left and the upper button are swapped, as in the Linux
  /// driver for Xbox gamepads.
  final bool isXbox;

  static const _south = 0x130;

  /// Null if it is no gamepad. A keyboard is never opened because of this.
  static PadAbout? read(String folder) {
    String of(String name) {
      try {
        return File('$folder/$name').readAsStringSync().trim();
      } on FileSystemException {
        return '';
      }
    }

    if (!_has(of('capabilities/key'), _south)) return null;
    final vendor = of('id/vendor').toLowerCase();
    final product = of('id/product').toLowerCase();
    String driver;
    try {
      driver = Link('$folder/device/driver').targetSync().split('/').last;
    } on FileSystemException {
      driver = '';
    }
    final isXbox = vendor == '045e' || vendor == '28de' || driver == 'xpad';
    return PadAbout(
      isFromSteam: vendor == '28de' && product == '11ff',
      isXbox: isXbox,
      signs: switch (vendor) {
        '054c' => PadSigns.shapes,
        '057e' => PadSigns.nintendo,
        _ => isXbox ? PadSigns.letters : PadSigns.places,
      },
    );
  }

  /// [words] are numbers of 64 bits, the highest first.
  static bool _has(String words, int bit) {
    final all = words.split(' ').reversed.toList();
    final at = bit ~/ 64;
    if (at >= all.length) return false;
    final word = BigInt.tryParse(all[at], radix: 16);
    return word != null && (word >> (bit % 64)).isOdd;
  }

  PadButton? buttonOf(int code) => switch (code) {
    0x130 => PadButton.select,
    0x131 => PadButton.back,
    0x133 => isXbox ? PadButton.mute : PadButton.deafen,
    0x134 => isXbox ? PadButton.deafen : PadButton.mute,
    0x220 => PadButton.up,
    0x221 => PadButton.down,
    0x222 => PadButton.left,
    0x223 => PadButton.right,
    _ => null,
  };
}

class _Axis {
  _Axis({required this.isUpDown, required this.least, required this.most});

  final bool isUpDown;
  int least;
  int most;
  final stick = StickAxis();

  void take(int value) {
    final middle = (least + most) / 2, reach = (most - least) / 2;
    stick.move(reach == 0 ? 0 : (value - middle) / reach);
  }
}

class _Pad {
  _Pad(this.name, this.file, this.about);

  final String name;
  final int file;
  final PadAbout about;

  /// The left stick, and the pad where it counts as another stick.
  final axes = {
    0x00: _Axis(isUpDown: false, least: -32768, most: 32767),
    0x01: _Axis(isUpDown: true, least: -32768, most: 32767),
    0x10: _Axis(isUpDown: false, least: -1, most: 1),
    0x11: _Axis(isUpDown: true, least: -1, most: 1),
  };

  /// Asks how far each goes. One that is out already doesn't count until it moves again.
  void measure() {
    for (final MapEntry(key: code, value: axis) in axes.entries) {
      final info = _Libc.axis(file, code);
      if (info == null || info.most <= info.least) continue;
      axis
        ..least = info.least
        ..most = info.most
        ..take(info.now);
    }
  }
}

/// The few functions of the system that Dart has no way to call: it can't open a file
/// without waiting for what is in it.
abstract final class _Libc {
  static final _all = DynamicLibrary.process();

  static const _readOnly = 0, _noWait = 0x800, _notInherited = 0x80000;

  static final _open = _all
      .lookupFunction<
        Int32 Function(Pointer<Utf8>, Int32, VarArgs<(Int32,)>),
        int Function(Pointer<Utf8>, int, int)
      >('open');
  static final read = _all
      .lookupFunction<
        IntPtr Function(Int32, Pointer<Void>, Size),
        int Function(int, Pointer<Void>, int)
      >('read');
  static final close = _all
      .lookupFunction<Int32 Function(Int32), int Function(int)>('close');
  static final _ioctl = _all
      .lookupFunction<
        Int32 Function(Int32, UnsignedLong, VarArgs<(Pointer<Void>,)>),
        int Function(int, int, Pointer<Void>)
      >('ioctl');

  static int open(String path) {
    final name = path.toNativeUtf8();
    try {
      return _open(name, _readOnly | _noWait | _notInherited, 0);
    } finally {
      malloc.free(name);
    }
  }

  /// EVIOCGABS: the value now, the least, the most, and three more.
  static ({int now, int least, int most})? axis(int file, int code) {
    final info = calloc<Int32>(6);
    try {
      if (_ioctl(file, 0x80184540 + code, info.cast()) < 0) return null;
      return (now: info[0], least: info[1], most: info[2]);
    } finally {
      calloc.free(info);
    }
  }
}
