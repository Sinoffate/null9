import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/permissions/log_details.dart';
import 'package:null9/permissions/log_text.dart';
import 'package:null9/permissions/models.dart';
import 'package:null9/theme/palette.dart';

import 'package:null9/streamer_mode/streamer_mode.dart';

import 'open_app.dart';

LogEntry entry(
  String action, {
  String id = 'e',
  String? by = 'mako',
  bool? byServer = false,
  String? user,
  String? role,
  String? channel,
  String? group,
  String? roleName,
  String? placeName,
  LogPerson? actorNow,
  LogPerson? userNow,
  Json details = const {},
}) => LogEntry(
  id: id,
  createdAt: DateTime(2026, 1, 2, 9, 30),
  action: action,
  actorId: by,
  isByServer: byServer,
  userId: user,
  roleId: role,
  channelId: channel,
  groupId: group,
  roleName: roleName,
  placeName: placeName,
  actor: actorNow,
  user: userNow,
  details: details,
);

void main() {
  late OpenApp it;
  setUp(() => it = OpenApp());

  testDesktop('says what each entry means', (tester) async {
    await it.open(tester);
    Json change(String name, Object? from, Object? to) => {
      name: {'from': from, 'to': to},
    };
    const badge = {'emoji': '🧭', 'name': 'Lost again'};
    final expected = {
      entry(
        'timeout_given',
        user: 'tess',
        details: {'minutes': 90, 'reason': ''},
      ): 'timed out Tess for 90 minutes',
      entry('away_channel_set', channel: 'room', details: {'minutes': 20}):
          'made Staff room the away channel, after 20 minutes',
      entry('moved_in', details: {'from': 'teamspeak'}):
          'moved channels and roles in from TeamSpeak',
      entry('moved_in', details: {'from': 'discord'}):
          'moved channels and roles in from Discord',
      entry('moved_in', details: const {'from': 'ready_made'}):
          'started with ready-made channels and roles',
      entry('moved_in'): 'moved channels and roles in from an old server',
      entry('away_channel_unset', channel: 'room'):
          'stopped using Staff room as the away channel',
      entry('channel_created', details: {'name': 'Match 2', 'temporary': true}):
          'made the temporary channel Match 2',
      entry(
        'channel_updated',
        channel: 'room',
        details: change('max_people', 5, 8),
      ): 'changed how many people fit in Staff room from 5 to 8',
      entry(
        'channel_updated',
        channel: 'room',
        details: change('max_people', 5, null),
      ): 'took away the limit on how many people fit in Staff room',
      entry(
        'channel_updated',
        channel: 'room',
        details: change('max_people', null, 5),
      ): 'limited Staff room to 5 people',
      entry(
        'channel_deleted',
        by: null,
        byServer: true,
        details: {'name': 'Match 2'},
      ): 'deleted the temporary channel Match 2, because nobody was in it',
      entry('member_kicked', user: 'ann'): 'removed you from the server',
      entry('member_muted', user: 'tess', channel: 'room'):
          'muted Tess in Staff room',
      entry('member_moved_in', user: 'tess', channel: 'room'):
          'moved Tess into the call in Staff room',
      entry('message_deleted', user: 'tess', channel: 'gone'):
          'deleted a message by Tess in a deleted channel',
      entry('message_pinned', user: 'tess', channel: 'netcode'):
          'pinned a message by Tess in netcode',
      entry('channel_copied', channel: 'netcode'): 'saved a copy of netcode',
      entry('shelf_game_added', details: {'name': 'Factorio'}):
          'put Factorio on the game shelf',
      entry(
        'shelf_section_updated',
        details: {
          'game': 'Factorio',
          'title': 'How to join',
          ...change('roles', ['Lead'], null),
        },
      ): 'changed who can read How to join of Factorio on the game shelf',
      for (final (action, text) in [
        ('added', 'added the shared world The long winter to Factorio'),
        ('deleted', 'deleted the shared world The long winter of Factorio'),
      ])
        entry(
          'shelf_world_$action',
          details: {'game': 'Factorio', 'name': 'The long winter'},
        ): text,
      entry(
        'shelf_world_updated',
        details: {
          'game': 'Factorio',
          ...change('name', 'Winter', 'The long winter'),
        },
      ): 'renamed the shared world Winter of Factorio to The long winter',
      entry(
        'shelf_world_updated',
        details: {
          'game': 'Factorio',
          'name': 'The long winter',
          ...change('roles', ['Lead'], null),
        },
      ): 'changed who can see the shared world The long winter of Factorio',
      entry(
        'shelf_world_released',
        user: 'tess',
        details: {'game': 'Factorio', 'name': 'The long winter'},
      ): 'released the shared world The long winter of Factorio, which Tess had',
      entry(
        'shelf_save_made_newest',
        user: 'tess',
        details: {'game': 'Factorio', 'name': 'The long winter'},
      ): 'made a save by Tess the newest of the shared world The long winter of Factorio',
      entry('message_unpinned', user: 'tess', channel: 'netcode'):
          'unpinned a message by Tess in netcode',
      entry('decision_removed', user: 'tess', channel: 'netcode'):
          'took off a decision that Tess marked in netcode',
      entry('task_deleted', user: 'tess', channel: 'netcode'):
          'deleted a task that Tess made in netcode',
      entry(
        'report_closed',
        user: 'tess',
        channel: 'netcode',
        details: {'code': 'K7QM', 'outcome': 'acted'},
      ): 'closed report K7QM about Tess',
      entry(
        'report_hidden',
        user: 'tess',
        channel: 'netcode',
        details: {'code': 'K7QM'},
      ): 'hid the message in report K7QM, by Tess',
      entry(
        'role_given',
        user: 'tess',
        role: 'builder',
        details: {'name': 'Builder', 'invite_id': 'i'},
      ): 'gave Tess the role Builder, through an invite',
      entry(
        'role_withheld',
        by: null,
        user: 'tess',
        details: {'name': 'Lead', 'invite_id': 'i'},
      ): 'Tess joined without the role Lead, because whoever made the invite '
          'may no longer give it',
      entry(
        'role_updated',
        role: 'mod',
        details: change(
          'permissions',
          ['kick_members'],
          ['kick_members', 'brand_new'],
        ),
      ): 'changed the role Moderator: now allows: brand_new',
      entry(
        'server_updated',
        details: change('recording_allowed', true, false),
      ): 'changed whether people may record calls',
      entry('server_updated', details: change('link_previews', true, false)):
          'changed whether links have previews',
      entry('link_preview_removed', user: 'tess', channel: 'netcode'):
          'removed the preview of a link by Tess in netcode',
      entry(
        'role_updated',
        role: 'mod',
        details: change('color', null, '#00ff7f'),
      ): 'changed the role Moderator: gave it the color #00ff7f',
      entry(
        'role_updated',
        role: 'mod',
        details: change('color', '#00ff7f', null),
      ): 'changed the role Moderator: took its color away',
      entry(
        'role_updated',
        role: 'mod',
        details: change('hidden_in_list', false, true),
      ): 'changed the role Moderator: hid it in the people list',
      entry(
        'role_updated',
        role: 'mod',
        details: change('hidden_in_list', true, false),
      ): 'changed the role Moderator: showed it in the people list',
      entry(
        'channel_updated',
        channel: 'room',
        details: change('form_only', false, true),
      ): 'let only filled in forms start something new in Staff room',
      entry('form_created', channel: 'room', details: {'name': 'Loot'}):
          'made the form Loot in Staff room',
      entry(
        'form_updated',
        channel: 'room',
        details: change('name', 'Loot', 'Trade'),
      ): 'renamed the form Loot in Staff room to Trade',
      entry(
        'channel_updated',
        channel: 'room',
        details: change('follows_group', false, true),
      ): 'made Staff room follow its group',
      entry(
        'channel_updated',
        channel: 'room',
        details: {
          ...change('sound_mode', 'voice', 'music'),
          ...change('sound_kbps', 96, 192),
        },
      ): 'set the sound of Staff room to music and set the bitrate of Staff '
          'room to 192 kbps',
      entry(
        'channel_updated',
        channel: 'netcode',
        details: change('slow_mode_seconds', 0, 30),
      ): 'set slow mode in netcode to 30 seconds',
      entry(
        'channel_updated',
        channel: 'netcode',
        details: change('slow_mode_seconds', 30, 0),
      ): 'turned slow mode off in netcode',
      entry(
        'channel_updated',
        channel: 'room',
        details: {
          ...change('emoji', null, '🎮'),
          ...change('color', '#7fd4ff', null),
        },
      ): 'gave Staff room the emoji 🎮 and took the color of Staff room away',
      entry(
        'group_updated',
        group: 'staff',
        details: change('name', 'Crew', 'Staff'),
      ): 'renamed the group Crew to Staff',
      entry('badge_created', details: badge): 'made the badge 🧭 Lost again',
      entry('badge_updated', details: change('name', 'Lost', 'Lost again')):
          'renamed the badge Lost to Lost again',
      entry('badge_updated', details: change('emoji', '🧭', '🗺️')):
          'changed the emoji of a badge',
      entry('badge_deleted', details: badge): 'deleted the badge 🧭 Lost again',
      entry('badge_given', user: 'tess', details: badge):
          'gave Tess the badge 🧭 Lost again',
      entry('badge_taken', user: 'tess', details: badge):
          'took the badge 🧭 Lost again from Tess',
      entry('spacer_deleted', details: {'style': 'line', 'text': ''}):
          'deleted a line from the channel list',
      entry('spacer_updated', details: change('text', 'Games', 'Play')):
          'changed the heading Games to Play',
      entry(
        'spacer_updated',
        details: {
          'style': 'heading',
          'text': 'Games',
          ...change('moved', false, true),
        },
      ): 'moved the heading Games to another place in the channel list',
      entry('invite_created', role: 'builder', details: {'max_uses': 1}):
          'made an invite for 1 person that gives the role Builder',
      entry('invite_deleted', user: 'tess'): 'deleted an invite that Tess made',
      entry('board_cleared', user: 'tess', channel: 'room'):
          'cleared the whiteboard of Tess in Staff room',
      entry('theme_removed', user: 'tess'): 'took out a theme that Tess shared',
      entry('banner_turned_off', user: 'tess'): 'turned off the banner of Tess',
      entry('banner_allowed', user: 'tess'): 'allowed the banner of Tess again',
      entry('tournament_deleted', user: 'tess', channel: 'netcode'):
          'deleted a tournament by Tess in netcode',
      entry(
        'game_news_added',
        channel: 'netcode',
        details: {'app_id': 1, 'name': 'Rust', 'only_updates': true},
      ): 'chose Rust for game news in netcode',
      entry(
        'game_news_changed',
        channel: 'netcode',
        details: {
          'app_id': 1,
          ...change('name', 'Rust', 'Rust 2'),
          'moved': true,
        },
      ): 'changed the game news of Rust 2 in netcode',
      entry('game_news_changed', channel: 'netcode', details: {'app_id': 1}):
          'changed the news of a game in netcode',
      entry(
        'game_news_removed',
        channel: 'netcode',
        details: {'app_id': 1, 'name': 'Rust'},
      ): 'took Rust off the game news in netcode',
      entry('sound_pack_removed', user: 'tess'):
          'took out a sound pack that Tess shared',
      entry('member_joined', by: 'mako', user: 'tess'):
          'joined with an invite that Tess made',
      entry('member_joined'): 'joined with an invite',
      entry('member_left', user: 'mako'): 'left the server',
      entry(
        'message_deleted',
        user: 'gone',
        userNow: const LogPerson(
          id: 'gone',
          username: 'max',
          displayName: 'Max',
        ),
        channel: 'gone',
        placeName: 'old-room',
      ): 'deleted a message by Max in old-room',
      entry(
        'channel_updated',
        channel: 'room',
        details: change('reordered', false, true),
      ): 'moved Staff room in the channel list',
      entry(
        'group_updated',
        group: 'staff',
        details: change('reordered', false, true),
      ): 'moved the group Staff in the channel list',
      entry(
        'group_updated',
        group: 'staff',
        details: change('moved', false, true),
      ): 'moved the group Staff into another group or out of one',
      entry(
        'group_updated',
        group: 'staff',
        details: change('follows_parent', true, false),
      ): 'gave the group Staff its own settings',
      entry('spacer_updated', details: change('reordered', false, true)):
          'moved a spacer in the channel list',
      entry(
        'server_updated',
        details: {
          ...change('recording_allowed', true, false),
          ...change('max_viewers', 5, 25),
        },
      ): 'changed whether people may record calls and changed how many people '
          'outside a call can watch a shared screen',
      entry('files_cleared', details: {'files': 2, 'size': 184000000}):
          'cleared 2 files, 184 MB to save space',
      entry('files_brought_back', details: {'files': 1, 'size': 5000000}):
          'brought back 1 file, 5.0 MB',
      entry(
        'cleared_files_freed',
        by: null,
        details: {'files': 37, 'size': 1900000000},
      ): 'freed the space of 37 files, 1.9 GB that had been cleared, before the '
          '7 days were over',
      entry('from_a_newer_server'):
          'did something that this version of the app does not know',
    };
    for (final MapEntry(key: entry, value: text) in expected.entries) {
      expect(logText(it.session, entry), text);
    }
    final override = logText(
      it.session,
      entry(
        'override_changed',
        user: 'tess',
        channel: 'netcode',
        details: {
          'allow': {
            'from': ['speak', 'connect'],
            'to': ['connect'],
          },
          'deny': {
            'from': <String>[],
            'to': ['speak'],
          },
        },
      ),
    );
    expect(override, startsWith('changed what Tess can do in netcode. Denied'));
    expect(override, isNot(contains('no longer set')));
  });

  testDesktop('has words for every action that can be looked for', (
    tester,
  ) async {
    await it.open(tester);
    for (final action in logActions.keys) {
      // Entries of older or newer servers may hold no details.
      final text = logText(it.session, entry(action));
      expect(text, isNot(contains('does not know')), reason: action);
      expect(text, isNot(contains('null')), reason: action);
    }
  });

  testDesktop('says where a counter was changed or removed', (tester) async {
    await it.open(tester);
    expect(
      logText(it.session, entry('counter_changed', channel: 'netcode')),
      'changed the name or number of a counter in netcode',
    );
    expect(
      logText(it.session, entry('counter_removed', channel: 'netcode')),
      'removed a counter in netcode',
    );
  });

  testDesktop('copies of channels can be looked for by those who try them', (
    tester,
  ) async {
    // The menu only makes what fits in the window.
    await it.openSettings(tester, 'Log', size: const Size(1440, 3000));
    Future<void> expectCopies(Matcher there) async {
      await tapOn(tester, find.byType(DropdownButtonFormField<String?>));
      expect(find.text('Channels copied'), there);
      await tapOn(tester, find.text('Bans').last);
    }

    await expectCopies(findsNothing);
    it.settings
      ..isTestVersion = true
      ..triesLater = true;
    await tester.pumpAndSettle();
    await expectCopies(findsWidgets);
  });

  testDesktop('tells the server from an account that was deleted', (
    tester,
  ) async {
    await it.open(tester);
    String line(LogEntry entry) =>
        [?logActor(it.session, entry), logText(it.session, entry)].join(' ');
    final expected = {
      entry('member_banned', by: null, user: 'tess'):
          'Deleted account banned Tess',
      entry('member_banned', by: null, byServer: null, user: 'tess'):
          'Someone banned Tess',
      entry('timeout_ended', by: 'ann'):
          'You ended the timeout of a deleted account',
      entry('timeout_ended', byServer: null):
          'Mako ended the timeout of someone',
      // Whoever runs the server handed it over, before deleting an account.
      entry('owner_changed', by: null, byServer: true, user: 'tess'):
          'The server made Tess the owner',
      // Neither is known, so it may not have been their own.
      entry('invite_deleted', by: null): 'Deleted account deleted an invite',
    };
    for (final MapEntry(key: entry, value: text) in expected.entries) {
      expect(line(entry), text);
    }
    expect(
      line(
        entry(
          'role_withheld',
          by: null,
          byServer: true,
          details: {'name': 'Lead'},
        ),
      ),
      startsWith('A deleted account joined without the role Lead'),
    );
  });

  testDesktop('shows a deleted account in a muted colour', (tester) async {
    it.permissions.entries = [entry('member_banned', by: null, user: 'tess')];
    await it.openSettings(tester, 'Log');
    final line = find.textContaining('Deleted account banned Tess');
    final name = (tester.widget<Text>(line).textSpan! as TextSpan).children![0];
    expect(name.style!.color, tester.element(line).palette.muted);
  });

  testDesktop('shows older entries, and says what is left out', (tester) async {
    it.permissions.entries = [
      for (var i = 3; i > 0; i--)
        entry(
          'member_banned',
          id: '$i',
          user: 'tess',
          details: {'reason': 'Reason $i'},
        ),
    ];
    await it.openSettings(tester, 'Log');
    expect(find.textContaining('Reason: Reason 3'), findsOneWidget);
    expect(find.textContaining('Reason: Reason 1'), findsNothing);
    expect(
      find.textContaining("channels you can't see are not listed"),
      findsOneWidget,
    );
    await tapOn(tester, find.text('Show older'));
    expect(it.api.log.last, 'log 2 null null null');
    expect(find.textContaining('Reason: Reason 1'), findsOneWidget);
    expect(find.text('Show older'), findsNothing);
  });

  testDesktop('filters by what, by whom and about whom', (tester) async {
    await it.openSettings(tester, 'Log');
    expect(find.text('Nothing in the last 90 days.'), findsOneWidget);
    await tapOn(tester, find.byType(DropdownButtonFormField<String?>));
    await tapOn(tester, find.text('Bans').last);
    await tapOn(tester, find.text('Anyone').first);
    await tapOn(tester, find.text('Mako').last);
    await tapOn(tester, find.text('Anyone'));
    await tapOn(tester, find.text('Tess').last);
    expect(it.api.log.last, 'log null member_banned mako tess');
    await tapOn(tester, find.byTooltip('Who did it: Anyone'));
    expect(it.api.log.last, 'log null member_banned null tess');
  });

  /// What the details of [entry] say, by label.
  Future<Map<String, String>> details(
    WidgetTester tester,
    LogEntry entry,
  ) async {
    await it.open(tester);
    final context = tester.element(find.byType(Scaffold).first);
    return {
      for (final (label, value) in logDetails(context, it.session, entry))
        label: value,
    };
  }

  testDesktop('streamer mode hides the address of Seerr', (tester) async {
    final changed = entry(
      'server_updated',
      details: {
        'seerr_address': {'from': null, 'to': 'https://a.example'},
      },
    );
    const label = 'Address of Seerr, for films and series';
    var found = await details(tester, changed);
    expect(found['$label, before'], 'None');
    expect(found['$label, now'], 'https://a.example');
    StreamerMode.setUse(it.settings, StreamerModeUse.always);
    await tester.pumpAndSettle();
    final context = tester.element(find.byType(Scaffold).first);
    found = {
      for (final (label, value) in logDetails(context, it.session, changed))
        label: value,
    };
    expect(found['$label, now'], 'Hidden by streamer mode');
  });

  testDesktop('the details say who, when and what it was before', (
    tester,
  ) async {
    final found = await details(
      tester,
      entry(
        'channel_updated',
        by: 'gone',
        actorNow: const LogPerson(
          id: 'gone',
          username: 'max',
          displayName: 'Max',
        ),
        channel: 'room',
        placeName: 'Lounge',
        details: {
          'topic': {'from': '', 'to': 'Chess'},
          'moved': {'from': false, 'to': true},
        },
      ),
    );
    expect(found['When'], startsWith('Friday, January 2, 2026, 09:30:00 (UTC'));
    expect(found['Who did it'], 'Max (@max)');
    expect(found['Channel'], 'Lounge (now called Staff room)');
    expect(found['Topic, before'], 'None');
    expect(found['Topic, now'], 'Chess');
    expect(found['Moved to another group'], 'Yes');
    expect(found['Entry'], 'e');
  });

  testDesktop('the details say which worlds went with a game', (tester) async {
    final found = await details(
      tester,
      entry(
        'shelf_game_deleted',
        details: {
          'name': 'Factorio',
          'worlds': ['Winter', 'Lab'],
        },
      ),
    );
    expect(found['Shared worlds deleted with it'], 'Winter, Lab');
  });

  testDesktop('the details say what someone lost', (tester) async {
    final found = await details(
      tester,
      entry(
        'member_kicked',
        user: 'tess',
        details: {
          'joined_at': '2026-01-01T00:00:00Z',
          'roles': ['Lead', 'Builder'],
          'invites_deleted': 2,
        },
      ),
    );
    expect(found['To whom'], 'Tess (@tess)');
    expect(found['Roles they had'], 'Lead, Builder');
    expect(found['Their invites deleted'], '2');
    expect(found['Joined on'], contains('2026'));
  });

  testDesktop('the details say which permissions changed', (tester) async {
    final found = await details(
      tester,
      entry(
        'role_updated',
        role: 'mod',
        details: {
          'permissions': {
            'from': ['kick_members', 'connect'],
            'to': ['connect', 'ban_members', 'brand_new'],
          },
        },
      ),
    );
    expect(found['Allows, added'], 'Ban people and undo bans; brand_new');
    expect(found['Allows, taken away'], 'Remove people');
  });

  testDesktop('shows details that only a newer server knows', (tester) async {
    final found = await details(
      tester,
      entry(
        'server_updated',
        details: {
          'brand_new': 5,
          'screen_limits': {
            'from': {'max_height': null, 'max_fps': null, 'max_kbps': null},
            'to': {'max_height': 1080, 'max_fps': 30, 'max_kbps': null},
          },
        },
      ),
    );
    expect(found['Brand new'], '5');
    expect(
      found['Limits for shared screens, now'],
      'height: 1080, frames per second: 30, kbps: no limit',
    );
  });

  Future<void> opensAndCloses(WidgetTester tester, Size size) async {
    it.permissions.entries = [
      entry(
        'message_deleted',
        user: 'tess',
        channel: 'netcode',
        details: {'files': 3, 'message_id': 'm1'},
      ),
    ];
    await it.openSettings(tester, 'Log', size: size);
    expect(find.textContaining('Files: 3'), findsNothing);
    await tapOn(tester, find.byTooltip('Show details'));
    expect(find.textContaining('Files: 3'), findsOneWidget);
    expect(find.textContaining('Message: m1'), findsOneWidget);
    await tapOn(tester, find.byTooltip('Hide details'));
    expect(find.textContaining('Files: 3'), findsNothing);
    expect(tester.takeException(), isNull);
  }

  testDesktop(
    'opens and closes the details',
    (tester) => opensAndCloses(tester, desktop),
  );
  testWidgets(
    'opens and closes the details on a phone',
    (tester) => opensAndCloses(tester, phone),
  );

  testDesktop('filters by where and when', (tester) async {
    await it.openSettings(tester, 'Log');
    await tapOn(tester, find.text('Anywhere'));
    await tapOn(tester, find.text('netcode').last);
    expect(it.permissions.logPlace, 'netcode');
    await tapOn(tester, find.text('The last 90 days'));
    await tapOn(tester, find.text('The last 7 days').last);
    final ago = DateTime.now().difference(it.permissions.logSince!);
    expect(ago.inHours, inInclusiveRange(24 * 7 - 1, 24 * 7 + 1));
    expect(find.text('Nothing found.'), findsOneWidget);
  });
}
