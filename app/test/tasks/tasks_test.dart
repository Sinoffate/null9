import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/game_news/game_news.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/screens/message_tile.dart';
import 'package:null9/tasks/task.dart';
import 'package:null9/tasks/task_words.dart';
import 'package:null9/tasks/tasks_view.dart';

import '../permissions/open_app.dart';

ServerDetails _server({
  Set<String> held = all,
  bool hasTasks = true,
  bool hasDecisions = false,
}) {
  final server = serverWith(held: held);
  return ServerDetails(
    id: server.id,
    name: server.name,
    seq: server.seq,
    ownerId: 'mako',
    permissions: server.permissions,
    roles: server.roles,
    groups: server.groups,
    channels: server.channels,
    hasPins: true,
    hasTasks: hasTasks,
    hasDecisions: hasDecisions,
  );
}

void main() {
  late OpenApp opened;
  var seq = 1000;

  setUp(() {
    opened = OpenApp();
    opened.api
      ..serverList = [_server()]
      ..viewerIds['netcode'] = {'ann', 'tess', 'mako'};
    opened.settings
      ..isTestVersion = true
      ..triesNext = true
      ..triesLater = true;
  });

  /// The server says that a task changed.
  Future<void> hear(WidgetTester tester, Task task) {
    opened.live.event(
      'task_changed',
      ++seq,
      task: (channel: task.channelId, task: task.id),
    );
    return tester.pumpAndSettle();
  }

  Future<void> openList(WidgetTester tester, {Size size = desktop}) async {
    await opened.open(tester, size: size);
    if (size == phone) await tapOn(tester, find.text('netcode').first);
    await tapOn(tester, find.byTooltip('Kept here'));
    await tapOn(tester, find.text('Tasks'));
  }

  Future<void> openMenu(WidgetTester tester, String title) => tapOn(
    tester,
    find.descendant(
      of: find.ancestor(of: find.text(title), matching: find.byType(TaskRow)),
      matching: find.byTooltip('Options of this task'),
    ),
  );

  Finder tickOf(String title) => find.descendant(
    of: find.ancestor(of: find.text(title), matching: find.byType(TaskRow)),
    matching: find.byType(Checkbox),
  );

  group('words', () {
    final now = DateTime(2026, 12, 30, 15); // A Wednesday.

    test('a day is named by how close it is', () {
      expect(dueText(DateTime(2026, 12, 30), now), 'By today');
      expect(dueText(DateTime(2026, 12, 31), now), 'By tomorrow');
      expect(dueText(DateTime(2027, 1, 1), now), 'By Friday');
      expect(dueText(DateTime(2027, 1, 6), now), 'By 6 January 2027');
      expect(dueText(DateTime(2026, 12, 28), now), 'Was for 28 December');
      expect(doneText(now, now), 'Done today');
      expect(doneText(DateTime(2026, 12, 27), now), 'Done 27 December');
    });

    test('two days are one press away, never the same one', () {
      for (var day = 1; day <= 7; day++) {
        final today = DateTime(2026, 12, day, 9);
        final [tomorrow, later] = closeDays(today);
        expect(tomorrow, DateTime(2026, 12, day + 1));
        expect(later.isAfter(tomorrow), isTrue, reason: '$today');
        expect(later.difference(today).inDays, lessThan(7));
      }
    });
  });

  testDesktop('nothing shows without the switch', (tester) async {
    opened.settings.triesLater = false;
    opened.api.tasks.add('Fix it');
    opened.api.post('netcode', 'Hello', by: 'tess');
    await opened.open(tester);
    expect(opened.api.log, isNot(contains('open tasks netcode')));
    await tapOn(tester, find.byTooltip('Message options').first);
    expect(find.text('Keep'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tapOn(tester, find.byTooltip('Kept here'));
    expect(find.text('Tasks'), findsNothing);
  });

  testDesktop('nothing shows on an older server', (tester) async {
    opened.api
      ..serverList = [_server(hasTasks: false)]
      ..post('netcode', 'Hello', by: 'tess');
    await opened.open(tester);
    expect(opened.api.log, isNot(contains('open tasks netcode')));
    await tapOn(tester, find.byTooltip('Message options').first);
    expect(find.text('Keep'), findsNothing);
  });

  testDesktop('decisions and tasks stand beside each other', (tester) async {
    opened.api.serverList = [_server(hasDecisions: true)];
    opened.api.tasks.add('Fix it');
    final message = opened.api.post('netcode', 'Port 40000 it is', by: 'tess');
    await opened.api.decide(message.id, line: 'We use port 40000');
    await openList(tester);
    expect(find.text('Fix it'), findsOneWidget);
    expect(tester.widgetList<Tab>(find.byType(Tab)).map((tab) => tab.text), [
      'Pins',
      'Decisions',
      'Tasks',
    ]);

    await tapOn(tester, find.text('Decisions'));
    expect(find.text('We use port 40000'), findsOneWidget);
    expect(find.text('Fix it'), findsNothing);

    // One menu has both.
    await tapOn(tester, find.byTooltip('Message options').first);
    await tapOn(tester, find.text('Keep'));
    expect(find.text('Show the decision'), findsOneWidget);
    expect(find.text('Make a task'), findsOneWidget);
  });

  testDesktop('news of a game can not be kept', (tester) async {
    opened.api.serverList = [_server(hasDecisions: true)];
    const news = GamePost(
      appId: 1,
      name: 'Rust',
      title: 'January update',
      link: 'https://store.steampowered.com/news/app/1',
    );
    opened.api.post('netcode', 'News about a game', by: 'tess', news: news);
    await opened.open(tester);
    await tapOn(tester, find.byTooltip('Message options').first);
    expect(find.text('Delete'), findsOneWidget);
    expect(find.text('Keep'), findsNothing);
  });

  testDesktop('the tab is there once the channel has had a task', (
    tester,
  ) async {
    await opened.open(tester);
    await tapOn(tester, find.byTooltip('Kept here'));
    expect(find.text('Tasks'), findsNothing);
    final task = opened.api.tasks.add('Fix it', by: 'mako');
    await hear(tester, task);
    expect(find.text('Tasks'), findsOneWidget);
    await hear(
      tester,
      opened.api.tasks.edit(task.id, by: 'mako', isDone: true),
    );
    await tapOn(tester, find.text('Tasks'));
    expect(find.text('Nothing to do'), findsOneWidget);
  });

  testDesktop('a task is made from a message', (tester) async {
    final message = opened.api.post(
      'netcode',
      '\nFix is up. Can someone try it?\nThanks',
      by: 'tess',
    );
    await opened.open(tester);
    await tapOn(tester, find.byTooltip('Message options').first);
    await tapOn(tester, find.text('Keep'));
    await tapOn(tester, find.text('Make a task'));
    expect(find.textContaining('From the message of Tess'), findsOneWidget);
    expect(find.textContaining('words taken from it'), findsOneWidget);
    await tapOn(tester, find.text('Nobody'));
    // Vee can't see the channel.
    expect(find.text('Vee'), findsNothing);
    await tapOn(tester, find.widgetWithText(MenuItemButton, 'Mako'));
    await tapOn(tester, find.text('Tomorrow'));
    await tapOn(tester, find.text('Make the task'));

    final made = opened.api.tasks.all.values.single;
    final now = DateTime.now();
    expect(made.title, 'Fix is up. Can someone try it?');
    expect((made.messageId, made.assignedTo), (message.id, 'mako'));
    expect(made.due, DateTime(now.year, now.month, now.day + 1));
    await tapOn(tester, find.text('Show'));
    expect(find.text('What happened'), findsOneWidget);

    // Nobody makes a second one by accident.
    await tapOn(tester, find.byTooltip('Back to the open tasks'));
    await tapOn(tester, find.byTooltip('Message options').first);
    await tapOn(tester, find.text('Keep'));
    expect(find.text('Make a task'), findsNothing);
    await tapOn(tester, find.text('Show its task'));
    expect(find.text('What happened'), findsOneWidget);
  });

  testDesktop('a task is typed, and what was typed stays when it fails', (
    tester,
  ) async {
    await opened.open(tester);
    await tapOn(tester, find.byTooltip('Add something'));
    await tapOn(tester, find.text('Add a task'));
    expect(find.textContaining('words taken from it'), findsNothing);
    expect(isEnabled(tester, 'Make the task'), isFalse);
    final title = find.descendant(
      of: find.byType(Dialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(title, 'Order a cable');
    await tester.pump();
    opened.api.tasks.failure = const ApiException(
      ApiProblem.conflict,
      'This channel has 200 open tasks.',
    );
    await tapOn(tester, find.text('Make the task'));
    expect(find.text('This channel has 200 open tasks.'), findsOneWidget);
    expect(find.text('Order a cable'), findsOneWidget);
    opened.api.tasks.failure = null;
    await tapOn(tester, find.text('Make the task'));
    expect(find.byType(Dialog), findsNothing);
    expect(opened.api.tasks.all.values.single.title, 'Order a cable');
  });

  testDesktop('a title holds as many characters as the server takes', (
    tester,
  ) async {
    opened.api.post('netcode', '👍' * 300, by: 'tess');
    await opened.open(tester);
    await tapOn(tester, find.byTooltip('Message options').first);
    await tapOn(tester, find.text('Keep'));
    await tapOn(tester, find.text('Make a task'));
    await tapOn(tester, find.text('Make the task'));
    expect(opened.api.tasks.all.values.single.title.runes, hasLength(200));
  });

  testDesktop('the list says who has a task, until when and what is new', (
    tester,
  ) async {
    final now = DateTime.now();
    opened.api.tasks
      ..add('Try the fix', by: 'mako', assignedTo: 'ann', isNew: true)
      ..add('Order a cable')
      ..add(
        'Check the log',
        assignedTo: 'tess',
        due: DateTime(now.year - 1, 12, 28),
      )
      ..add('', isMessageDeleted: true)
      ..add('');
    await openList(tester);
    expect(find.text('New for you'), findsOneWidget);
    expect(find.text('Nobody has it'), findsNWidgets(3));
    expect(find.text('Was for 28 December ${now.year - 1}'), findsOneWidget);
    expect(find.text('Title gone with its message'), findsOneWidget);
    expect(
      find.text('Title gone with the account that wrote it'),
      findsOneWidget,
    );
    // The server knows that it was seen, and it stays marked while someone looks.
    expect(opened.api.log, contains('seen task t1'));
    opened.live.push({'type': 'task_seen', 'task_id': 't1'});
    await tester.pumpAndSettle();
    expect(opened.api.log.where((line) => line == 'seen task t1').length, 1);
    expect(find.text('New for you'), findsOneWidget);

    expect(find.text('All, 5'), findsOneWidget);
    await tapOn(tester, find.text('Yours, 1'));
    expect(find.byType(TaskRow), findsOneWidget);
    expect(find.text('Try the fix'), findsOneWidget);
  });

  testDesktop('a tick can be undone for a few seconds', (tester) async {
    opened.api.tasks
      ..add('Try the fix')
      ..add('Order a cable');
    await openList(tester);
    await tapOn(tester, tickOf('Try the fix'));
    expect(opened.api.tasks.all['t1']!.isDone, isTrue);
    // It keeps its place, crossed out.
    expect(
      tester.getTopLeft(find.text('Try the fix')).dy,
      lessThan(tester.getTopLeft(find.text('Order a cable')).dy),
    );
    await tapOn(tester, find.text('Undo'));
    expect(opened.api.tasks.all['t1']!.isDone, isFalse);
    expect(find.text('Undo'), findsNothing);

    await tapOn(tester, tickOf('Try the fix'));
    await tester.pump(const Duration(seconds: 9));
    await tester.pumpAndSettle();
    expect(find.text('Try the fix'), findsNothing);
    expect(find.text('Undo'), findsNothing);
  });

  testDesktop('what is done can be looked up and opened again', (tester) async {
    opened.api.tasks.pageSize = 2;
    for (final title in ['One', 'Two', 'Three']) {
      final task = opened.api.tasks.add(title);
      opened.api.tasks.edit(task.id, by: 'mako', isDone: true);
    }
    await openList(tester);
    await tapOn(tester, find.text('Done'));
    expect(find.text('Three'), findsOneWidget);
    expect(find.text('One'), findsNothing);
    await tapOn(tester, find.text('Show more'));
    expect(find.text('One'), findsOneWidget);
    expect(find.text('Show more'), findsNothing);
    await tapOn(tester, tickOf('Three'));
    expect(opened.api.tasks.all['t3']!.isDone, isFalse);
    expect(find.text('Three'), findsNothing);
    await tapOn(tester, find.byTooltip('Back to the open tasks'));
    expect(find.text('Three'), findsOneWidget);
  });

  testDesktop('two titles at once are both shown, and the person picks', (
    tester,
  ) async {
    opened.api.tasks.add('Try the fix');
    await openList(tester);

    Future<void> write(String text) async {
      await openMenu(tester, opened.api.tasks.all['t1']!.title);
      await tapOn(tester, find.text('Change it'));
      await tester.enterText(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.byType(TextField),
        ),
        text,
      );
      await tester.pump();
    }

    await write('Try the fix on an old phone');
    opened.api.tasks.edit('t1', by: 'mako', title: 'Try it on two phones');
    await tapOn(tester, find.text('Save'));
    expect(find.text('This task just changed'), findsOneWidget);
    expect(find.text('Mako changed it while you were typing.'), findsOneWidget);
    expect(find.text('Try the fix on an old phone'), findsOneWidget);
    expect(opened.api.tasks.all['t1']!.title, 'Try it on two phones');
    await tapOn(tester, find.text('Use mine'));
    expect(opened.api.tasks.all['t1']!.title, 'Try the fix on an old phone');

    await write('Something else');
    opened.api.tasks.edit('t1', by: 'mako', title: 'Mine stays');
    await tapOn(tester, find.text('Save'));
    await tapOn(tester, find.text('Keep how it is now'));
    expect(opened.api.tasks.all['t1']!.title, 'Mine stays');
  });

  testDesktop('changes to different things are both kept', (tester) async {
    opened.api.tasks.add('Try the fix');
    await openList(tester);
    // This app has not heard of it yet.
    opened.api.tasks.edit('t1', by: 'mako', title: 'Try it on two phones');
    await openMenu(tester, 'Try the fix');
    await tapOn(tester, find.text('Take it'));
    final task = opened.api.tasks.all['t1']!;
    expect((task.title, task.assignedTo), ('Try it on two phones', 'ann'));
  });

  testDesktop('taking a task that someone else just took changes nothing', (
    tester,
  ) async {
    opened.api.tasks.add('Try the fix');
    await openList(tester);
    opened.api.tasks.edit('t1', by: 'mako', assignedTo: ('mako',));
    await openMenu(tester, 'Try the fix');
    await tapOn(tester, find.text('Take it'));
    expect(opened.api.tasks.all['t1']!.assignedTo, 'mako');
    expect(find.textContaining('Mako just changed this task'), findsOneWidget);
    expect(find.text('Mako'), findsWidgets);
  });

  testDesktop('one task shows what happened, and follows changes', (
    tester,
  ) async {
    final message = opened.api.post('netcode', 'Fix is up', by: 'tess');
    opened.api.tasks.add('Try the fix', by: 'mako', messageId: message.id);
    await openList(tester);
    await tapOn(tester, find.text('Try the fix'));
    expect(find.text('Mako made it', findRichText: true), findsOneWidget);
    expect(find.textContaining('From the message of Tess'), findsOneWidget);
    await tapOn(tester, find.text('Nobody'));
    await tapOn(tester, find.widgetWithText(MenuItemButton, 'Ann, you'));
    expect(find.text('You took it', findRichText: true), findsOneWidget);
    await tapOn(tester, find.text('Hand it back'));
    expect(opened.api.tasks.all['t1']!.assignedTo, isNull);
    await tapOn(tester, find.text('No day'));
    await tapOn(tester, find.text('Tomorrow'));
    expect(opened.api.tasks.all['t1']!.due, isNotNull);
    await hear(
      tester,
      opened.api.tasks.edit('t1', by: 'mako', assignedTo: ('tess',)),
    );
    expect(
      find.text('Mako gave it to Tess', findRichText: true),
      findsOneWidget,
    );
    await tapOn(tester, find.text('Show in chat'));
    expect(find.text('What happened'), findsOneWidget);
    expect(opened.session.timeline!.target?.id, message.id);
  });

  testDesktop('a moderator deletes a task after a question', (tester) async {
    opened.api.tasks
      ..add('Try the fix', by: 'mako')
      ..add('Order a cable', by: 'mako');
    await openList(tester);
    Future<void> ask(String title) async {
      await tapOn(tester, find.text(title));
      await tapOn(tester, find.text('Delete'));
      expect(find.text('Delete this task?'), findsOneWidget);
    }

    final delete = find.widgetWithText(FilledButton, 'Delete');
    await ask('Try the fix');
    await tapOn(tester, find.text('Cancel'));
    expect(opened.api.tasks.all, contains('t1'));
    await tapOn(tester, find.text('Delete'));
    opened.api.tasks.failure = ApiException.offline;
    await tapOn(tester, delete);
    expect(find.textContaining('Not deleted.'), findsOneWidget);
    opened.api.tasks.failure = null;
    await tapOn(tester, delete);
    expect(opened.api.tasks.all, isNot(contains('t1')));
    // Back in the list, without it.
    expect(find.text('Order a cable'), findsOneWidget);
    expect(find.text('Try the fix'), findsNothing);

    // Another moderator was faster.
    await ask('Order a cable');
    opened.api.tasks.all.clear();
    await tapOn(tester, delete);
    expect(find.text('Delete this task?'), findsNothing);
    expect(find.text('Order a cable'), findsNothing);
  });

  testDesktop('someone who is no moderator has no way to delete a task', (
    tester,
  ) async {
    opened.api.serverList = [
      _server(held: const {'view_channel', 'send_messages'}),
    ];
    opened.api.tasks.add('Try the fix');
    await openList(tester);
    await tapOn(tester, find.text('Try the fix'));
    expect(find.text('What happened'), findsOneWidget);
    expect(find.text('Delete'), findsNothing);
  });

  testDesktop('whoever may only read can still hand a task back', (
    tester,
  ) async {
    opened.api.serverList = [
      _server(held: const {'view_channel'}),
    ];
    opened.api.tasks
      ..add('Bring the router', by: 'mako', assignedTo: 'ann')
      ..add('Order a cable', by: 'mako');
    await openList(tester);
    expect(
      find.text('Only people who may write here can change tasks.'),
      findsOneWidget,
    );
    expect(find.text('Add a task'), findsNothing);
    expect(tester.widget<Checkbox>(tickOf('Order a cable')).onChanged, isNull);
    await openMenu(tester, 'Bring the router');
    expect(find.text('Change it'), findsNothing);
    await tapOn(tester, find.text('Hand it back'));
    expect(opened.api.tasks.all['t1']!.assignedTo, isNull);
  });

  testDesktop('a card says that someone gave a task, until an answer', (
    tester,
  ) async {
    await opened.open(tester);
    Future<void> give(String title) async {
      final task = opened.api.tasks.add(
        title,
        by: 'mako',
        assignedTo: 'ann',
        isNew: true,
        channelId: 'roadmap',
      );
      opened.live.push({
        'type': 'task_given',
        'server_id': 's1',
        'channel_id': task.channelId,
        'task_id': task.id,
      });
      await tester.pumpAndSettle();
    }

    await give('Try the fix');
    expect(find.text('Mako gave you a task'), findsOneWidget);
    expect(find.text('Try the fix'), findsOneWidget);
    await tapOn(tester, find.text('Later'));
    expect(find.text('Mako gave you a task'), findsNothing);
    expect(opened.api.tasks.all['t1']!.isNew, isTrue);

    await give('Order a cable');
    await give('Check the log');
    expect(find.text('You got one more.'), findsOneWidget);
    await tapOn(tester, find.text('Open'));
    expect(find.text('What happened'), findsOneWidget);
    expect(opened.session.channel!.id, 'roadmap');
    expect(opened.api.log, contains('seen task t3'));
    expect(find.text('Order a cable'), findsOneWidget);
    // Another device showed it.
    opened.live.push({'type': 'task_seen', 'task_id': 't2'});
    await tester.pumpAndSettle();
    expect(find.text('Mako gave you a task'), findsNothing);
  });

  testDesktop('the tasks load again after a problem', (tester) async {
    opened.api.tasks.add('Try the fix');
    await openList(tester);
    // Those that were there stay while the server can't be reached.
    opened.api.tasks.failure = ApiException.offline;
    await hear(tester, opened.api.tasks.all['t1']!);
    expect(find.text('Try the fix'), findsOneWidget);
    // What the person may no longer see goes.
    opened.api.tasks.failure = const ApiException(ApiProblem.notFound, 'Gone');
    await hear(tester, opened.api.tasks.all['t1']!);
    expect(find.text('Try the fix'), findsNothing);
    expect(find.text('The tasks could not be loaded'), findsOneWidget);
    opened.api.tasks.failure = null;
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(find.text('Try the fix'), findsOneWidget);
  });

  testDesktop('the space bar ticks off, and a screen reader hears it all', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    opened.api.tasks
      ..add('Try the fix', assignedTo: 'ann')
      ..add('Order a cable');
    await openList(tester);
    expect(
      find.bySemanticsLabel('Try the fix, for you, not done, 1 of 2'),
      findsOneWidget,
    );
    Focus.of(tester.element(find.text('Try the fix'))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(opened.api.tasks.all['t1']!.isDone, isTrue);
    expect(find.bySemanticsLabel('Done, undo available'), findsOneWidget);
    await tester.pump(const Duration(seconds: 9));
    await tester.pumpAndSettle();
    // The keyboard goes on with the next one.
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(opened.api.tasks.all['t2']!.isDone, isTrue);
    await tester.pump(const Duration(seconds: 9));
    semantics.dispose();
  });

  testWidgets('on a phone, back leads from a task to the list', (tester) async {
    opened.api.tasks.add('Try the fix');
    await openList(tester, size: phone);
    await tapOn(tester, find.text('Try the fix'));
    expect(find.text('What happened'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('What happened'), findsNothing);
    expect(find.text('Try the fix'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(TasksView), findsNothing);
    expect(find.byType(MessageTile), findsNothing);
  });

  testWidgets('on a phone, a call stays in reach while a task is made', (
    tester,
  ) async {
    await opened.open(tester, size: phone);
    await opened.session.joinCall(opened.session.channelHere('room')!);
    await tester.pumpAndSettle();
    await tapOn(tester, find.text('netcode'));
    await tapOn(tester, find.byTooltip('Add something'));
    await tapOn(tester, find.text('Add a task'));
    Finder ofCall(String label) => find.bySemanticsLabel(label).hitTestable();
    expect(find.text('Make a task'), findsOneWidget);
    expect(ofCall('Mute'), findsOneWidget);
    expect(ofCall('Leave call'), findsOneWidget);

    // Also while someone types.
    tester.view.viewInsets = const FakeViewPadding(bottom: 336);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(ofCall('Mute'), findsOneWidget);
    expect(ofCall('Leave call'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'Try the fix');
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    await tapOn(tester, find.text('Make the task'));
    expect(opened.api.tasks.all.values.single.title, 'Try the fix');
  });

  testDesktop('a click beside the window keeps what was typed', (tester) async {
    opened.api.tasks.add('Try the fix');
    await openList(tester);
    await tapOn(tester, find.byTooltip('Add something'));
    await tapOn(tester, find.text('Add a task').last);
    await tester.enterText(find.byType(TextField).last, 'Something else');
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.text('Something else'), findsOneWidget);
  });
}
