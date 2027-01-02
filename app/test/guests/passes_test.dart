import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/guests/models.dart';
import 'package:null9/interfaces/command_line_interface.dart';
import 'package:null9/screens/command_line.dart';
import 'package:null9/streamer_mode/streamer_mode.dart';
import 'package:null9/two_factor/qr_picture.dart';

import '../permissions/fake_permission_api.dart';
import '../permissions/open_app.dart';

const _link = 'https://voice.example.org/guest#${FakePermissionApi.guestCode}';

/// Making, showing and ending guest passes.
void main() {
  late OpenApp it;
  late List<String> copied;
  const invites = {...all, 'invite_guests'};

  setUp(() {
    it = OpenApp();
    it.settings
      ..isTestVersion = true
      ..triesLater = true;
    it.api.serverList = [serverWith(held: invites)];
    copied = [];
  });

  Future<void> open(WidgetTester tester, {Size size = desktop}) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    await it.open(tester, size: size);
    await tapOn(tester, find.text('Invite people'));
  }

  Future<void> make(WidgetTester tester) async {
    await open(tester);
    await tapOn(tester, find.text('To one call, as a guest'));
    it.api.log.clear();
    await tapOn(tester, find.text('Make the pass'));
  }

  Future<void> guests(WidgetTester tester, Map<String, String> names) async {
    it.live.push({
      'type': 'presence',
      'server_id': 's1',
      'online': ['ann'],
      'calls': {
        'room': {
          'ann': <String, Object>{},
          for (final id in names.keys) id: <String, Object>{},
        },
      },
      'guests': {
        'room': {
          for (final MapEntry(key: id, value: name) in names.entries)
            id: {'name': name, 'guest_of': 'ann', 'may_speak': true},
        },
      },
    });
    await tester.pumpAndSettle();
  }

  testDesktop('without the permission, the window is as before', (
    tester,
  ) async {
    it.api.serverList = [serverWith()];
    await open(tester);
    expect(find.text('To one call, as a guest'), findsNothing);
    expect(find.text('Make invite'), findsOne);
  });

  testDesktop('without the switch for later features too', (tester) async {
    it.settings.triesLater = false;
    await open(tester);
    expect(find.text('To one call, as a guest'), findsNothing);
  });

  testDesktop('a pass is for one person and 4 hours, and is shown once', (
    tester,
  ) async {
    await make(tester);
    expect(it.api.log, contains('make pass room, 240 minutes, 1, may speak'));
    expect(find.byType(QrPicture), findsOne);
    expect(find.text(_link), findsOne);
    expect(find.text('For one guest in Staff room'), findsOne);
    expect(find.textContaining('cannot be shown again'), findsOne);
    await tapOn(tester, find.text('Copy link'));
    expect(copied, [_link]);
  });

  testDesktop('the end, the people and speaking are up to the member', (
    tester,
  ) async {
    await open(tester);
    await tapOn(tester, find.text('To one call, as a guest'));
    await tapOn(tester, find.text('In 24 hours'));
    for (var n = 0; n < 12; n++) {
      await tester.tap(find.byTooltip('One more'));
      await tester.pumpAndSettle();
    }
    expect(find.text('10'), findsOne);
    await tapOn(tester, find.text('They may speak'));
    it.api.log.clear();
    await tapOn(tester, find.text('Make the pass'));
    expect(it.api.log, contains('make pass room, 1440 minutes, 10, listens'));
    expect(find.text('For 10 guests in Staff room'), findsOne);
  });

  testDesktop('the command line makes one too', (tester) async {
    it.settings.interface = commandLineInterface.id;
    await it.open(tester);
    await tester.enterText(
      find.descendant(
        of: find.byType(CommandLine),
        matching: find.byType(EditableText),
      ),
      '/guest',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Invite a guest'), findsOne);
    expect(find.text('Make the pass'), findsOne);
  });

  testDesktop('without the permission for invites, it is only about guests', (
    tester,
  ) async {
    it.api.serverList = [
      serverWith(
        ownerId: 'mako',
        held: {'view_channel', 'connect', 'speak', 'invite_guests'},
      ),
    ];
    await it.open(tester);
    await tapOn(tester, find.text('Invite people'));
    expect(find.text('Invite a guest'), findsOne);
    expect(find.text('To nullHybrid'), findsNothing);
    expect(find.text('Make the pass'), findsOne);
  });

  testDesktop('says who has an app from before guests', (tester) async {
    it.permissions.olderApps = ['tess'];
    await make(tester);
    expect(find.textContaining('Tess has an older Null9'), findsOne);
  });

  testDesktop('the code goes away once it was used', (tester) async {
    await make(tester);
    final pass = it.permissions.passes['room']!.single;
    it.permissions.passes['room'] = [
      GuestPass(
        id: pass.id,
        madeBy: 'ann',
        expiresAt: pass.expiresAt,
        uses: 1,
        guests: const [(id: 'gus', name: 'Lou')],
      ),
    ];
    await guests(tester, {'gus': 'Lou'});
    expect(find.byType(QrPicture), findsNothing);
    expect(find.text('Your guest is in the call'), findsOne);
    // Also once they have left.
    it.permissions.passes['room'] = [];
    await guests(tester, {});
    expect(find.text('Your guest is in the call'), findsNothing);
    expect(find.text('This pass was used'), findsOne);
    await tapOn(tester, find.text('Make another'));
    expect(find.text('Make the pass'), findsOne);
  });

  testDesktop('it goes away at its end too', (tester) async {
    await make(tester);
    await tester.pump(const Duration(hours: 4, seconds: 1));
    expect(find.byType(QrPicture), findsNothing);
    expect(find.text('This pass has ended'), findsOne);
  });

  testDesktop('it is hidden in streamer mode', (tester) async {
    StreamerMode.setUse(it.settings, StreamerModeUse.always);
    await make(tester);
    expect(find.byType(QrPicture), findsNothing);
    expect(find.textContaining('Whoever sees it first gets in'), findsOne);
  });

  for (final (problem, title) in const [
    (ApiProblem.guestsOff, 'No guests here'),
    (ApiProblem.conflict, 'No more passes for now'),
    (ApiProblem.offline, 'The pass was not made'),
  ]) {
    testDesktop('says "$title", and keeps the choices', (tester) async {
      await open(tester);
      await tapOn(tester, find.text('To one call, as a guest'));
      await tapOn(tester, find.text('In 1 hour'));
      it.permissions.refusal = ApiException(problem, 'No.');
      await tapOn(tester, find.text('Make the pass'));
      expect(find.textContaining(title), findsOne);
      it.api.log.clear();
      await tapOn(tester, find.text('Make the pass'));
      expect(it.api.log, contains('make pass room, 60 minutes, 1, may speak'));
    });
  }

  testDesktop('the menu of a voice channel leads there too', (tester) async {
    await it.open(tester);
    await tester.tap(find.text('Staff room').first, buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tapOn(tester, find.text('Invite a guest'));
    expect(find.text('Make the pass'), findsOne);
  });

  group('the page of invites', () {
    GuestPass pass({List<({String id, String name})> guests = const []}) =>
        GuestPass(
          id: 'p1',
          madeBy: 'tess',
          expiresAt: DateTime.now().add(const Duration(hours: 3)),
          maxUses: 2,
          uses: guests.length,
          guests: guests,
        );

    testDesktop('says nothing of passes on a server from before guests', (
      tester,
    ) async {
      it.permissions.knowsGuests = false;
      await it.openSettings(tester, 'Invites');
      expect(find.text('Guest passes'), findsNothing);
    });

    testDesktop('lists the open passes and ends one after a question', (
      tester,
    ) async {
      it.permissions.passes['room'] = [
        pass(
          guests: const [(id: 'kim', name: 'Kim'), (id: 'gus', name: 'Lou')],
        ),
      ];
      await it.openSettings(tester, 'Invites');
      expect(find.text('Staff room, for 2 people'), findsOne);
      expect(find.textContaining('Made by Tess'), findsOne);
      await tapOn(tester, find.text('End'));
      expect(
        find.text(
          'Kim and Lou came with it. Both are taken out of Staff room.',
        ),
        findsOne,
      );
      await tapOn(tester, find.text('End it'));
      expect(it.api.log, contains('end pass room p1'));
      expect(find.text('Staff room, for 2 people'), findsNothing);
    });

    testDesktop('is there for someone who may only invite guests', (
      tester,
    ) async {
      it.api.serverList = [
        serverWith(
          ownerId: 'mako',
          held: {'view_channel', 'connect', 'invite_guests'},
        ),
      ];
      await it.openSettings(tester, 'Invites');
      expect(find.text('Make invite'), findsNothing);
      expect(find.text('Guest passes'), findsOne);
      expect(it.api.log, isNot(contains(startsWith('invites'))));
    });
  });
}
