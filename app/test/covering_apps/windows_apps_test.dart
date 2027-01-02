import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/covering_apps/app_finder.dart';
import 'package:null9/covering_apps/windows_apps.dart';

void main() {
  test('Windows tells the name of a program', () {
    final system = Platform.environment['SystemRoot']!;
    final app = windowsApp('$system\\System32\\cmd.exe')!;
    expect(app.file, 'cmd.exe');
    expect(app.name, 'Windows Command Processor');
    // It has windows of everything.
    expect(windowsApp('$system\\explorer.exe'), isNull);
  }, skip: !Platform.isWindows);

  test('a program that says nothing has the name of its file', () {
    expect(windowsApp(r'C:\nowhere\Mail.exe')!.name, 'Mail');
  }, skip: !Platform.isWindows);

  test('the open windows can be asked for', () async {
    const finder = SystemAppFinder();
    final files = [for (final app in await finder.open()) app.file];
    expect(files.toSet().length, files.length);
    expect(await finder.fileOf('0'), isNull);
    expect(await finder.fileOf('no window'), isNull);
  }, skip: !Platform.isWindows);
}
