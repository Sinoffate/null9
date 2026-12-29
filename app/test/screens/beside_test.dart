import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/screens/channel_list.dart';
import 'package:null9/screens/people_sidebar.dart';
import 'package:null9/screens/timeline_view.dart';
import 'package:null9/screens/voice_view.dart';

import '../permissions/open_app.dart';

const wide = Size(1920, 1040);
final button = find.byTooltip('Open a channel beside this one');

Finder inList(String text) =>
    find.descendant(of: find.byType(ChannelList), matching: find.text(text));

/// The open channels, from left to right.
List<String> open(WidgetTester tester) {
  final views = [
    for (final view in tester.elementList(find.byType(TimelineView)))
      (tester.getTopLeft(find.byWidget(view.widget)).dx, view.widget),
  ]..sort((a, b) => a.$1.compareTo(b.$1));
  return [for (final (_, view) in views) (view as TimelineView).channel.name];
}

void main() {
  late OpenApp it;
  setUp(() => it = OpenApp());

  Future<void> openBeside(WidgetTester tester, String name) async {
    await tapOn(tester, button);
    await tapOn(tester, find.widgetWithText(MenuItemButton, name));
  }

  testDesktop('A channel opens beside another only when asked, and stays', (
    tester,
  ) async {
    it.api
      ..post('netcode', 'left one', by: 'mako')
      ..post('roadmap', 'right one', by: 'mako');
    await it.open(tester, size: wide);
    expect(open(tester), ['netcode']);

    await openBeside(tester, 'roadmap');
    expect(open(tester), ['netcode', 'roadmap']);
    expect(find.text('right one', findRichText: true), findsOneWidget);
    expect(it.settings.choice<String>('beside.s1'), 'roadmap');
    expect(it.session.inView, hasLength(2));
    final [left, right] = tester
        .widgetList(find.byType(TimelineView))
        .map((view) => tester.getSize(find.byWidget(view)).width)
        .toList();
    expect(left, closeTo(right, 2));
    expect(tester.takeException(), isNull);

    await tapOn(tester, find.byTooltip('Close roadmap'));
    expect(open(tester), ['netcode']);
    expect(it.settings.choice<String>('beside.s1'), isNull);
    expect(it.session.inView, hasLength(1));
  });

  testDesktop('New messages arrive in both, and each has its own field', (
    tester,
  ) async {
    await it.open(tester, size: wide);
    await openBeside(tester, 'roadmap');
    await tester.enterText(find.byType(EditableText).last, 'to the right');
    await tapOn(tester, find.byTooltip('Send').last);
    expect(it.api.posted.single.channelId, 'roadmap');
    expect(it.api.posted.single.body, 'to the right');
  });

  testDesktop('What arrives in the one beside is read at once', (tester) async {
    await it.open(tester, size: wide);
    await openBeside(tester, 'roadmap');
    final sent = it.api.post('roadmap', 'hello', by: 'mako');
    it.live.event('message_created', sent.seq, server: 's1', message: sent);
    await tester.pumpAndSettle();
    expect(find.text('hello', findRichText: true), findsOneWidget);
    expect(it.session.channelHere('roadmap')!.unread, 0);
    expect(it.session.channelHere('roadmap')!.readSeq, sent.seq);
  });

  testDesktop('Choosing the one beside swaps them', (tester) async {
    await it.open(tester, size: wide);
    await openBeside(tester, 'roadmap');
    await tapOn(tester, inList('roadmap'));
    expect(open(tester), ['roadmap', 'netcode']);
  });

  testDesktop('It is remembered, and waits while the window is narrow', (
    tester,
  ) async {
    it.settings.setChoice('beside.s1', 'roadmap');
    await it.open(tester, size: wide);
    expect(open(tester), ['netcode', 'roadmap']);
    tester.view.physicalSize = desktop;
    await tester.pumpAndSettle();
    expect(open(tester), ['netcode']);
    expect(button, findsNothing);
    tester.view.physicalSize = wide;
    await tester.pumpAndSettle();
    expect(open(tester), ['netcode', 'roadmap']);
  });

  testDesktop('It closes when the channel is gone', (tester) async {
    it.settings.setChoice('beside.s1', 'gone');
    await it.open(tester, size: wide);
    expect(open(tester), ['netcode']);
  });

  testDesktop('A right click opens a voice channel beside without joining', (
    tester,
  ) async {
    await it.open(tester, size: wide);
    await tester.tap(inList('Staff room'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tapOn(tester, find.text('Open beside the open channel'));
    expect(open(tester), ['netcode']);
    expect(find.byType(VoiceView), findsOneWidget);
    expect(it.session.callChannel, isNull);
    expect(find.text('Join call'), findsOneWidget);
  });

  testDesktop('A thread of the one beside is named after it', (tester) async {
    it.api
      ..post('roadmap', 'root', by: 'mako')
      ..post('roadmap', 'reply', by: 'tess', root: it.api.posted.last.id);
    it.settings.setChoice('beside.s1', 'roadmap');
    await it.open(tester, size: const Size(1800, 1000));
    it.session.openThread(
      it.session.timelineOf(it.session.channelHere('roadmap')!).messages.first,
    );
    await tester.pumpAndSettle();
    expect(find.text('in roadmap'), findsOneWidget);
    expect(find.byType(PeopleSidebar), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testDesktop('Settings take the whole room', (tester) async {
    it.settings.setChoice('beside.s1', 'roadmap');
    await it.open(tester, size: wide);
    await tapOn(tester, find.text('Server settings'));
    expect(find.byType(TimelineView), findsNothing);
  });

  testDesktop('Threads leave the one beside open', (tester) async {
    it.settings.setChoice('beside.s1', 'roadmap');
    await it.open(tester, size: wide);
    await tapOn(tester, find.text('Threads'));
    expect(open(tester), ['roadmap']);
  });
}
