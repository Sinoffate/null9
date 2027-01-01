import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/files/file_picker.dart';
import 'package:null9/files/outgoing_file.dart';
import 'package:null9/forms/channel_form.dart';
import 'package:null9/forms/form_draft.dart';
import 'package:null9/forms/form_view.dart';
import 'package:null9/forms/form_window.dart';
import 'package:null9/interfaces/command_line_interface.dart';
import 'package:null9/screens/call_places.dart';
import 'package:null9/screens/timeline_view.dart';

import '../fake_null9_api.dart';
import '../permissions/open_app.dart';

const _bug = ChannelForm(
  name: 'Bug report',
  fields: [
    AskedField(
      kind: FieldKind.line,
      name: 'What is wrong?',
      hint: 'In a few words',
      isRequired: true,
    ),
    AskedField(
      kind: FieldKind.choice,
      name: 'System',
      choices: ['Windows', 'Linux'],
    ),
    AskedField(kind: FieldKind.lines, name: 'Steps'),
    AskedField(kind: FieldKind.yesNo, name: 'Every time?'),
    AskedField(kind: FieldKind.file, name: 'A log'),
  ],
);

class _Picker implements FilePicker {
  _Picker(this.files);

  final List<PickedFile> files;

  @override
  Future<List<PickedFile>> pick() async => files;
}

PickedFile _file(String name, int size) => (
  name: name,
  size: size,
  read: (end) => Stream.value(List.filled(end ?? size, 65)),
);

ServerDetails _server({Set<String> held = all, bool hasForms = true}) {
  final server = serverWith(held: held);
  return ServerDetails(
    id: server.id,
    name: server.name,
    seq: server.seq,
    ownerId: 'mako',
    maxFileBytes: 1000,
    permissions: server.permissions,
    roles: server.roles,
    groups: server.groups,
    channels: server.channels,
    hasForms: hasForms,
  );
}

