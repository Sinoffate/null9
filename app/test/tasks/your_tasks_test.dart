import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/tasks/tasks_view.dart';
import 'package:null9/tasks/your_tasks.dart';

import '../permissions/open_app.dart';

ServerDetails _withTasks({bool hasTasks = true}) {
  final server = serverWith();
  return ServerDetails(
    id: server.id,
    name: server.name,
    seq: server.seq,
    ownerId: server.ownerId,
    permissions: server.permissions,
    roles: server.roles,
    groups: server.groups,
    channels: server.channels,
    hasTasks: hasTasks,
  );
}

/// Another server, where the person may only read.
const _other = ServerDetails(
  id: 's2',
  name: 'Friday raids',
  seq: 1,
  ownerId: 'mako',
  permissions: {'view_channel'},
  roles: [],
  groups: [],
  hasTasks: true,
  channels: [
    Channel(
      id: 'maps',
      name: 'new-maps',
      kind: ChannelKind.text,
      permissions: {'view_channel'},
    ),
  ],
);

void main() {
  late OpenApp opened;
  var seq = 1000;

  setUp(() {
    opened = OpenApp();
    opened.api
      ..serverList = [_withTasks(), _other]
      ..missed = []
      ..viewerIds['netcode'] = {'ann', 'tess', 'mako'};
    opened.settings
      ..isTestVersion = true
      ..triesNext = true
      ..triesLater = true;
  });

  Future<void> openTasks(WidgetTester tester, {Size size = desktop}) async {
    await opened.open(tester, size: size);
    await tapOn(tester, find.byTooltip('Catch up'));
    await tapOn(tester, find.text('Your tasks'));
  }

  Finder tickOf(String title) => find.descendant(
    of: find.ancestor(of: find.text(title), matching: find.byType(TaskRow)),
    matching: find.byType(Checkbox),
  );

  Finder inList(String text) => find.descendant(
    of: find.byType(YourTasks),
    matching: find.textContaining(text, findRichText: true),
  );

  testDesktop('the own tasks of all servers stand by channel', (tester) async {
    opened.api.tasks
      ..add('Name the level', channelId: 'maps', assignedTo: 'ann')
      ..add('Draw it', channelId: 'roadmap', assignedTo: 'ann', isNew: true)
      ..add('Try the fix', assignedTo: 'ann')
      ..add('Not mine', assignedTo: 'tess')
      ..add('Hidden', channelId: 'secret', assignedTo: 'ann');
    await openTasks(tester);
    expect(find.text('Not mine'), findsNothing);
    expect(find.text('Hidden'), findsNothing);
    final order = [
      for (final text in [
        'netcode',
        'Try the fix',
        'roadmap',
        'Draw it',
        'new-maps  Friday raids',
        'Name the level',
      ])
        tester.getTopLeft(inList(text)).dy,
    ];
    expect([...order]..sort(), order);
    expect(inList('No day'), findsNWidgets(3));
    expect(find.text('All seen'), findsNothing);
    // It was seen now, and stays marked until the list closes.
    expect(inList('New for you'), findsOneWidget);
    expect(opened.api.log, contains('seen task t2'));
    // Who may only read there can still hand it back.
    expect(tester.widget<Checkbox>(tickOf('Name the level')).onChanged, isNull);
  });

  testDesktop('a tick can be undone, and changes come in', (tester) async {
    opened.api.tasks
      ..add('Try the fix', assignedTo: 'ann')
      ..add('Order a cable', assignedTo: 'ann');
    await openTasks(tester);
    await tapOn(tester, tickOf('Try the fix'));
    expect(opened.api.tasks.all['t1']!.isDone, isTrue);
    await tapOn(tester, find.text('Undo'));
    expect(opened.api.tasks.all['t1']!.isDone, isFalse);

    Focus.of(tester.element(find.text('Try the fix'))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 9));
    await tester.pumpAndSettle();
    expect(find.text('Try the fix'), findsNothing);

    // Someone else takes the last one away.
    opened.api.tasks.edit('t2', by: 'mako', assignedTo: ('mako',));
    opened.live.event(
      'task_changed',
      ++seq,
      task: (channel: 'netcode', task: 't2'),
    );
    await tester.pumpAndSettle();
    expect(find.text('Order a cable'), findsNothing);
    expect(find.text('Nothing to do'), findsOneWidget);
  });

  testDesktop('a press leads to the task, also on another server', (
    tester,
  ) async {
    opened.api.tasks.add('Name it', channelId: 'maps', assignedTo: 'ann');
    await openTasks(tester);
    await tapOn(tester, find.text('Name it'));
    expect(opened.session.channel!.id, 'maps');
    expect(find.text('What happened'), findsOneWidget);
    // The tray comes back to where the person was, as nothing else waits there.
    await tapOn(tester, find.byTooltip('Catch up'));
    expect(find.byType(YourTasks), findsOneWidget);
    await tapOn(tester, find.text('For you'));
    expect(find.text('You are all caught up'), findsOneWidget);
  });

  testDesktop('no card tells of a task while the list is open', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await openTasks(tester);
    opened.api.tasks.add(
      'Try the fix',
      by: 'mako',
      assignedTo: 'ann',
      isNew: true,
    );
    opened.live.push({
      'type': 'task_given',
      'server_id': 's1',
      'channel_id': 'netcode',
      'task_id': 't1',
    });
    opened.live.event(
      'task_changed',
      ++seq,
      task: (channel: 'netcode', task: 't1'),
    );
    await tester.pumpAndSettle();
    expect(find.text('Mako gave you a task'), findsNothing);
    expect(inList('New for you'), findsOneWidget);
  });

  testDesktop('the list loads again after a problem', (tester) async {
    opened.api.tasks
      ..add('Try the fix', assignedTo: 'ann')
      ..failure = ApiException.offline;
    await openTasks(tester);
    expect(find.text('Your tasks could not be loaded'), findsOneWidget);
    opened.api.tasks.failure = null;
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(find.text('Try the fix'), findsOneWidget);
  });

  testDesktop('there is no tab where no server has tasks', (tester) async {
    opened.api.serverList = [_withTasks(hasTasks: false)];
    await opened.open(tester);
    await tapOn(tester, find.byTooltip('Catch up'));
    expect(find.text('You are all caught up'), findsOneWidget);
    expect(find.text('Your tasks'), findsNothing);
  });

  testWidgets('it fits a phone with large text, in a call', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    opened.api.tasks.add(
      'Write down how to change the route',
      assignedTo: 'ann',
      isNew: true,
      due: DateTime(2026, 12, 27),
    );
    await openTasks(tester, size: const Size(360, 740));
    expect(inList('Write down how to change the route'), findsOneWidget);
    await opened.session.joinCall(opened.session.channelHere('room')!);
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Mute').hitTestable(), findsOneWidget);
    expect(find.bySemanticsLabel('Leave call').hitTestable(), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(YourTasks), findsNothing);
  });
}
