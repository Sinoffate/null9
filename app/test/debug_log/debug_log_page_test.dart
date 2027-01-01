import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/debug_log/debug_log.dart';
import 'package:null9/debug_log/debug_log_page.dart';
import 'package:null9/debug_log/log_entry.dart';
import 'package:null9/files/file_saver.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';

import '../fake_settings_store.dart';

/// A log without a disk, which widget tests can't wait for.
class _Log extends DebugLog {
  String text = '2027-01-10T12:00:00.000Z one\n2027-01-10T12:00:01.000Z two\n';

  @override
  void add(LogEntry entry) => text += entry.write(DateTime.utc(2027));

  @override
  Future<String> read() async => text;

  @override
  Future<void> clear() async => text = '';
}

class _Saver implements FileSaver {
  String? saved;
  bool isBroken = false;

  @override
  Future<bool> save(String name, Future<void> Function(File) download) async {
    if (isBroken) throw const FileSystemException();
    final folder = Directory.systemTemp.createTempSync();
    final file = File('${folder.path}/$name');
    await download(file);
    saved = file.readAsStringSync();
    folder.deleteSync(recursive: true);
    return true;
  }
}

void main() {
  late _Log log;
  late _Saver saver;
  late Settings settings;

  Future<void> open(WidgetTester tester) async {
    log = _Log();
    saver = _Saver();
    settings = Settings(FakeSettingsStore());
    await tester.pumpWidget(
      MaterialApp(
        theme: Palette.of(Look.standard).theme,
        home: Scaffold(
          body: DebugLogPage(settings: settings, log: log, saver: saver),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('copies and saves exactly what it shows', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    await open(tester);
    final shown = log.text;
    for (final line in shown.trim().split('\n')) {
      expect(find.text(line), findsOneWidget);
    }
    // What comes later is not on the screen, so it is not in the copy either.
    log.text += '2027-01-10T12:00:02.000Z three\n';
    await tester.tap(find.text('Copy'));
    await tester.pumpAndSettle();
    expect(copied, shown);
    await tester.runAsync(() async {
      await tester.tap(find.text('Save to a file'));
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pumpAndSettle();
    expect(saver.saved, shown);
    expect(find.text('Saved.'), findsOneWidget);

    await tester.tap(find.text('Refresh'));
    await tester.pumpAndSettle();
    expect(find.text('2027-01-10T12:00:02.000Z three'), findsOneWidget);
  });

  testWidgets('says when it could not be saved', (tester) async {
    await open(tester);
    saver.isBroken = true;
    await tester.tap(find.text('Save to a file'));
    await tester.pumpAndSettle();
    expect(find.text('Could not save it there.'), findsOneWidget);
  });

  testWidgets('opens from a link, before signing in without the switch', (
    tester,
  ) async {
    for (final settings in [null, Settings(FakeSettingsStore())]) {
      await tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          theme: Palette.of(Look.standard).theme,
          home: Scaffold(body: DebugLogLink(settings: settings)),
        ),
      );
      await tester.tap(find.text('Open the debug log'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Save to a file'), findsOneWidget);
      expect(
        find.text('Keep a debug log'),
        settings == null ? findsNothing : findsOneWidget,
      );
    }
  });

  testWidgets('turning it off empties it', (tester) async {
    await open(tester);
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    expect(DebugLog.isOnIn(settings), isFalse);
    expect(find.text('The log is empty.'), findsOneWidget);
    expect(log.text, isEmpty);
  });
}
