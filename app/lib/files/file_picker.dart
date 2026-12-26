import 'dart:io';

import 'package:file_selector/file_selector.dart' show openFiles;
import 'package:flutter/services.dart';

import 'outgoing_file.dart';

/// Lets the person pick files from their device.
abstract interface class FilePicker {
  /// Answers with nothing if they closed the window. Throws a [FileSystemException]
  /// when a file can't be used.
  Future<List<PickedFile>> pick();
}

/// Uses the system's own file window.
class SystemFilePicker implements FilePicker {
  const SystemFilePicker();

  @override
  Future<List<PickedFile>> pick() async {
    if (Platform.isAndroid) return const AndroidFilePicker().pick();
    return [for (final file in await openFiles()) await fileAt(file.path)];
  }
}

/// Our own code, in MainActivity.kt: the library would hold whole files in memory.
class AndroidFilePicker implements FilePicker {
  const AndroidFilePicker();

  static const _channel = MethodChannel('null9/files');

  @override
  Future<List<PickedFile>> pick() async {
    final picked = await _call<List<Object?>>('pick');
    return [
      for (final file in (picked ?? const []).cast<Map<Object?, Object?>>())
        (
          name: file['name']! as String,
          size: file['size']! as int,
          read: (end) => _read(file['place']! as String, end),
        ),
    ];
  }

  static Stream<List<int>> _read(String place, int? end) async* {
    final id = await _call<int>('open', place);
    try {
      var left = end;
      while (left == null || left > 0) {
        final part = await _call<Uint8List>('read', id);
        if (part == null) return;
        if (left != null && part.length > left) {
          yield Uint8List.sublistView(part, 0, left);
          return;
        }
        yield part;
        if (left != null) left -= part.length;
      }
    } finally {
      await _call<void>('close', id);
    }
  }

  static Future<T?> _call<T>(String method, [Object? argument]) async {
    try {
      return await _channel.invokeMethod<T>(method, argument);
    } on PlatformException catch (error) {
      throw FileSystemException(error.message ?? 'Could not read');
    }
  }
}

/// The file at [path], as if someone had picked it.
Future<PickedFile> fileAt(String path) async {
  final file = File(path);
  return (
    name: file.uri.pathSegments.last,
    size: await file.length(),
    read: (end) => file.openRead(0, end),
  );
}
