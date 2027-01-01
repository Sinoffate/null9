import 'dart:io';

import 'package:flutter/services.dart';

const _channel = MethodChannel('null9/clipboard');

/// Copies [text] so that Android doesn't show it in its preview. Other systems get it like
/// any other text.
Future<void> copySecret(String text) async {
  if (Platform.isAndroid) {
    await _channel.invokeMethod<void>('copySecret', text);
  } else {
    await Clipboard.setData(ClipboardData(text: text));
  }
}
