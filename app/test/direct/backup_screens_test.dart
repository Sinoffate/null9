import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/direct/direct_messages.dart';

import 'direct_app.dart';

final _december = DateTime(2026, 12, 12, 18, 53);

DirectBackup _backup(
  DirectBackupState state, {
  bool asks = false,
  bool wasOpened = false,
  double? part,
  String problem = '',
}) => DirectBackup(
  state: state,
  updatedAt: state == DirectBackupState.off ? null : _december,
  size: 48000000,
  asks: asks,
  wasOpened: wasOpened,
  part: part,
  problem: problem,
);

const _places = [
  'First',
  'Second',
  'Third',
  'Fourth',
  'Fifth',
  'Sixth',
  'Seventh',
  'Eighth',
];

/// Which group the app asks for.
int _asked() => _places.indexWhere(
  (place) => find.text('$place group').evaluate().isNotEmpty,
);

Future<void> _openSettings(WidgetTester tester) async {
  await tapOn(tester, find.byTooltip('Null9 settings'));
  await tapOn(tester, find.text('Direct messages').last);
}

void main() {
  Future<OpenApp> open(WidgetTester tester, DirectBackup backup) =>
      openDirect(tester, before: (it) => it.direct!.backup = backup);

  testDesktop('it is on only after one group of the code was typed', (
    tester,
  ) async {
    final it = await open(tester, _backup(DirectBackupState.off, asks: true));
    await tapOn(tester, find.text('Tell me more'));
    expect(find.text('Keep a locked backup?'), findsOneWidget);
    expect(find.textContaining('Nobody can replace a lost code'), findsOne);
    expect(it.direct!.shownCodes, isEmpty);
    await tapOn(tester, find.text('Show my backup code'));
    final groups = it.direct!.shownCodes.single.text.split('-');
    for (final group in groups) {
      expect(find.text(group), findsOneWidget);
    }
    expect(find.bySemanticsLabel('K 7 Q M'), findsOneWidget);
    await tapOn(tester, find.text('I have it'));
    expect(find.text(groups.first), findsNothing);

    final place = _asked();
    final wrong = groups[(place + 1) % 8];
    await tester.enterText(field('${_places[place]} group'), wrong);
    await tapOn(tester, find.text('Turn on the backup'));
    expect(find.textContaining('That is not the'), findsOneWidget);
    expect(it.direct!.log, isEmpty);
    // The same code again, and the same group.
    await tapOn(tester, find.text('Show it again'));
    expect(find.text(groups.first), findsOneWidget);
    await tapOn(tester, find.text('I have it'));
    expect(_asked(), place);

    await tester.enterText(
      field('${_places[place]} group'),
      groups[place].toLowerCase(),
    );
    await tapOn(tester, find.text('Turn on the backup'));
    expect(it.direct!.log, ['turn on backup']);
    expect(find.text('Do you have it?'), findsNothing);
    expect(it.direct!.shownCodes.single.isDisposed, isTrue);
  });

  testDesktop('closing the window throws the code away', (tester) async {
    final it = await open(tester, _backup(DirectBackupState.off, asks: true));
    await tapOn(tester, find.text('Tell me more'));
    await tapOn(tester, find.text('Show my backup code'));
    await tapOn(tester, find.text('Cancel'));
    expect(it.direct!.shownCodes.single.isDisposed, isTrue);
    expect(it.direct!.log, isEmpty);
  });

  testDesktop('the code can be copied', (tester) async {
    final copied = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') copied.add(call.arguments);
        return null;
      },
    );
    final it = await open(tester, _backup(DirectBackupState.off, asks: true));
    await tapOn(tester, find.text('Tell me more'));
    await tapOn(tester, find.text('Show my backup code'));
    await tapOn(tester, find.text('Copy'));
    expect(find.text('Copied'), findsOneWidget);
    expect(copied, [
      {'text': it.direct!.shownCodes.single.text},
    ]);
  });

  testDesktop('the app says so if the code could not be copied', (
    tester,
  ) async {
    var works = false;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => call.method == 'Clipboard.setData' && !works
          ? throw PlatformException(code: 'clipboard')
          : null,
    );
    await open(tester, _backup(DirectBackupState.off, asks: true));
    await tapOn(tester, find.text('Tell me more'));
    await tapOn(tester, find.text('Show my backup code'));
    await tapOn(tester, find.text('Copy'));
    expect(find.text('Copied'), findsNothing);
    expect(find.textContaining('could not copy'), findsOneWidget);
    works = true;
    await tapOn(tester, find.text('Copy'));
    expect(find.text('Copied'), findsOneWidget);
    expect(find.textContaining('could not copy'), findsNothing);
  });

  testDesktop('nobody is asked who said not now', (tester) async {
    final it = await open(tester, _backup(DirectBackupState.off, asks: true));
    await tapOn(tester, find.text('Not now'));
    expect(it.direct!.log, ['put off backup']);
    it.direct!.change(() => it.direct!.backup = _backup(DirectBackupState.off));
    await tester.pumpAndSettle();
    expect(find.text('Tell me more'), findsNothing);
  });

  testDesktop('the code brings messages back, and then a new one is offered', (
    tester,
  ) async {
    final it = await open(
      tester,
      _backup(DirectBackupState.locked, asks: true),
    );
    expect(find.textContaining('12 December'), findsOneWidget);
    await tapOn(tester, find.text('Enter the code'));
    expect(find.textContaining('or delete it for good'), findsOneWidget);
    const wrong = "This code doesn't open the backup.";
    it.direct!.problem = const ApiException(ApiProblem.refused, wrong);
    await tester.enterText(field('Backup code'), 'k7qm 2xpa');
    await tapOn(tester, find.text('Open it'));
    expect(find.text(wrong), findsOneWidget);
    // What was typed stays.
    expect(find.text('k7qm 2xpa'), findsOneWidget);

    it.direct!
      ..problem = null
      ..holdRestore = Completer()
      ..restored = DirectRestored(messages: 340, newest: _december);
    await tester.tap(find.text('Open it'));
    await tester.pump();
    it.direct!.change(
      () => it.direct!.backup = _backup(DirectBackupState.locked, part: 0.4),
    );
    await tester.pump();
    final bar = tester.widget<LinearProgressIndicator>(
      find.byType(LinearProgressIndicator),
    );
    expect(bar.value, 0.4);
    expect(isEnabled(tester, 'Open it'), isFalse);
    it.direct!.holdRestore!.complete();
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Your messages are back up to 12 December'),
      findsOneWidget,
    );
    it.direct!.change(
      () => it.direct!.backup = _backup(
        DirectBackupState.needsNewCode,
        wasOpened: true,
      ),
    );
    await tester.pumpAndSettle();
    await tapOn(tester, find.text('Make a new code'));
    expect(find.text('Make a new backup code?'), findsOneWidget);
    expect(it.direct!.log, [
      'restore with k7qm 2xpa',
      'restore with k7qm 2xpa',
    ]);
  });

  testDesktop('closing the window while messages come back breaks nothing', (
    tester,
  ) async {
    final it = await open(
      tester,
      _backup(DirectBackupState.locked, asks: true),
    );
    it.direct!.holdRestore = Completer();
    await tapOn(tester, find.text('Enter the code'));
    await tester.enterText(field('Backup code'), 'k7qm');
    await tester.tap(find.text('Open it'));
    await tester.pump();
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    it.direct!.holdRestore!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Bring back your messages'), findsNothing);
  });

  testDesktop('a backup that nobody can open can be deleted', (tester) async {
    final it = await open(
      tester,
      _backup(DirectBackupState.locked, asks: true),
    );
    await tapOn(tester, find.text('Enter the code'));
    await tapOn(tester, find.text('Delete the backup'));
    expect(find.textContaining('Nobody can bring it back'), findsOneWidget);
    expect(it.direct!.log, isEmpty);
    await tapOn(tester, find.text('Delete it for good'));
    expect(it.direct!.log, ['delete backup']);
  });

  testDesktop('a lost device is a reason for a new code', (tester) async {
    await open(tester, _backup(DirectBackupState.needsNewCode, asks: true));
    expect(find.text('Your backup needs a new code'), findsOneWidget);
    expect(find.textContaining('whose sign-in you ended'), findsOneWidget);
    await tapOn(tester, find.text('Make a new code'));
    expect(find.textContaining('the old one is deleted'), findsOneWidget);
  });

  group('the settings', () {
    testDesktop('turn it on', (tester) async {
      await open(tester, _backup(DirectBackupState.off));
      await _openSettings(tester);
      expect(find.text('Make a new code'), findsNothing);
      expect(find.text('Delete the backup'), findsNothing);
      await tapOn(tester, find.text('Keep a locked backup'));
      expect(find.text('Keep a locked backup?'), findsOneWidget);
    });

    testDesktop('say from when it is, and what went wrong', (tester) async {
      final it = await open(
        tester,
        _backup(DirectBackupState.on, problem: 'There is no space.'),
      );
      await _openSettings(tester);
      expect(find.textContaining('Last added 12 December'), findsOneWidget);
      expect(find.textContaining('48 MB'), findsOneWidget);
      expect(find.text('There is no space.'), findsOneWidget);
      await tapOn(tester, find.text('Bring back messages from it'));
      // This device has the key.
      expect(field('Backup code'), findsNothing);
      await tapOn(tester, find.text('Bring them back'));
      expect(it.direct!.log, ['restore with null']);
      await tapOn(tester, find.text('OK'));
      await tapOn(tester, find.text('Keep a locked backup'));
      await tapOn(tester, find.text('Delete it for good'));
      expect(it.direct!.log.last, 'delete backup');
    });
  });

  testDesktop('everything fits on a phone', (tester) async {
    final it = await openDirect(
      tester,
      size: phone,
      before: (it) =>
          it.direct!.backup = _backup(DirectBackupState.off, asks: true),
    );
    await tapOn(tester, find.text('Tell me more'));
    await tapOn(tester, find.text('Show my backup code'));
    // Two groups beside each other.
    final tops = {
      for (final group in it.direct!.shownCodes.single.text.split('-'))
        tester.getCenter(find.text(group)).dy,
    };
    expect(tops, hasLength(4));
  });

  testDesktop('signing out of the last device says what the backup has', (
    tester,
  ) async {
    await open(tester, _backup(DirectBackupState.on));
    await tapOn(tester, find.byTooltip('You'));
    await tapOn(tester, find.text('Sign out'));
    expect(find.textContaining('backup from 12 December'), findsOneWidget);
  });
}
