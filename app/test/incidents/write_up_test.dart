import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/files/file_saver.dart';
import 'package:null9/incidents/incident.dart';
import 'package:null9/incidents/timeline_tab.dart';
import 'package:null9/incidents/write_up.dart';
import 'package:null9/incidents/write_up_window.dart';
import 'package:null9/message_body/spoiler_covers.dart';
import 'package:null9/screens/call_places.dart';
import 'package:null9/tasks/task_fields.dart';
import 'package:null9/ui/in_reach.dart';

import '../permissions/open_app.dart';
import 'fake_incident_api.dart';
import 'incident_server.dart';

class _Saver implements FileSaver {
  String? name;
  String? text;
  bool isPicked = true;
  bool isBroken = false;

  @override
  Future<bool> save(String name, Future<void> Function(File) download) async {
    if (isBroken) throw const FileSystemException('Full');
    if (!isPicked) return false;
    final folder = Directory.systemTemp.createTempSync();
    final file = File('${folder.path}/file');
    await download(file);
    this.name = name;
    text = file.readAsStringSync();
    folder.deleteSync(recursive: true);
    return true;
  }
}

final tab = find.byType(TimelineTab);

Finder inWindow(Finder finder) =>
    find.descendant(of: find.byType(Dialog), matching: finder);

