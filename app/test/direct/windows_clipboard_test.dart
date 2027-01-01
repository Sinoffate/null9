@TestOn('windows')
library;

import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/direct/windows_clipboard.dart';

void main() {
  /// As another program reads it.
  Future<String> clipboard() async {
    final read = await Process.run('powershell', [
      '-NoProfile',
      '-Command',
      'Get-Clipboard -Raw',
    ]);
    expect(read.exitCode, 0, reason: '${read.stderr}');
    return (read.stdout as String).trimRight();
  }

  bool isKeptOut() {
    final user = DynamicLibrary.open('user32.dll');
    final register = user
        .lookupFunction<
          Uint32 Function(Pointer<Utf16>),
          int Function(Pointer<Utf16>)
        >('RegisterClipboardFormatW');
    final isThere = user
        .lookupFunction<Int32 Function(Uint32), int Function(int)>(
          'IsClipboardFormatAvailable',
        );
    return using(
      (arena) =>
          isThere(
            register(
              'ExcludeClipboardContentFromMonitorProcessing'.toNativeUtf16(
                allocator: arena,
              ),
            ),
          ) !=
          0,
    );
  }

  test(
    'a secret can be pasted, and Windows keeps it out of its history',
    () async {
      final other = await Process.run('powershell', [
        '-NoProfile',
        '-Command',
        "Set-Clipboard 'anything else'",
      ]);
      expect(other.exitCode, 0, reason: '${other.stderr}');
      expect(isKeptOut(), isFalse);

      await copySecretOnWindows('K7QM-2XPA-9TRD');
      expect(isKeptOut(), isTrue);
      expect(await clipboard(), 'K7QM-2XPA-9TRD');

      await copySecretOnWindows('again');
      expect(await clipboard(), 'again');
    },
  );
}
