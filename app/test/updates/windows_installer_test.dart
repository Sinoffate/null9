import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/updates/release.dart';
import 'package:null9/updates/update_download.dart';
import 'package:null9/updates/update_file.dart';
import 'package:null9/updates/update_installer.dart';

void main() {
  WindowsInstaller? find(String executable, {String? data}) =>
      WindowsInstaller.find(
        executable: executable,
        environment: {'LOCALAPPDATA': ?data},
      );

  test('updates only the app that our installer put there', () {
    const data = r'C:\Users\Ann\AppData\Local';
    expect(
      find(r'C:\Users\Ann\AppData\Local\Programs\Null9\null9.exe', data: data),
      isNotNull,
    );
    expect(
      find(r'c:\users\ann\appdata\local\programs\null9\Null9.exe', data: data),
      isNotNull,
    );
    expect(find(r'C:\Null9\null9.exe', data: data), isNull);
    expect(find(r'\Programs\Null9\null9.exe', data: ''), isNull);
    expect(find(r'C:\Null9\null9.exe'), isNull);
  });

  test('starts the checked file while nothing can change it', () async {
    final home = await Directory.systemTemp.createTemp('null9-test-');
    // Any program will do. This one ends at once.
    final program = File(
      '${Platform.environment['SystemRoot']}\\System32\\whoami.exe',
    ).readAsBytesSync();
    final list = jsonEncode({
      'format': 1,
      'version': '0.3.0',
      'files': [
        {
          'system': 'windows-x64',
          'name': 'null9-windows-x64.exe',
          'size': program.length,
          'sha256': '${sha256.convert(program)}',
        },
      ],
    });
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen(
      (request) => request.response
        ..add(request.uri.path.endsWith('.exe') ? program : utf8.encode(list))
        ..close(),
    );
    final update = await UpdateDownload(
      system: UpdateSystem.windows,
      folder: () async => home,
      downloads: Uri.parse('http://127.0.0.1:${server.port}/'),
      isSigned: ({required list, required signature, required isTest}) async =>
          true,
    ).fetch([const AppVersion(0, 3, 0)], installed: const AppVersion(0, 2, 0));

    final other = File('${home.path}\\other.exe')..writeAsStringSync('bad');
    expect(
      () => update.file.writeAsBytesSync([1, 2, 3]),
      throwsA(isA<FileSystemException>()),
    );
    expect(update.file.deleteSync, throwsA(isA<FileSystemException>()));
    expect(
      () => other.renameSync(update.file.path),
      throwsA(isA<FileSystemException>()),
    );
    expect(
      () => update.file.parent.renameSync('${home.path}\\moved'),
      throwsA(isA<FileSystemException>()),
    );
    await find(
      r'C:\Local\Programs\Null9\null9.exe',
      data: r'C:\Local',
    )!.start(update);
    expect([await for (final part in update.read()) ...part], program);

    await server.close(force: true);
    // The program may take a moment to end.
    await Future<void>.delayed(const Duration(seconds: 3));
    await update.delete();
    await home.delete(recursive: true);
  }, testOn: 'windows');
}
