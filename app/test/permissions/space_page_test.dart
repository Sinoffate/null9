import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/health/machine_health.dart';
import 'package:null9/permissions/space_page.dart';

import '../health/health_samples.dart';
import 'open_app.dart';

const _mb = 1000 * 1000;

OldFile _old(
  String id,
  int megabytes, {
  bool isPinned = false,
  String channel = 'netcode',
}) => OldFile(
  id: id,
  name: '$id.mp4',
  size: megabytes * _mb,
  channelId: channel,
  authorName: 'Tess',
  sentAt: DateTime(2025, 3, 14, 12),
  isPinned: isPinned,
);

final _clearing = Clearing(
  id: 'c1',
  byId: 'mako',
  byName: 'Mako',
  at: DateTime(2026, 12, 30, 12),
  until: DateTime(2027, 1, 6, 12),
  total: const FilesTotal(37, 1900 * _mb),
);

void main() {
  late OpenApp it;

  setUp(() {
    it = OpenApp();
    it.settings
      ..isTestVersion = true
      ..triesLater = true;
    it.api
      ..serverList = [serverWith(hasClearing: true)]
      ..spaceNow = ServerSpace(
        total: const FilesTotal(4912, 41000 * _mb),
        channels: const [
          ('roadmap', FilesTotal(3000, 28000 * _mb)),
          ('netcode', FilesTotal(1912, 13000 * _mb)),
        ],
        people: const [('Tess', FilesTotal(4912, 41000 * _mb))],
        kinds: const [
          (SharedKind.files, FilesTotal(12, 40000 * _mb)),
          (SharedKind.pictures, FilesTotal(4900, 1000 * _mb)),
        ],
        cleared: [_clearing],
      )
      ..machineNow = const MachineSpace(
        size: 74000 * _mb,
        most: 100000 * _mb,
        servers: [
          ('nullHybrid', FilesTotal(4912, 41000 * _mb)),
          ('Friday raids', FilesTotal(20, 22000 * _mb)),
        ],
        private: FilesTotal(4, 9000 * _mb),
        cleared: FilesTotal(37, 1900 * _mb),
        clearedServers: 2,
        upTo: 'c1',
      )
      ..oldOnes = [
        _old('raid', 96),
        _old('world', 88, channel: 'roadmap'),
        _old('plan', 34, isPinned: true),
      ];
  });

  Future<void> open(WidgetTester tester, {Size size = desktop}) async {
    await it.openSettings(tester, 'Server', size: size);
    await tapOn(tester, find.text('See what takes up space'));
  }

  Future<void> choose(WidgetTester tester, String now, String choice) async {
    await tapOn(tester, find.text(now));
    await tester.tap(find.text(choice).last);
    await tester.pumpAndSettle();
  }

  testDesktop('shows what takes up space, in three ways', (tester) async {
    final semantics = tester.ensureSemantics();
    await open(tester);
    expect(find.text('What takes up space'), findsOneWidget);
    expect(find.text('41 GB'), findsWidgets);
    expect(find.textContaining('in 4,912 files, in the'), findsOneWidget);
    expect(find.bySemanticsLabel('roadmap, 28 GB, 1 of 2'), findsOneWidget);
    await tapOn(tester, find.text('Kind'));
    expect(find.bySemanticsLabel('Pictures, 1.0 GB, 2 of 2'), findsOneWidget);
    await tapOn(tester, find.text('Person'));
    expect(find.bySemanticsLabel('Tess, 41 GB, 1 of 1'), findsOneWidget);
    semantics.dispose();
  });

  testDesktop('clears exactly the ticked files, after a question', (
    tester,
  ) async {
    await open(tester);
    expect(it.api.log, contains('old files ${20 * _mb} 365 everywhere'));
    // The pinned one is not ticked.
    expect(
      find.text('2 of 3 files, 184 MB. The pinned one stays'),
      findsOneWidget,
    );
    await tapOn(tester, find.text('world.mp4'));
    await tapOn(tester, find.text('plan.mp4'));
    // Someone else deletes one while the question is open.
    await tapOn(tester, find.text('Clear 2 files…'));
    expect(find.text('Clear 2 files, 130 MB?'), findsOneWidget);
    it.api.oldOnes.removeWhere((file) => file.id == 'raid');
    await tapOn(tester, find.text('Clear 2 files'));
    expect(it.api.log, contains('clear raid plan, pinned plan'));
    expect(find.text('1 file was cleared'), findsOneWidget);
    expect(find.textContaining('One had been deleted'), findsOneWidget);
    expect(find.text('plan.mp4'), findsNothing);
    expect(find.text('world.mp4'), findsOneWidget);
    // For a screen reader, the focus is on what happened.
    expect(
      Focus.of(tester.element(find.text('1 file was cleared'))).hasFocus,
      isTrue,
    );
  });

  testDesktop('clears nothing without a yes', (tester) async {
    await open(tester);
    await tapOn(tester, find.text('Clear 2 files…'));
    await tapOn(tester, find.text('Cancel'));
    await tapOn(tester, find.text('raid.mp4'));
    await tapOn(tester, find.text('world.mp4'));
    expect(isEnabled(tester, 'Clear files…'), isFalse);
    expect(it.api.log.where((line) => line.startsWith('clear')), isEmpty);
    // The announcement of the new sum.
    await tester.pump(const Duration(seconds: 1));
  });

  testDesktop('looks for other sizes, ages and channels', (tester) async {
    await open(tester);
    await choose(tester, '20 MB', '50 MB');
    expect(it.api.log.last, 'old files ${50 * _mb} 365 everywhere');
    expect(find.text('plan.mp4'), findsNothing);
    await choose(tester, '1 year', '3 months');
    expect(it.api.log.last, 'old files ${50 * _mb} 90 everywhere');
    await choose(tester, 'All channels', 'roadmap');
    expect(it.api.log.last, 'old files ${50 * _mb} 90 roadmap');
    await choose(tester, '50 MB', '100 MB');
    expect(find.text('Nothing this large and old'), findsOneWidget);
  });

  testDesktop('brings cleared files back', (tester) async {
    await open(tester);
    expect(
      find.text('By Mako, 30 December 2026. Gone for good on 6 January 2027'),
      findsOneWidget,
    );
    await tapOn(tester, find.text('Bring back'));
    expect(it.api.log, contains('bring back c1'));
    expect(find.text('2 files are back'), findsOneWidget);
  });

  testDesktop('whoever runs the machine sees totals, and can free space now', (
    tester,
  ) async {
    it.api.health = MachineHealth.fromJson({
      ...healthJson(),
      'at': DateTime.now().toUtc().toIso8601String(),
    });
    await it.openSettings(tester, 'Health');
    expect(find.text('Files on this machine, 74 GB'), findsOneWidget);
    expect(find.text('Friday raids'), findsOneWidget);
    await tapOn(tester, find.text('Free 1.9 GB now…'));
    expect(
      find.text(
        '37 files that people cleared on 2 servers can\'t be brought back '
        'after this.',
      ),
      findsOneWidget,
    );
    await tapOn(tester, find.text('Free it for good'));
    expect(it.api.log, contains('free c1'));
  });

  testDesktop('says when it could not count, and tries again', (tester) async {
    await it.openSettings(tester, 'Server');
    it.api.failure = ApiException.offline;
    await tapOn(tester, find.text('See what takes up space'));
    expect(find.textContaining('could not be counted'), findsOneWidget);
    it.api.failure = null;
    await tapOn(tester, find.text('Try again'));
    expect(find.text('raid.mp4'), findsOneWidget);
  });

  testDesktop('a moderator who may not change the server finds it too', (
    tester,
  ) async {
    it.api.serverList = [
      serverWith(
        ownerId: 'mako',
        held: const {'view_channel', 'manage_messages'},
        hasClearing: true,
      ),
    ];
    await it.openSettings(tester, 'What takes up space');
    expect(find.byType(SpacePage), findsOneWidget);
  });

  group('is not there', () {
    Future<void> expectNone(WidgetTester tester) async {
      await it.openSettings(tester, 'Server');
      expect(find.text('See what takes up space'), findsNothing);
      expect(find.text('What takes up space'), findsNothing);
    }

    testDesktop('without the switch for later', (tester) async {
      it.settings.triesLater = false;
      await expectNone(tester);
    });

    testDesktop('on an older server', (tester) async {
      it.api.serverList = [serverWith()];
      await expectNone(tester);
    });

    testDesktop('for someone who may delete no messages', (tester) async {
      it.api.serverList = [
        serverWith(
          ownerId: 'mako',
          held: const {'view_channel', 'manage_server'},
          hasClearing: true,
        ),
      ];
      await expectNone(tester);
    });
  });

  testDesktop('takes new sums also when someone looks for other files', (
    tester,
  ) async {
    await open(tester);
    await tapOn(tester, find.text('Clear 2 files…'));
    final hold = it.api.holdSpace = Completer();
    await tapOn(tester, find.text('Clear 2 files').last);
    it.api.spaceNow = const ServerSpace(
      total: FilesTotal(4910, 40000 * _mb),
      channels: [],
      people: [],
      kinds: [],
      cleared: [],
    );
    await choose(tester, '20 MB', '50 MB');
    expect(find.text('41 GB'), findsWidgets);
    hold.complete();
    await tester.pumpAndSettle();
    expect(find.text('40 GB'), findsOneWidget);
  });

  testWidgets('fits a phone, also with large text', (tester) async {
    await open(tester, size: phone);
    expect(find.text('raid.mp4'), findsOneWidget);
    await tapOn(tester, find.text('Clear 2 files…'));
    expect(find.text('Clear 2 files, 184 MB?'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
