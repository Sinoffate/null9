import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/call/keys/messages.dart';
import 'package:null9/direct/sealed_files.dart';
import 'package:null9/random_id.dart';

import '../fake_null9_api.dart';
import 'synced_app.dart' show loadLibrary;

/// Says that a file is gone only once [answer] completes.
class _SlowApi extends FakeNull9Api {
  final answer = Completer<void>();
  final asked = <String>[];

  @override
  Future<void> downloadFile(
    String fileId,
    File target, {
    required int size,
    void Function(int received)? onProgress,
  }) async {
    asked.add(fileId);
    if (!contents.containsKey(fileId)) await answer.future;
    return super.downloadFile(
      fileId,
      target,
      size: size,
      onProgress: onProgress,
    );
  }
}

void main() {
  setUpAll(loadLibrary);

  late Directory folder;
  late _SlowApi api;
  late SealedFiles files;
  setUp(() {
    folder = Directory.systemTemp.createTempSync('null9-files');
    addTearDown(() => folder.deleteSync(recursive: true));
    api = _SlowApi();
    files = SealedFiles(api, folder: () async => folder);
  });

  /// A file as a message names it, which the server has as [sentAs].
  Future<SealedFile> file(String sentAs) async {
    final sealer = FileSealer();
    final key = sealer.key();
    final bytes = utf8.encode('Notes');
    api.contents[sentAs] = [
      ...await sealer.push(bytes: bytes),
      ...await sealer.finish(),
    ];
    sealer.dispose();
    return SealedFile(
      id: randomId(),
      name: 'notes.txt',
      size: bytes.length,
      mediaType: 'application/octet-stream',
      key: key,
    );
  }

  test('a file under another id comes also while it is looked for', () async {
    final sentAs = randomId();
    final one = await file(sentAs);
    final first = files.bring(one);
    final gone = expectLater(first, throwsA(isA<ApiException>()));
    while (api.asked.isEmpty) {
      await Future<void>.delayed(Duration.zero);
    }
    final second = files.bring(one, sentAs: sentAs);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    api.answer.complete();
    await gone;
    expect(await second, isTrue);
    expect(api.asked, [one.id, sentAs]);
    expect(await files.read(one, limit: 10), utf8.encode('Notes'));
  });
}
