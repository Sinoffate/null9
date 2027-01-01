import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/forms/channel_form.dart';
import 'package:null9/interfaces/command_line_interface.dart';
import 'package:null9/screens/channel_list.dart';
import 'package:null9/screens/command_line.dart';

import '../permissions/open_app.dart';

const _writer = {'view_channel', 'send_messages', 'attach_files'};
const _moderator = {..._writer, 'manage_messages'};

final _gif = File('test/files/pictures/moving.gif').readAsBytesSync();

void main() {
  late OpenApp it;

  Future<void> open(
    WidgetTester tester, {
    int? every = 30,
    int wait = 0,
    Set<String> held = _writer,
    bool triesNext = true,
    Size size = desktop,
    String? interface,
    String? form,
  }) async {
    it = OpenApp();
    it.api.serverList = [
      serverWith(
        ownerId: 'mako',
        held: held,
        slowMode: every,
        slowWait: wait,
        maxFileBytes: 1000000,
        hasForms: form != null,
      ),
    ];
    it.settings
      ..isTestVersion = true
      ..triesNext = triesNext;
    if (form != null) {
      it.settings.triesLater = true;
      it.api.putForm(
        'netcode',
        ChannelForm(
          name: form,
          fields: const [AskedField(kind: FieldKind.line, name: 'What?')],
        ),
      );
    }
    if (interface != null) it.settings.interface = interface;
    await it.open(tester, size: size);
    if (size == phone) await tapOn(tester, find.text('netcode'));
    it.api.log.clear();
  }

  final box = find.descendant(
    of: find.widgetWithText(TextField, 'Message netcode'),
    matching: find.byType(EditableText),
  );
  String written(WidgetTester tester) =>
      tester.widget<EditableText>(box).controller.text;

  Future<void> enter(WidgetTester tester) async {
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump();
  }

  Iterable<String> sent() => it.api.log.where((l) => l.startsWith('send'));
  Iterable<String> saved() => it.api.log.where((l) => l.startsWith('save'));

  testDesktop('counts down after a message, and Enter keeps the text', (
    tester,
  ) async {
    await open(tester);
    expect(find.text('Slow mode, 30 seconds'), findsOne);
    expect(find.byTooltip('You are not slowed'), findsNothing);
    await tester.enterText(box, 'one');
    await enter(tester);
    expect(written(tester), '');
    expect(
      find.text('Slow mode. You can send the next message in 30 seconds.'),
      findsOne,
    );
    await tester.enterText(box, 'two');
    await tester.pump(const Duration(seconds: 6));
    expect(find.text('Slow mode. You can send this in 24 seconds.'), findsOne);
    expect(find.text('24'), findsOne);
    expect(find.byTooltip('Send'), findsNothing);
    await enter(tester);
    expect(sent(), ['send one']);
    expect(written(tester), 'two');

    await tester.pump(const Duration(seconds: 24));
    expect(find.textContaining('You can send this in'), findsNothing);
    expect(find.byTooltip('Send'), findsOne);
    // Nothing goes by itself.
    expect(sent(), ['send one']);
    await enter(tester);
    expect(sent(), ['send one', 'send two']);
    await tester.pump(const Duration(seconds: 30));
  });

  testDesktop('a GIF chosen during the wait stays beside the box', (
    tester,
  ) async {
    await open(tester, wait: 20);
    it.api.putGif('Happy dance', _gif);
    await tester.enterText(box, 'hello');
    await tapOn(tester, find.byTooltip('Add an emoji'));
    await tapOn(tester, find.text('GIFs'));
    await tapOn(tester, find.byKey(const ValueKey('g1')));
    expect(it.api.log.where((l) => l.startsWith('share gif')), isEmpty);
    expect(find.textContaining('Happy dance.gif, '), findsOne);
    expect(written(tester), 'hello');
    await tester.pump(const Duration(seconds: 20));
    await enter(tester);
    expect(it.api.log, contains('share gif g1 in netcode'));
    expect(sent(), ['send hello']);
    await tester.pump(const Duration(seconds: 30));
  });

  testDesktop('a GIF that the server refuses comes back', (tester) async {
    await open(tester);
    it.api.putGif('Happy dance', _gif);
    await tapOn(tester, find.byTooltip('Add an emoji'));
    await tapOn(tester, find.text('GIFs'));
    it.api.failure = const ApiException(
      ApiProblem.slowMode,
      'Wait.',
      waitSeconds: 9,
    );
    await tapOn(tester, find.byKey(const ValueKey('g1')));
    expect(find.textContaining('Happy dance.gif, '), findsOne);
    expect(find.text('Slow mode. You can send this in 9 seconds.'), findsOne);
    await tester.pump(const Duration(seconds: 30));
  });

  testDesktop('shares one line with the button for a form', (tester) async {
    await open(tester, wait: 20, form: 'Bug report');
    final line = find.textContaining('You can send the next message');
    final button = find.text('Fill in the form');
    expect(line, findsOne);
    expect(
      (tester.getCenter(line).dy - tester.getCenter(button).dy).abs(),
      lessThan(4),
    );
    await tester.pump(const Duration(seconds: 20));
    expect(line, findsNothing);
  });

  testWidgets('stands above the button for a form on a phone', (tester) async {
    await open(tester, wait: 20, form: 'Bug report', size: phone);
    final line = find.textContaining('You can send the next message');
    expect(
      tester.getBottomLeft(line).dy,
      lessThan(tester.getTopLeft(find.text('Fill in the form')).dy),
    );
    await tester.pump(const Duration(seconds: 20));
  });

  testDesktop('opens with the wait that the server knows, in minutes', (
    tester,
  ) async {
    await open(tester, every: 900, wait: 170);
    expect(find.text('Slow mode, 15 minutes'), findsOne);
    expect(
      find.text('Slow mode. You can send the next message in 3 minutes.'),
      findsOne,
    );
    expect(find.text('3 m'), findsOne);
  });

  testDesktop('a thread shares the wait of its channel', (tester) async {
    await open(tester, every: 30, wait: 20);
    it.session.openThread(it.api.post('netcode', 'root', by: 'tess'));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('Slow mode. You can send'), findsNWidgets(2));
  });

  testDesktop('a message from another device starts the wait', (tester) async {
    await open(tester);
    it.live.event(
      'message_created',
      101,
      message: it.api.post('netcode', 'Hi', by: 'ann'),
    );
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('in 30 seconds'), findsOne);
    await tester.pump(const Duration(seconds: 30));
  });

  testDesktop('puts the text back when the server says to wait', (
    tester,
  ) async {
    await open(tester);
    it.api.failure = const ApiException(
      ApiProblem.slowMode,
      'You can write again in 12 seconds.',
      waitSeconds: 12,
    );
    await tester.enterText(box, 'one');
    await enter(tester);
    await tester.pump();
    expect(written(tester), 'one');
    expect(find.text('Slow mode. You can send this in 12 seconds.'), findsOne);
    await tester.pump(const Duration(seconds: 12));
  });

  testDesktop('someone who is not slowed sees only the line at the top', (
    tester,
  ) async {
    await open(tester, held: _moderator);
    expect(find.byTooltip('You are not slowed'), findsOne);
    await tester.enterText(box, 'one');
    await enter(tester);
    await tester.enterText(box, 'two');
    await enter(tester);
    expect(sent(), ['send one', 'send two']);
    expect(find.textContaining('You can send'), findsNothing);
  });

  testDesktop('reads the wait once, and says when it is over', (tester) async {
    final handle = tester.ensureSemantics();
    await open(tester, wait: 20);
    final first = find.bySemanticsLabel(
      'Slow mode. You can send the next message in 20 seconds.',
    );
    expect(first, findsOne);
    expect(tester.getSemantics(first), isSemantics(isLiveRegion: true));
    await tester.pump(const Duration(seconds: 5));
    expect(first, findsOne);
    expect(find.bySemanticsLabel(RegExp('15')), findsNothing);
    await tester.pump(const Duration(seconds: 15));
    final last = find.bySemanticsLabel('You can send again');
    expect(tester.getSemantics(last), isSemantics(isLiveRegion: true));
    handle.dispose();
  });

  testDesktop('nothing shows before the next release', (tester) async {
    await open(tester, wait: 20, held: _moderator, triesNext: false);
    expect(find.textContaining('Slow mode'), findsNothing);
    expect(find.byTooltip('Channel settings'), findsNothing);
  });

  testDesktop('an older server has no slow mode', (tester) async {
    await open(tester, every: null, held: _moderator);
    expect(find.byTooltip('Channel settings'), findsNothing);
  });

  testDesktop('whoever deletes messages sets it, and sees nothing else', (
    tester,
  ) async {
    await open(tester, held: _moderator);
    await tapOn(tester, find.text('Slow mode, 30 seconds'));
    expect(find.text('Settings for netcode'), findsOne);
    expect(field('Channel name'), findsNothing);
    await tapOn(tester, find.byType(DropdownButtonFormField<int>));
    await tapOn(tester, find.text('5 minutes').last);
    await tapOn(tester, button('Save'));
    expect(saved(), ['save null netcode {"slow_mode_seconds":300}']);
  });

  testDesktop('takes any time from 5 seconds to 6 hours', (tester) async {
    await open(tester, every: 0, held: _moderator);
    expect(find.textContaining('Slow mode'), findsNothing);
    await tapOn(tester, find.byTooltip('Channel settings'));
    await tapOn(tester, find.byType(DropdownButtonFormField<int>));
    await tapOn(tester, find.text('Other…').last);
    for (final wrong in ['', '4', '21601', 'x']) {
      await tester.enterText(field('Seconds between messages'), wrong);
      await tester.pumpAndSettle();
      await tapOn(tester, button('Save'));
      expect(
        find.text('Type a number of seconds from 5 to 21600 (6 hours).'),
        findsOne,
      );
    }
    await tester.enterText(field('Seconds between messages'), '45');
    await tester.pumpAndSettle();
    await tapOn(tester, button('Save'));
    expect(jsonDecode(saved().single.split(' ').last), {
      'slow_mode_seconds': 45,
    });
  });

  testDesktop('whoever manages the channel only sees the time', (tester) async {
    await open(tester, every: 45, held: {..._writer, 'manage_channels'});
    await tapOn(tester, find.byTooltip('Channel settings'));
    expect(field('Channel name'), findsOne);
    expect(find.byType(DropdownButtonFormField<int>), findsNothing);
    expect(find.text('45 seconds'), findsOne);
    expect(find.textContaining('"Delete messages"'), findsOne);
  });

  testDesktop('is in the menu of the channel', (tester) async {
    await open(tester, held: _moderator);
    await tester.tap(
      find.descendant(
        of: find.byType(ChannelList),
        matching: find.text('netcode'),
      ),
      buttons: kSecondaryButton,
    );
    await tester.pumpAndSettle();
    await tapOn(tester, find.widgetWithText(MenuItemButton, 'Settings'));
    expect(find.byType(DropdownButtonFormField<int>), findsOne);
  });

  testDesktop('the command line waits too', (tester) async {
    await open(tester, interface: commandLineInterface.id);
    final line = find.descendant(
      of: find.byType(CommandLine),
      matching: find.byType(EditableText),
    );
    await tester.enterText(line, 'one');
    await enter(tester);
    await tester.enterText(line, 'two');
    await enter(tester);
    expect(sent(), ['send one']);
    expect(find.text('Slow mode. You can send this in 30 seconds.'), findsOne);
    expect(tester.widget<EditableText>(line).controller.text, 'two');
    await tester.pump(const Duration(seconds: 30));
  });

  testWidgets('fits on a phone, also with large text', (tester) async {
    // The usual font of tests is much wider than any real one.
    await tester.runAsync(() async {
      final bytes = File('fonts/AtkinsonHyperlegibleNext.ttf')
          .readAsBytesSync();
      final font = FontLoader('Atkinson Hyperlegible Next')
        ..addFont(Future.value(ByteData.sublistView(bytes)));
      await font.load();
    });
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await open(tester, every: 21600, wait: 21500, size: phone);
    expect(find.text('Slow mode, 6 hours'), findsOne);
    expect(find.text('359 m'), findsOne);
  });

  testWidgets('a finger can press the sign on a phone', (tester) async {
    await open(tester, held: _moderator, size: phone);
    final sign = find.ancestor(
      of: find.text('Slow mode, 30 seconds'),
      matching: find.byType(InkWell),
    );
    expect(tester.getSize(sign.first).height, greaterThanOrEqualTo(48));
  });

  testDesktop('a voice message waits too', (tester) async {
    await open(tester, wait: 20);
    await tapOn(tester, find.byTooltip('Record a voice message'));
    it.recorder.hear(const Duration(seconds: 3));
    await tester.pump();
    expect(find.text('20'), findsOne);
    expect(find.byTooltip('Send'), findsNothing);
    expect(find.text('Slow mode. You can send this in 20 seconds.'), findsOne);
    await tester.pump(const Duration(seconds: 20));
    expect(find.byTooltip('Send'), findsOne);
  });
}