void main() {
  late OpenApp opened;
  late FakeIncident broken;
  late _Saver saver;

  setUp(() {
    saver = _Saver();
    opened = openedWithIncidents();
    broken = opened.api.incidents.add(
      'Minecraft is down',
      ago: const Duration(minutes: 26, seconds: 5),
    );
  });

  Future<void> openChannel(WidgetTester tester) async {
    await opened.open(tester);
    await tapOn(tester, find.text('Minecraft is down').first);
  }

  Future<void> openIt(WidgetTester tester) async {
    await openChannel(tester);
    await tapOn(tester, find.text('It works again…'));
  }

  /// The same, with a place for the file.
  Future<void> openWithSaver(WidgetTester tester) async {
    await openChannel(tester);
    final channel = opened.session.channel!;
    unawaited(
      writeItUp(
        tester.element(tab),
        opened.session,
        channel,
        channel.incident!,
        saver: saver,
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder whatHappened() => inWindow(find.byType(TextField)).first;

  Future<void> pick(WidgetTester tester, String channel) async {
    await tapOn(tester, inWindow(find.byType(FieldMenu)).last);
    await tapOn(tester, find.widgetWithText(MenuItemButton, channel));
  }

  Future<void> addTask(WidgetTester tester, String title, {String? to}) async {
    await tapOn(tester, inWindow(find.text('Add a task')));
    await tester.enterText(
      find.descendant(
        of: find.byType(Dialog).last,
        matching: find.byType(TextField),
      ),
      title,
    );
    await tester.pump();
    if (to != null) {
      await tapOn(tester, find.text('Nobody').last);
      await tapOn(tester, find.widgetWithText(MenuItemButton, to));
    }
    await tapOn(tester, find.text('Add it'));
  }

  List<String> changes() => [
    for (final line in opened.api.log)
      if (line.startsWith('send ') ||
          line.startsWith('edit ') ||
          line.startsWith('make task') ||
          line.startsWith('end '))
        line.split('\n').first,
  ];

  testDesktop('opening it ends nothing', (tester) async {
    await openIt(tester);
    expect(inWindow(find.text('It works again')), findsOneWidget);
    expect(inWindow(find.textContaining('26 minutes')), findsOneWidget);
    expect(inWindow(find.text('Mako was in charge')), findsOneWidget);
    expect(
      tester.widget<TextField>(whatHappened()).controller!.text,
      isEmpty,
      reason: 'the app writes nothing by itself',
    );
    expect(inWindow(find.text('The timeline, 1 entry')), findsOneWidget);
    expect(isEnabled(tester, 'Post it'), isFalse);
    await tester.enterText(whatHappened(), 'The disk was full.');
    await tapOn(tester, find.text('Not yet'));
    expect(broken.endedAt, isNull);

    // What was written waits for the next time.
    await tapOn(tester, find.text('It works again…'));
    expect(find.text('The disk was full.'), findsOneWidget);
  });

  testDesktop('the message goes first, then the tasks, and the end is last', (
    tester,
  ) async {
    await openIt(tester);
    await tester.enterText(whatHappened(), 'The disk was full.');
    await addTask(tester, 'Delete backups after 14 days', to: 'Mako');
    await addTask(tester, 'Warn us before the disk is full');
    expect(inWindow(find.text('Nobody has it')), findsOneWidget);
    await pick(tester, 'raids');
    await tapOn(tester, find.text('Post it'));

    expect(find.byType(Dialog), findsNothing);
    final posted = opened.api.posted.last;
    expect(changes(), [
      'send Minecraft was down',
      startsWith('make task Delete backups after 14 days'),
      startsWith('make task Warn us before the disk is full'),
      'end i1 with ${posted.id}',
    ]);
    expect(posted.channelId, 'raids');
    expect(posted.body, endsWith('\n\nThe disk was full.'));
    final tasks = opened.api.tasks.all.values.toList();
    expect([for (final task in tasks) task.messageId], [posted.id, posted.id]);
    expect([for (final task in tasks) task.assignedTo], ['mako', null]);
    expect([for (final task in tasks) task.channelId], ['raids', 'raids']);
    expect(find.text('Broken now'), findsNothing);
  });

  testDesktop('the channel is remembered', (tester) async {
    opened.settings.setChoice('incidents.posted_in.s1', 'raids');
    await openIt(tester);
    expect(inWindow(find.text('raids')), findsOneWidget);
    expect(isEnabled(tester, 'Post it'), isTrue);
    await tapOn(tester, inWindow(find.byType(FieldMenu)).last);
    // Nobody posts it where it was sorted out.
    expect(
      find.widgetWithText(MenuItemButton, 'Minecraft is down'),
      findsNothing,
    );
  });

  testDesktop('says how many more people will read it', (tester) async {
    opened.api.viewerIds['text-i1'] = {'ann', 'mako'};
    opened.api.viewerIds['netcode'] = {'ann', 'mako'};
    await openIt(tester);
    await pick(tester, 'raids');
    final others = opened.api.memberList.length - 2;
    expect(
      find.text("$others people who can't see this channel will read it"),
      findsOneWidget,
    );
    await pick(tester, 'netcode');
    expect(find.textContaining("who can't see"), findsNothing);
  });

  testDesktop('nobody posts before that is known', (tester) async {
    await openIt(tester);
    opened.api.failures['people raids'] = ApiException.offline;
    await pick(tester, 'raids');
    expect(
      find.text("People who can't see this channel may read it"),
      findsOneWidget,
    );
  });

  testDesktop('a task is for someone who can see the channel', (tester) async {
    opened.api.viewerIds['raids'] = {'ann', 'tess'};
    await openIt(tester);
    await addTask(tester, 'Delete backups', to: 'Mako');
    await addTask(tester, 'Look at the logs', to: 'Tess');
    await pick(tester, 'raids');
    expect(inWindow(find.text('Nobody has it')), findsOneWidget);
    expect(inWindow(find.text('Tess')), findsOneWidget);
  });

  testDesktop('a task can be left out again', (tester) async {
    await openIt(tester);
    await addTask(tester, 'Delete backups');
    await tapOn(tester, find.byTooltip('Leave out "Delete backups"'));
    expect(find.text('Delete backups'), findsNothing);
  });

  testDesktop('nothing is posted twice after a lost answer', (tester) async {
    await openIt(tester);
    await tester.enterText(whatHappened(), 'The disk was full.');
    await pick(tester, 'raids');
    opened.api.losesNextAnswer = true;
    await tapOn(tester, find.text('Post it'));
    expect(find.text('The write-up was not posted'), findsOneWidget);
    expect(find.textContaining('Your text is kept here.'), findsOneWidget);
    expect(broken.endedAt, isNull);

    // It may be there already, so what changed since goes into the same message.
    await tester.enterText(whatHappened(), 'The disk was full of backups.');
    await tapOn(tester, find.text('Try again'));
    expect(
      opened.api.posted.where((one) => one.channelId == 'raids'),
      hasLength(1),
    );
    expect(opened.api.posted.last.body, endsWith('full of backups.'));
    expect(broken.endedAt, isNotNull);
  });

  testDesktop('tasks are not made twice after a lost answer', (tester) async {
    await openIt(tester);
    await addTask(tester, 'One');
    await addTask(tester, 'Two');
    await pick(tester, 'raids');
    opened.api.tasks.losesNextAnswer = true;
    await tapOn(tester, find.text('Post it'));
    expect(
      find.text('The write-up is posted, but not all tasks are made'),
      findsOneWidget,
    );
    expect(broken.endedAt, isNull);
    // Also after a look at something else.
    await tapOn(tester, find.text('Not yet'));
    await tapOn(tester, find.text('It works again…'));
    await tapOn(tester, find.text('Post it'));
    expect(
      [for (final task in opened.api.tasks.all.values) task.title],
      ['One', 'Two'],
    );
    expect(
      opened.api.posted.where((one) => one.channelId == 'raids'),
      hasLength(1),
    );
    expect(broken.endedAt, isNotNull);
  });

  testDesktop('only the end is tried again once the rest is done', (
    tester,
  ) async {
    await openIt(tester);
    await addTask(tester, 'One');
    await pick(tester, 'raids');
    opened.api.incidents.beforeEnd = () => throw ApiException.offline;
    await tapOn(tester, find.text('Post it'));
    expect(
      find.text('The write-up is posted, but this is still open'),
      findsOneWidget,
    );
    opened.api.log.clear();
    await tapOn(tester, find.text('Try again'));
    expect(changes(), ['end i1 with ${opened.api.posted.last.id}']);
  });

  testDesktop('there is no second write-up when someone was faster', (
    tester,
  ) async {
    await openIt(tester);
    await tester.enterText(whatHappened(), 'The disk was full.');
    await addTask(tester, 'One');
    await pick(tester, 'raids');
    // Nothing told the app yet.
    opened.api.incidents.endedBy(broken, 'mako');
    await tapOn(tester, find.text('Post it'));
    expect(find.text('Mako already said that it works again'), findsOneWidget);
    expect(find.textContaining('Nothing was posted'), findsOneWidget);
    expect(find.text('The disk was full.'), findsOneWidget);
    expect(changes(), isEmpty);
    expect(isEnabled(tester, 'Post it'), isFalse);
    expect(isEnabled(tester, 'Save as a file'), isTrue);
  });

  testDesktop('says so as soon as someone else ends it', (tester) async {
    await openIt(tester);
    await pick(tester, 'raids');
    opened.api.incidents.endedBy(broken, 'mako');
    opened.session.incidents.changed('i1');
    await tester.pumpAndSettle();
    expect(find.text('Mako already said that it works again'), findsOneWidget);
    expect(isEnabled(tester, 'Post it'), isFalse);
  });

  testDesktop('says so when two people post at the same moment', (
    tester,
  ) async {
    await openIt(tester);
    await pick(tester, 'raids');
    opened.api.incidents.beforeEnd = () =>
        opened.api.incidents.endedBy(broken, 'mako');
    await tapOn(tester, find.text('Post it'));
    expect(find.text('Mako already said that it works again'), findsOneWidget);
    expect(find.textContaining('Yours is posted too'), findsOneWidget);
    expect(isEnabled(tester, 'Post it'), isFalse);
  });

  testDesktop('an end whose answer got lost is no one else', (tester) async {
    await openIt(tester);
    await pick(tester, 'raids');
    opened.api.incidents.losesNextAnswer = true;
    await tapOn(tester, find.text('Post it'));
    expect(
      find.text('The write-up is posted, but this is still open'),
      findsOneWidget,
    );
    opened.api.log.clear();
    await tapOn(tester, find.text('Try again'));
    expect(find.byType(Dialog), findsNothing);
    expect(changes(), isEmpty);
  });

  testDesktop('without a connection it still says what is posted', (
    tester,
  ) async {
    await openIt(tester);
    await pick(tester, 'raids');
    opened.api.incidents.beforeEnd = () => throw ApiException.offline;
    await tapOn(tester, find.text('Post it'));
    opened.api.incidents.failure = ApiException.offline;
    await tapOn(tester, find.text('Try again'));
    expect(
      find.text('The write-up is posted, but this is still open'),
      findsOneWidget,
    );
  });

  testDesktop('posts again after someone deleted the message', (tester) async {
    await openIt(tester);
    await pick(tester, 'raids');
    opened.api.incidents.beforeEnd = () => throw ApiException.offline;
    await tapOn(tester, find.text('Post it'));
    final first = opened.api.posted.last;
    await opened.api.delete(first.id);
    await tapOn(tester, find.text('Try again'));
    expect(find.byType(Dialog), findsNothing);
    expect(opened.api.posted.last.id, isNot(first.id));
    expect(opened.api.incidents.writeUps['i1'], opened.api.posted.last.id);
  });

  testDesktop('a file does not need the message that someone deleted', (
    tester,
  ) async {
    await openWithSaver(tester);
    await pick(tester, 'raids');
    opened.api.incidents.beforeEnd = () => throw ApiException.offline;
    await tapOn(tester, find.text('Post it'));
    await opened.api.delete(opened.api.posted.last.id);
    await tester.runAsync(() async {
      await tester.tap(find.text('Save as a file').first);
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(changes().last, 'end i1');
  });

  testDesktop('the time is the one of the last try', (tester) async {
    await openIt(tester);
    await pick(tester, 'raids');
    final draft = opened.session.incidents.drafts['i1']!;
    opened.api.failure = ApiException.offline;
    await tapOn(tester, find.text('Post it'));
    // As if that was an hour ago.
    draft.endedAt = DateTime.now().subtract(const Duration(minutes: 20));
    opened.api.failure = null;
    await tapOn(tester, find.text('Try again'));
    expect(opened.api.posted.last.body, contains('26 minutes'));
  });

  testDesktop('the call stays within reach meanwhile', (tester) async {
    bool isInReach() =>
        ModalRoute.of(tester.element(find.byType(CallWindow).last))
            is InReachRoute;
    await openIt(tester);
    expect(isInReach(), isTrue);
    await tapOn(tester, inWindow(find.text('Change')));
    expect(isInReach(), isTrue);
    await tapOn(tester, find.text('Close'));
    await tapOn(tester, inWindow(find.text('Add a task')));
    expect(isInReach(), isTrue);
  });

  testDesktop('a channel that refuses can be changed', (tester) async {
    await openIt(tester);
    await pick(tester, 'raids');
    opened.api.failure = const ApiException(
      ApiProblem.forbidden,
      'You may not write there.',
    );
    await tapOn(tester, find.text('Post it'));
    opened.api.failure = null;
    await pick(tester, 'netcode');
    await tapOn(tester, find.text('Post it'));
    expect(opened.api.posted.last.channelId, 'netcode');
  });

  testDesktop('the file holds everything, and ends it too', (tester) async {
    await openWithSaver(tester);
    await tester.enterText(whatHappened(), 'The disk was full.');
    await addTask(tester, 'Delete backups', to: 'Mako');
    await tester.runAsync(() async {
      await tester.tap(find.text('Save as a file'));
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(saver.name, startsWith('Minecraft was down, '));
    expect(saver.text, contains('The disk was full.'));
    expect(saver.text, contains('- Delete backups (Mako)'));
    expect(saver.text, contains('Something broke: Minecraft is down'));
    // Nothing of it went to the server.
    expect(changes(), ['end i1']);
    expect(opened.api.tasks.all, isEmpty);
  });

  testDesktop('without a file it is not over', (tester) async {
    saver.isPicked = false;
    await openWithSaver(tester);
    await tapOn(tester, find.text('Save as a file'));
    expect(broken.endedAt, isNull);
    saver.isBroken = true;
    await tapOn(tester, find.text('Save as a file'));
    expect(find.text('The file could not be saved'), findsOneWidget);
    expect(broken.endedAt, isNull);
  });

  testDesktop('an entry is corrected from there', (tester) async {
    opened.api.incidents.note(
      broken,
      EntryKind.words,
      by: 'ann',
      words: 'Old backups moved',
    );
    await openIt(tester);
    await tapOn(tester, inWindow(find.text('Change')));
    await tapOn(
      tester,
      find.descendant(
        of: find.byType(Dialog).last,
        matching: find.byTooltip('Options of this entry'),
      ),
    );
    await tapOn(tester, find.text('Correct it'));
    final words = find
        .descendant(
          of: find.byType(Dialog).last,
          matching: find.byType(TextField),
        )
        .first;
    await tester.enterText(words, 'Old backups deleted');
    await tester.pump();
    await tapOn(tester, find.text('Save it'));
    expect(
      [for (final one in broken.entries) one.words],
      ['', 'Old backups deleted'],
    );
  });

  testWidgets('a phone has the file at the top', (tester) async {
    await opened.open(tester, size: phone);
    await tapOn(tester, find.text('Minecraft is down').first);
    await tapOn(tester, find.byTooltip('Kept here'));
    await tapOn(tester, find.text('It works again…'));
    expect(find.byTooltip('Save as a file'), findsOneWidget);
    await pick(tester, 'raids');
    await tapOn(tester, find.text('Post it'));
    expect(opened.api.posted.last.channelId, 'raids');
  });

  group('the posted write-up', () {
    Message post({String? incidentId, String? body}) => opened.api.post(
      'netcode',
      body ??
          writeUpBody(
            line: 'Minecraft is down',
            beganAt: DateTime.now().subtract(const Duration(minutes: 30)),
            endedAt: DateTime.now().subtract(const Duration(minutes: 4)),
            text: 'The disk was **full**.',
          ),
      by: 'mako',
      writeUp: WriteUp(
        beganAt: DateTime.now().subtract(const Duration(minutes: 30)),
        endedAt: DateTime.now().subtract(const Duration(minutes: 4)),
        incidentId: incidentId,
      ),
    );

    testDesktop('keeps its spoilers covered', (tester) async {
      final now = DateTime.now();
      post(
        body: writeUpBody(
          line: 'Minecraft is down',
          beganAt: now,
          endedAt: now,
          text: 'So: ||he burns it|| wow',
        ),
      );
      await opened.open(tester);
      expect(find.byType(SpoilerCover), findsOneWidget);
    });

    testDesktop('says what was wrong, and how long', (tester) async {
      final message = post(incidentId: 'i1');
      opened.api.tasks
        ..add('One', messageId: message.id)
        ..add('Two', messageId: message.id);
      await opened.open(tester);
      expect(find.text('It works again'), findsOneWidget);
      expect(find.text('Minecraft was down'), findsOneWidget);
      expect(find.textContaining('26 minutes'), findsOneWidget);
      expect(find.textContaining('The disk was'), findsOneWidget);
      expect(find.text('2 tasks are left'), findsOneWidget);
      await tapOn(tester, find.text('Show the timeline'));
      expect(tab, findsOneWidget);
      expect(opened.session.channel!.id, 'text-i1');
    });

    testDesktop('has no way to a timeline that the reader can not see', (
      tester,
    ) async {
      post();
      await opened.open(tester);
      expect(find.text('It works again'), findsOneWidget);
      expect(find.text('Show the timeline'), findsNothing);
      expect(find.textContaining('are left'), findsNothing);
    });

    testDesktop('is a readable message without the switch', (tester) async {
      post(incidentId: 'i1');
      opened.settings.triesLater = false;
      await opened.open(tester);
      expect(find.text('Show the timeline'), findsNothing);
      expect(
        find.textContaining('Minecraft was down', findRichText: true),
        findsWidgets,
      );
    });
  });
}
