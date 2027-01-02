import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/interfaces/command_line_interface.dart';
import 'package:null9/permissions/models.dart';
import 'package:null9/permissions/moderation_part.dart';

import 'open_app.dart';

const _member = {'view_channel', 'connect', 'speak'};
const _writer = {..._member, 'send_messages', 'create_invites'};
const _guard = {..._writer, 'lock_down', 'manage_messages', 'kick_members'};

Lockdown _on({bool isReadOnly = true, String? by, Duration? left}) => Lockdown(
  until: DateTime.now().add(left ?? const Duration(hours: 1)),
  isReadOnly: isReadOnly,
  startedBy: by,
);

void main() {
  late OpenApp it;

  void serve(Set<String> held, {Lockdown? lockdown, int seq = 100}) =>
      it.api.serverList = [
        serverWith(
          ownerId: 'mako',
          held: held,
          lockdown: lockdown,
          knowsLockdown: true,
          seq: seq,
        ),
      ];

  setUp(() {
    it = OpenApp();
    it.settings
      ..isTestVersion = true
      ..triesNext = true;
  });

  Iterable<String> saved() =>
      it.api.log.where((line) => line.contains('lockdown'));

  Future<void> change(WidgetTester tester) async {
    it.live.event('access_changed', it.api.seq += 100);
    await tester.pumpAndSettle();
  }

  final line = find.textContaining('Lockdown until ');
  final note = find.textContaining(
    'Only moderators can write during the lockdown. It lasts until ',
  );
  final box = find.widgetWithText(TextField, 'Message netcode');

  group('while it is on', () {
    testDesktop('everyone sees until when, and only moderators write', (
      tester,
    ) async {
      serve(_writer);
      await it.open(tester);
      expect(line, findsNothing);
      await tester.enterText(box, 'half a thought');
      serve(_member, lockdown: _on());
      await change(tester);
      expect(line, findsOne);
      expect(
        find.textContaining('Nobody new can join. Only moderators can write.'),
        findsOne,
      );
      expect(box, findsNothing);
      expect(note, findsOne);
      expect(find.text('End lockdown'), findsNothing);
      expect(find.text('Who joined lately'), findsNothing);

      serve(_writer);
      await change(tester);
      expect(line, findsNothing);
      expect(find.text('half a thought'), findsOne);
    });

    testDesktop('people can go on writing if only joining is paused', (
      tester,
    ) async {
      serve(_writer, lockdown: _on(isReadOnly: false));
      await it.open(tester);
      expect(line, findsOne);
      expect(find.textContaining('Only moderators'), findsNothing);
      expect(box, findsOne);
    });

    testDesktop('whoever may end it does so with one press', (tester) async {
      serve(_guard, lockdown: _on());
      await it.open(tester);
      expect(box, findsOne);
      await tapOn(tester, button('End lockdown'));
      expect(saved(), ['end lockdown']);
      expect(find.byType(AlertDialog), findsNothing);
    });

    testDesktop('asks the server again when the time is up', (tester) async {
      serve(_member, lockdown: _on(left: const Duration(minutes: 1)));
      await it.open(tester);
      serve(_writer);
      await tester.pump(const Duration(seconds: 62));
      await tester.pumpAndSettle();
      expect(line, findsNothing);
      expect(box, findsOne);
    });

    testDesktop('a screen reader hears when it is over', (tester) async {
      final handle = tester.ensureSemantics();
      final over = find.bySemanticsLabel('The lockdown is over');
      serve(_writer, lockdown: _on());
      await it.open(tester);
      expect(over, findsNothing);
      serve(_writer);
      await change(tester);
      expect(tester.getSemantics(over), isSemantics(isLiveRegion: true));
      handle.dispose();
    });

    testDesktop('the command line says it too', (tester) async {
      it.settings.interface = commandLineInterface.id;
      serve(_member, lockdown: _on());
      await it.open(tester);
      expect(line, findsOne);
      expect(note, findsOne);
    });

    testDesktop('the note shows before the next release too', (tester) async {
      it.settings.triesNext = false;
      serve(_member, lockdown: _on());
      await it.open(tester);
      expect(line, findsNothing);
      expect(note, findsOne);
      it.settings.interface = commandLineInterface.id;
      await tester.pumpAndSettle();
      expect(note, findsOne);
    });

    testDesktop('nothing else shows before the next release', (tester) async {
      it.settings.triesNext = false;
      serve(_guard, lockdown: _on());
      await it.open(tester);
      expect(line, findsNothing);
      await tapOn(tester, find.text('Server settings'));
      expect(find.text('Lockdown'), findsNothing);
    });

    testWidgets('fits on a phone, also with large text', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      serve(_guard, lockdown: _on());
      await it.open(tester, size: phone);
      // At the top, and beside "Moderation" in the list.
      expect(line, findsNWidgets(2));
      await tapOn(tester, find.byTooltip('Manage the lockdown'));
      expect(find.text('End lockdown'), findsOne);
    });
  });

  group('the page', () {
    Future<void> open(WidgetTester tester, {Lockdown? lockdown}) async {
      serve(_guard, lockdown: lockdown);
      await it.openSettings(tester, 'Lockdown');
    }

    testDesktop('is there only with the permission', (tester) async {
      serve({..._guard}..remove('lock_down'));
      await it.open(tester);
      expect(find.text('Server settings'), findsOne);
      await tapOn(tester, find.text('Server settings'));
      expect(find.text('Lockdown'), findsNothing);
    });

    testDesktop('starts one for an hour that also stops writing', (
      tester,
    ) async {
      it.permissions.open = [
        Invite(
          id: 'i',
          code: 'c',
          maxUses: 5,
          expiresAt: DateTime.now().add(const Duration(days: 1)),
        ),
      ];
      await open(tester);
      await tapOn(tester, button('Start a lockdown…'));
      expect(
        find.text(
          'Nobody new can join nullHybrid until it ends. Invites stay, and '
          'work again afterwards.',
        ),
        findsOne,
      );
      expect(find.textContaining('1 hour, until '), findsOne);
      await tapOn(tester, button('Start lockdown'));
      expect(saved(), ['start lockdown 60 true']);
    });

    testDesktop('says how many invites wait to whoever sees them all', (
      tester,
    ) async {
      it.permissions.open = [
        for (final uses in [0, 5])
          Invite(
            id: '$uses',
            code: 'c',
            maxUses: 5,
            uses: uses,
            expiresAt: DateTime.now().add(const Duration(days: 1)),
          ),
      ];
      serve({..._guard, 'manage_invites'});
      await it.openSettings(tester, 'Lockdown');
      await tapOn(tester, button('Start a lockdown…'));
      expect(find.textContaining('Its 1 invite stays, and works'), findsOne);
    });

    testDesktop('lets people go on writing, for another time', (tester) async {
      await open(tester);
      await tapOn(tester, button('Start a lockdown…'));
      await tapOn(tester, find.byType(CheckboxListTile));
      // The page behind the window has one too.
      await tapOn(tester, find.byType(DropdownButtonFormField<int>).last);
      await tapOn(tester, find.textContaining('6 hours').last);
      await tapOn(tester, button('Start lockdown'));
      expect(saved(), ['start lockdown 360 false']);
    });

    testDesktop('shows the one that someone else started first', (
      tester,
    ) async {
      await open(tester);
      await tapOn(tester, button('Start a lockdown…'));
      it.permissions.lockdownFailure = const ApiException(
        ApiProblem.conflict,
        'A lockdown is on already.',
      );
      serve(_guard, lockdown: _on(by: 'tess'));
      await tapOn(tester, button('Start lockdown'));
      expect(find.text('A lockdown is on already.'), findsOne);
      await tapOn(tester, button('Cancel'));
      expect(find.textContaining('Started by Tess'), findsOne);
    });

    testDesktop('changes only what was changed', (tester) async {
      await open(tester, lockdown: _on(by: 'ann'));
      expect(find.textContaining('On until '), findsOne);
      expect(find.textContaining('Started by you'), findsOne);
      // The page says it already.
      expect(line, findsNothing);
      await tapOn(tester, button('Change…'));
      expect(isEnabled(tester, 'Save'), isFalse);
      await tapOn(tester, find.byType(CheckboxListTile));
      await tapOn(tester, button('Save'));
      expect(saved(), ['change lockdown null false']);
      await tapOn(tester, button('End lockdown'));
      expect(saved().last, 'end lockdown');
    });

    testDesktop('lists who joined lately, with what can be done', (
      tester,
    ) async {
      Joined joined(String id, String name, int seq, {String? by}) => Joined(
        userId: id,
        username: id,
        displayName: name,
        joinedAt: DateTime.now(),
        seq: seq,
        invitedBy: by,
      );
      it.api.memberList = [
        for (final member in people)
          if (member.id != 'ann') member,
        const Member(
          id: 'ann',
          username: 'ann',
          displayName: 'Ann',
          roleIds: {'mod'},
        ),
      ];
      it.permissions.joined = [
        joined('tess', 'Tess', 9, by: 'ann'),
        joined('vee', 'Vee', 8, by: 'mako'),
        joined('mako', 'Mako', 7),
      ];
      await open(tester);
      expect(find.textContaining('Your invite'), findsOne);
      expect(find.textContaining("Mako's invite"), findsOne);
      expect(find.byTooltip('Options for Tess'), findsOne);
      expect(find.byTooltip('Options for Mako'), findsNothing);
      await tapOn(tester, button('Show more'));
      expect(it.api.log, contains('joined 24 8'));
      expect(find.textContaining('Not known who invited them'), findsOne);
      await tapOn(tester, find.byType(DropdownButtonFormField<int>));
      await tapOn(tester, find.text('Last week').last);
      expect(it.api.log, contains('joined 168 null'));
      it.permissions.joined = [];
      serve(_guard, seq: 200);
      await change(tester);
      expect(find.text('Nobody joined in this time.'), findsOne);
    });
  });

  group('in the list of channels', () {
    final part = find.byType(ModerationPart);
    Finder inPart(Finder what) => find.descendant(of: part, matching: what);

    testDesktop('"Moderation" leads to it, and says until when', (
      tester,
    ) async {
      serve({'view_channel', 'lock_down'});
      await it.open(tester);
      await tapOn(tester, find.text('Moderation'));
      expect(inPart(line), findsNothing);
      await tapOn(tester, inPart(find.text('Lockdown')));
      expect(
        find.text('Stops new people, and writing, for a while.'),
        findsOne,
      );

      serve({'view_channel', 'lock_down'}, lockdown: _on());
      await change(tester);
      expect(inPart(find.textContaining('Until ')), findsOne);
      // Closed, the heading says it.
      await tapOn(tester, find.text('Moderation'));
      expect(inPart(find.text('Lockdown')), findsNothing);
      expect(inPart(line), findsOne);
    });

    testDesktop('not without the permission', (tester) async {
      serve({'view_channel', 'kick_members'}, lockdown: _on());
      await it.open(tester);
      await tapOn(tester, find.text('Moderation'));
      expect(inPart(find.textContaining('Lockdown')), findsNothing);
    });
  });

  for (final later in [false, true]) {
    testDesktop('starts from the menu of the server at the top, '
        '${later ? 'with' : 'without'} the rest of that menu', (tester) async {
      it.settings.triesLater = later;
      serve(_guard);
      await it.open(tester);
      await tester.tap(
        find.bySemanticsLabel(RegExp('nullHybrid, server')),
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
      // The sidebar has one too.
      expect(find.text('Server settings'), findsNWidgets(later ? 2 : 1));
      await tapOn(tester, find.text('Start a lockdown…'));
      expect(button('Start lockdown'), findsOne);
    });
  }
}
