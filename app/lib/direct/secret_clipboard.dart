import 'dart:io';

import 'package:flutter/services.dart';

import 'windows_clipboard.dart';

const _channel = MethodChannel('null9/clipboard');

/// Copies [text] so that Android doesn't show it in its preview, and Windows keeps it out of
/// its history. Linux gets it like any other text. Throws a [PlatformException] if that does
/// not work.
Future<void> copySecret(String text) async {
  if (Platform.isAndroid) {
    await _channel.invokeMethod<void>('copySecret', text);
  } else if (Platform.isWindows) {
    await copySecretOnWindows(text);
  } else {
    await Clipboard.setData(ClipboardData(text: text));
  }
}