void main() {
  late OpenApp opened;

  Finder input(String label) => find.descendant(
    // The hint is read after the name.
    of: find.bySemanticsLabel(RegExp('^${RegExp.escape(label)}(\n|\$)')),
    matching: find.byType(EditableText),
  );

  Finder what() => input('What is wrong?, has to be filled in');

  setUp(() {
    opened = OpenApp();
    opened.api.serverList = [_server()];
    opened.settings
      ..isTestVersion = true
      ..triesLater = true;
  });

  Future<void> openForm(WidgetTester tester) =>
      tapOn(tester, find.text('Fill in the form'));
  Future<void> write(WidgetTester tester, Finder where, String text) async {
    await tester.enterText(where, text);
    await tester.pumpAndSettle();
  }

  Future<void> send(WidgetTester tester) =>
      tapOn(tester, find.widgetWithText(FilledButton, 'Send'));

  /// Another person changed something, and the app has heard of it.
  Future<void> hear(WidgetTester tester) async {
    await opened.session.reload();
    await tester.pumpAndSettle();
  }

  group('filling one in', () {
    testDesktop('sends the answers, and shows them as a list', (tester) async {
      opened.api.memberList = const [
        ...people,
        Member(id: benId, username: 'ben', displayName: 'Ben'),
      ];
      final form = opened.api.putForm('netcode', _bug);
      await opened.open(tester);
      await openForm(tester);
      expect(
        find.textContaining('Everyone who can see netcode reads this. Put no'),
        findsOneWidget,
      );
      expect(find.text('In a few words'), findsOneWidget);
      await write(tester, what(), 'No sound, @ben');
      await tapOn(tester, find.byType(DropdownButtonFormField<String?>));
      await tapOn(tester, find.text('Linux').last);
      await write(tester, input('Steps'), 'Join\nListen');
      await tapOn(tester, find.widgetWithText(ChoiceChip, 'No'));
      await send(tester);

      expect(find.byType(FormWindow), findsNothing);
      final sent = opened.api.posted.single.form!;
      expect(
        [for (final one in sent.answers) (one.name, one.value)],
        [
          ('What is wrong?', 'No sound, <@$benId>'),
          ('System', 'Linux'),
          ('Steps', 'Join\nListen'),
          ('Every time?', false),
        ],
      );
      Finder inView(String text) => find.descendant(
        of: find.byType(FormView),
        matching: find.text(text, findRichText: true),
      );
      expect(inView('Bug report'), findsOneWidget);
      expect(inView('No sound, @Ben'), findsOneWidget);
      // It is the heading, and only a screen reader needs to know of what.
      expect(inView('What is wrong?'), findsNothing);
      expect(
        find.bySemanticsLabel(RegExp('^What is wrong\\?')),
        findsOneWidget,
      );
      expect(inView('System'), findsOneWidget);
      expect(inView('No'), findsOneWidget);
      expect(find.text('Fill in the form'), findsOneWidget);
      expect(opened.settings.formDraft('ann', form.id), isNull);
    });

    testDesktop('goes to the first field that is missing', (tester) async {
      opened.api.putForm('netcode', _bug);
      await opened.open(tester);
      await openForm(tester);
      await send(tester);
      expect(find.text('Fill this in, then you can send it.'), findsOneWidget);
      expect(tester.widget<EditableText>(what()).focusNode.hasFocus, isTrue);
      expect(opened.api.posted, isEmpty);
      await write(tester, what(), 'x' * 301);
      await send(tester);
      expect(find.text('1 characters too long to send.'), findsOneWidget);
      await write(tester, what(), 'No sound');
      expect(find.textContaining('too long to send'), findsNothing);
    });

    testDesktop('says what the server found wrong, at the field', (
      tester,
    ) async {
      final form = opened.api.putForm('netcode', _bug);
      opened.api.wrongFields = {form.fields[2].id: 'too_long'};
      await opened.open(tester);
      await openForm(tester);
      await write(tester, what(), 'No sound');
      await write(tester, input('Steps'), 'Join');
      await send(tester);
      expect(find.text('This is too long to send.'), findsOneWidget);
      expect(
        tester.widget<EditableText>(input('Steps')).focusNode.hasFocus,
        isTrue,
      );
      await send(tester);
      expect(opened.api.posted, hasLength(1));
    });

    testDesktop('keeps what was typed when the window closes', (tester) async {
      final form = opened.api.putForm('netcode', _bug);
      await opened.open(tester);
      await openForm(tester);
      await write(tester, what(), 'No sound');
      await tapOn(tester, find.byTooltip('Close'));
      expect(find.textContaining('You began it at'), findsOneWidget);
      expect(opened.settings.formDraft('ann', form.id), isNotNull);
      await tapOn(tester, find.text('Go on with the form'));
      expect(tester.widget<EditableText>(what()).controller.text, 'No sound');
      // An app that is killed runs nothing more.
      await write(tester, what(), 'No sound at all');
      await tester.pump(const Duration(seconds: 2));
      expect(
        opened.settings.formDraft('ann', form.id)!.values.values,
        contains('No sound at all'),
      );
    });

    testDesktop('is not sent twice when the answer got lost', (tester) async {
      opened.api.putForm('netcode', _bug);
      await opened.open(tester);
      await openForm(tester);
      await write(tester, what(), 'No sound');
      opened.api.losesNextAnswer = true;
      await send(tester);
      expect(
        find.textContaining(
          'Everything you typed is kept.',
          findRichText: true,
        ),
        findsOneWidget,
      );
      await tapOn(tester, find.text('Try again'));
      expect(find.byType(FormWindow), findsNothing);
      expect(opened.api.posted, hasLength(1));
    });

    testDesktop('goes on in a form that changed meanwhile', (tester) async {
      final form = opened.api.putForm('netcode', _bug);
      await opened.open(tester);
      await openForm(tester);
      await write(tester, what(), 'No sound');
      await write(tester, input('Steps'), 'Join');
      opened.api.putForm(
        'netcode',
        ChannelForm(
          id: form.id,
          version: form.version,
          name: form.name,
          fields: [
            form.fields.first,
            const AskedField(kind: FieldKind.line, name: 'Version'),
          ],
        ),
      );
      await send(tester);
      expect(opened.api.posted, isEmpty);
      expect(
        find.textContaining('"Version" is new.', findRichText: true),
        findsOneWidget,
      );
      expect(tester.widget<EditableText>(what()).controller.text, 'No sound');
      expect(input('Steps'), findsNothing);
      expect(find.text('Join'), findsOneWidget);
      expect(find.byTooltip('Copy what you wrote for Steps'), findsOneWidget);
      await send(tester);
      expect(opened.api.posted, hasLength(1));
    });

    testDesktop('leaves the words of a form that was removed', (tester) async {
      final form = opened.api.putForm('netcode', _bug);
      await opened.open(tester);
      await openForm(tester);
      await write(tester, what(), 'No sound');
      await opened.api.deleteForm(form.id);
      await send(tester);
      expect(
        find.textContaining('This form was removed.', findRichText: true),
        findsOneWidget,
      );
      expect(find.text('No sound'), findsOneWidget);
      await tapOn(tester, find.text('Throw it away'));
      expect(opened.settings.formDraft('ann', form.id), isNull);
    });

    testDesktop('says when the form could not be loaded', (tester) async {
      opened.api.putForm('netcode', _bug);
      await opened.open(tester);
      opened.api.failure = ApiException.offline;
      await openForm(tester);
      expect(
        find.textContaining(
          'The form could not be loaded.',
          findRichText: true,
        ),
        findsOneWidget,
      );
      opened.api.failure = null;
      await tapOn(tester, find.text('Try again'));
      expect(what(), findsOneWidget);
    });

    testDesktop('sends a file with it', (tester) async {
      final form = opened.api.putForm('netcode', _bug);
      await opened.open(tester);
      unawaited(
        showCallWindow<bool>(
          tester.element(find.byType(TimelineView)),
          FormWindow(
            session: opened.session,
            channel: opened.session.channelHere('netcode')!,
            name: form.name,
            settings: opened.settings,
            formId: form.id,
            picker: _Picker([_file('null9.log', 20), _file('b.log', 20)]),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await write(tester, what(), 'No sound');
      await tapOn(tester, find.text('Choose a file'));
      expect(find.text('null9.log, 20 bytes'), findsOneWidget);
      expect(find.text('Only one file fits here.'), findsOneWidget);
      await send(tester);
      final sent = opened.api.posted.single;
      expect(sent.files.single.name, 'null9.log');
      expect(sent.form!.answers.last.value, sent.files.single.id);
      // Among the answers, and not once more below them.
      expect(find.textContaining('null9.log'), findsOneWidget);
    });

    testDesktop('someone who may not attach files can leave one out', (
      tester,
    ) async {
      opened.api.serverList = [
        _server(held: const {'view_channel', 'send_messages'}),
      ];
      opened.api.putForm(
        'netcode',
        const ChannelForm(
          name: 'Log',
          fields: [
            AskedField(kind: FieldKind.line, name: 'About'),
            AskedField(kind: FieldKind.file, name: 'A log', isRequired: true),
          ],
        ),
      );
      await opened.open(tester);
      await openForm(tester);
      expect(find.text("You can't attach files here"), findsOneWidget);
      await write(tester, input('About'), 'Sound');
      await send(tester);
      expect(opened.api.posted, hasLength(1));
    });

    testDesktop('several forms are in a menu', (tester) async {
      opened.api.putForm('netcode', _bug);
      opened.api.putForm('netcode', readyForms.last.form);
      await opened.open(tester);
      await tapOn(tester, find.text('Fill in a form'));
      await tapOn(tester, find.text('Request'));
      expect(
        input('What would you like?, has to be filled in'),
        findsOneWidget,
      );
    });

    testWidgets('fills a phone, with the buttons of a call in reach', (
      tester,
    ) async {
      opened.api.putForm('netcode', _bug);
      await opened.open(tester, size: phone);
      await opened.session.joinCall(opened.session.channelHere('room')!);
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('netcode'));
      await openForm(tester);
      expect(find.bySemanticsLabel('Mute').hitTestable(), findsOneWidget);
      expect(tester.getSize(find.byType(Dialog)).width, phone.width);
      await write(tester, what(), 'No sound');
      await tapOn(tester, find.byTooltip('Back').hitTestable());
      expect(find.text('Go on with the form'), findsOneWidget);
    });
  });

  group('where it shows', () {
    testDesktop('"Only with the form" takes the message box away', (
      tester,
    ) async {
      final root = opened.api.post('netcode', 'Plans', by: 'tess');
      opened.api.putForm('netcode', _bug);
      opened.api.listForms('netcode', isFormOnly: true);
      await opened.open(tester);
      expect(find.byType(Composer), findsNothing);
      expect(find.text('New messages here need the form'), findsOneWidget);
      await openForm(tester);
      await write(tester, what(), 'No sound');
      await send(tester);
      expect(opened.api.posted, hasLength(2));
      // Threads stay free.
      opened.session.openThread(root);
      await tester.pumpAndSettle();
      expect(find.byType(Composer), findsOneWidget);
    });

    testDesktop('not in a channel where the person may not write', (
      tester,
    ) async {
      opened.api.serverList = [
        _server(held: const {'view_channel'}),
      ];
      opened.api.putForm('netcode', _bug);
      await opened.open(tester);
      expect(find.text('Fill in the form'), findsNothing);
    });

    testDesktop('nothing while the switch is off, or on an old server', (
      tester,
    ) async {
      opened.api.putForm('netcode', _bug);
      opened.api.post(
        'netcode',
        'Bug report\n\nWhat is wrong?: No sound',
        by: 'ann',
        form: const FilledForm('Bug report', [
          FormAnswer('What is wrong?', FieldKind.line, 'No sound'),
        ]),
      );
      opened.settings.triesLater = false;
      await opened.open(tester);
      expect(find.byType(FormView), findsNothing);
      expect(find.text('Fill in the form'), findsNothing);
      await tapOn(tester, find.byTooltip('Message options'));
      // The server would refuse it.
      expect(find.text('Edit'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      opened.settings.triesLater = true;
      await tester.pumpAndSettle();
      expect(find.byType(FormView), findsOneWidget);
      expect(find.text('Fill in the form'), findsOneWidget);

      opened.api.serverList = [_server(hasForms: false)];
      opened.api.listForms('netcode');
      await hear(tester);
      expect(find.byType(FormView), findsOneWidget);
      expect(find.text('Fill in the form'), findsNothing);
    });

    testDesktop('the command line has /form', (tester) async {
      opened.api.putForm('netcode', _bug);
      opened.api.listForms('netcode', isFormOnly: true);
      opened.settings.interface = commandLineInterface.id;
      await opened.open(tester);
      expect(find.textContaining('Type /form to fill it in'), findsOneWidget);
      await tester.enterText(find.byType(EditableText).last, '/form');
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(what(), findsOneWidget);
    });

    testDesktop('signing out forgets what was typed', (tester) async {
      final form = opened.api.putForm('netcode', _bug);
      await opened.open(tester);
      await openForm(tester);
      await write(tester, what(), 'No sound');
      await tapOn(tester, find.byTooltip('Close'));
      expect(opened.settings.formDraft('ann', form.id), isNotNull);
      await opened.app.signOut();
      await tester.pumpAndSettle();
      expect(opened.settings.formDraft('ann', form.id), isNull);
    });

    for (final isByPerson in [true, false]) {
      testDesktop('with the form open, signing out '
          '${isByPerson ? 'here forgets' : 'elsewhere keeps'} the last words', (
        tester,
      ) async {
        final form = opened.api.putForm('netcode', _bug);
        await opened.open(tester);
        await openForm(tester);
        // No time passes, so that it is not saved yet.
        await tester.enterText(what(), 'No sound');
        if (isByPerson) {
          await opened.app.signOut();
        } else {
          opened.api.onSignedOut!(ApiProblem.signedOut);
        }
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 2));
        expect(
          opened.settings.formDraft('ann', form.id),
          isByPerson ? isNull : isNotNull,
        );
      });
    }
  });

  group('making one', () {
    Future<void> openSettings(WidgetTester tester) =>
        tapOn(tester, find.byTooltip('Channel settings'));

    testDesktop('starts from a ready one', (tester) async {
      await opened.open(tester);
      await openSettings(tester);
      expect(find.text('Add a form first.'), findsOneWidget);
      await tapOn(tester, find.text('Add a form'));
      await tapOn(tester, find.text('Bug report'));
      expect(find.text('A form for netcode'), findsOneWidget);
      expect(find.text('6 of 10'), findsOneWidget);
      await tapOn(tester, find.text('Save the form'));
      expect(find.text('A form for netcode'), findsNothing);
      expect(find.text('6 fields'), findsOneWidget);
      expect(find.text('1 of 3'), findsOneWidget);
      final made = opened.api.formsIn['netcode']!.single;
      expect(made.name, 'Bug report');
      expect(made.fields.first.isRequired, isTrue);
    });

    testDesktop('from nothing, and says what is missing', (tester) async {
      await opened.open(tester);
      await openSettings(tester);
      await tapOn(tester, find.text('Add a form'));
      await tapOn(tester, find.text('Start from nothing'));
      await tapOn(tester, find.text('Save the form'));
      expect(find.text('Give the form a name.'), findsOneWidget);
      await write(tester, field('Name of the form'), 'Loot');
      await tapOn(tester, find.text('Save the form'));
      expect(find.text('Give this field a name.'), findsOneWidget);
      await write(tester, field('Name'), 'Item');
      await tapOn(tester, find.byType(DropdownButtonFormField<FieldKind>));
      await tapOn(tester, find.text('A choice').last);
      await write(tester, field('Choices, one on each line'), 'Sword\n');
      await tapOn(tester, find.text('Save the form'));
      expect(
        find.text('Write 2 to 20 choices, one on each line.'),
        findsOneWidget,
      );
      await write(
        tester,
        field('Choices, one on each line'),
        'Sword\n\n Shield ',
      );
      await tapOn(tester, find.text('Has to be filled in'));
      await tapOn(tester, find.text('Save the form'));
      final made = opened.api.formsIn['netcode']!.single.fields.single;
      expect(made.choices, ['Sword', 'Shield']);
      expect(made.isRequired, isTrue);
    });

    testDesktop('changes one, moves its fields and shows how it looks', (
      tester,
    ) async {
      final form = opened.api.putForm('netcode', _bug);
      await opened.open(tester);
      await openSettings(tester);
      await tapOn(tester, find.byTooltip('Options for Bug report'));
      await tapOn(tester, find.text('Change'));
      await tapOn(tester, find.text('System'));
      Focus.of(tester.element(find.text('System').first)).requestFocus();
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.pumpAndSettle();
      await write(tester, field('Name'), 'Computer');

      await tapOn(tester, find.text('Show how it looks'));
      expect(
        find.text('This is how others see it. Nothing here is sent.'),
        findsOneWidget,
      );
      expect(find.widgetWithText(FilledButton, 'Send'), findsNothing);
      await tapOn(tester, find.widgetWithText(OutlinedButton, 'Close').last);

      await tapOn(tester, find.text('Save the form'));
      final changed = opened.api.formsIn['netcode']!.single;
      expect(
        [for (final one in changed.fields.take(2)) one.name],
        ['Computer', 'What is wrong?'],
      );
      // So that the app can keep what someone typed there.
      expect(changed.fields.first.id, form.fields[1].id);
    });

    testDesktop('does not undo what someone else changed', (tester) async {
      final form = opened.api.putForm('netcode', _bug);
      await opened.open(tester);
      await openSettings(tester);
      await tapOn(tester, find.byTooltip('Options for Bug report'));
      await tapOn(tester, find.text('Change'));
      opened.api.putForm('netcode', form);
      await tapOn(tester, find.text('Save the form'));
      expect(
        find.textContaining('Someone else just changed or removed this form'),
        findsOneWidget,
      );
      expect(opened.api.formsIn['netcode']!.single.version, 2);
    });

    testDesktop('"Only with the form" is saved with the channel', (
      tester,
    ) async {
      opened.api.putForm('netcode', _bug);
      await opened.open(tester);
      await openSettings(tester);
      expect(isEnabled(tester, 'Save'), isFalse);
      await tapOn(tester, find.text('Only with the form'));
      await tapOn(tester, find.widgetWithText(FilledButton, 'Save'));
      expect(opened.api.log, contains('save null netcode {"form_only":true}'));
    });

    testDesktop('deleting the last one lets everyone write again', (
      tester,
    ) async {
      final form = opened.api.putForm('netcode', _bug);
      opened.api.listForms('netcode', isFormOnly: true);
      await opened.open(tester);
      await openSettings(tester);
      await tapOn(tester, find.byTooltip('Options for Bug report'));
      await tapOn(tester, find.text('Delete'));
      expect(
        find.textContaining('everyone can write here again'),
        findsOneWidget,
      );
      await tapOn(tester, find.text('Delete it'));
      final open = opened.api.log.indexOf(
        'save null netcode {"form_only":false}',
      );
      expect(open, greaterThanOrEqualTo(0));
      expect(
        opened.api.log.indexOf('delete form ${form.id}'),
        greaterThan(open),
      );
      expect(find.text('Add a form first.'), findsOneWidget);
    });

    testWidgets('fits a phone', (tester) async {
      opened.api.putForm('netcode', _bug);
      await opened.open(tester, size: phone);
      await tapOn(tester, find.text('netcode'));
      await openSettings(tester);
      await tapOn(tester, find.byTooltip('Options for Bug report'));
      await tapOn(tester, find.text('Change'));
      await tapOn(tester, find.text('System'));
      expect(field('Choices, one on each line'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
