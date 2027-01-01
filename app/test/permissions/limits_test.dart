import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/permissions/limits.dart';
import 'package:null9/permissions/log_details.dart';
import 'package:null9/permissions/log_text.dart';
import 'package:null9/permissions/models.dart';
import 'package:null9/permissions/names.dart';
import 'package:null9/permissions/parts.dart';

import 'open_app.dart';

const _held = {
  'view_channel',
  'manage_roles',
  'give_roles',
  'time_out_members',
  'ban_members',
  'view_bans',
  'create_invites',
  'attach_files',
  'share_screen',
  'explain_access',
  'change_channel_permissions',
  'view_log',
};
const _timeouts = 'Give and end timeouts';
const _notSet = "Not set, so the server's limit counts";

void main() {
  late OpenApp it;
  setUp(() => it = OpenApp());

  /// Ann owns the server, unless [mine] gives her limits. Then she has a role above the
  /// builders.
  void serve({
    Map<String, int>? mine = const {},
    Map<String, int> builders = const {},
    Set<String> allowed = const {},
  }) {
    final isOwner = mine == null || mine.isEmpty;
    it.api
      ..serverList = [
        serverWith(
          ownerId: isOwner ? 'ann' : 'mako',
          held: _held,
          hasParts: true,
          limits: mine,
          roles: [
            for (final role in roles)
              role.id == 'builder'
                  ? Role(
                      id: role.id,
                      name: role.name,
                      position: role.position,
                      permissions: allowed,
                      limits: builders,
                    )
                  : role,
          ],
        ),
      ]
      ..memberList = [
        for (final person in people)
          person.id == 'ann'
              ? const Member(
                  id: 'ann',
                  username: 'ann',
                  displayName: 'Ann',
                  roleIds: {'lead'},
                )
              : person,
      ];
  }

  Finder row(String title) => find.widgetWithText(PermissionRow, title);
  Finder menu(String title) => find.descendant(
    of: find.ancestor(
      of: find.text(title),
      matching: find.byType(InputDecorator),
    ),
    matching: find.byType(DropdownButton<int?>),
  );

  Future<void> openRole(WidgetTester tester) async {
    await it.openSettings(tester, 'Roles');
    await tapOn(tester, find.widgetWithText(PickRow, 'Builder'));
  }

  Future<void> openRow(WidgetTester tester, String title) =>
      tapOn(tester, find.text(title));

  test('every limit goes with a permission that has a row', () {
    for (final limit in RoleLimit.values) {
      expect(knownPermissions, contains(limit.permission));
      expect(limit.choices, orderedEquals([...limit.choices]..sort()));
      expect(limit.choices.first, greaterThanOrEqualTo(limit.lowest));
      expect(limit.choices.last, lessThanOrEqualTo(limit.highest));
      expect(RoleLimit.named(limit.id), limit);
    }
  });

  test('someone with a limit chooses from what is not above it', () {
    const usual = [1, 5, 25];
    expect(choicesUpTo(usual, null), usual);
    expect(choicesUpTo(usual, 5), [1, 5]);
    expect(choicesUpTo(usual, 7), [1, 5, 7]);
    expect(choicesUpTo(const [24, 48], 2), [2]);
    expect(choicesUpTo(usual, 100), usual);
    expect(closestTo(10, usual), 5);
    expect(closestTo(0, usual), 1);
  });

  test('a share keeps to the lower limit of the server and the person', () {
    final server = serverWith(
      screenLimits: const ScreenLimits(maxHeight: 1080, maxFps: 60),
      limits: const {'share_height': 720, 'share_fps': 120, 'share_kbps': 900},
    );
    expect(
      server.myScreenLimits,
      const ScreenLimits(maxHeight: 720, maxFps: 60, maxKbps: 900),
    );
    // Changing what the person may do in the app's own words keeps them.
    expect(server.inParts.limits, server.limits);
    expect(serverWith().myScreenLimits, const ScreenLimits());
  });

  testDesktop('a role says its limits, and saves the one that changes', (
    tester,
  ) async {
    serve(
      builders: {'timeout_minutes': 60, 'file_bytes': 10000000, 'newer': 3},
      allowed: {'time_out_members'},
    );
    await openRole(tester);
    expect(
      find.descendant(
        of: row(_timeouts),
        matching: find.textContaining('1 hour at most'),
      ),
      findsOne,
    );
    expect(find.textContaining('10 MB for each file'), findsOne);
    expect(isEnabled(tester, 'Save'), isFalse);

    await openRow(tester, _timeouts);
    await tapOn(tester, menu('Longest timeout'));
    await tapOn(tester, find.text('1 day').last);
    await tapOn(tester, button('Save'));
    expect(
      it.api.log,
      contains(
        'change role builder, limits {timeout_minutes: 1440}, '
        'were {timeout_minutes: 60}',
      ),
    );
  });

  testDesktop('a limit can be typed, and taken away', (tester) async {
    serve(builders: {'timeout_minutes': 60}, allowed: {'time_out_members'});
    await openRole(tester);
    await openRow(tester, _timeouts);
    await tapOn(tester, menu('Longest timeout'));
    await tapOn(tester, find.text('Other…').last);
    await tester.enterText(field('Number'), '50000');
    await tapOn(tester, button('Use it'));
    expect(find.text('Type a number from 1 minute to 28 days.'), findsOne);
    await tester.enterText(field('Number'), '45');
    await tapOn(tester, button('Use it'));
    expect(find.text('45 minutes'), findsOne);

    await tapOn(tester, menu('Longest timeout'));
    await tapOn(tester, find.text(_notSet).last);
    await tapOn(tester, button('Save'));
    expect(
      it.api.log,
      contains(
        'change role builder, limits {timeout_minutes: null}, '
        'were {timeout_minutes: 60}',
      ),
    );
  });

  testDesktop('nobody can choose more than their own limit', (tester) async {
    serve(mine: {'timeout_minutes': 60}, builders: {'timeout_minutes': 30});
    await openRole(tester);
    await openRow(tester, _timeouts);
    expect(find.textContaining('Your own limit is 1 hour.'), findsOne);
    expect(
      find.textContaining('This role does not allow it by itself.'),
      findsOne,
    );
    final items = tester
        .widget<DropdownButton<int?>>(menu('Longest timeout'))
        .items!;
    bool mayPick(int? value) =>
        items.singleWhere((item) => item.value == value).enabled;
    expect(mayPick(60), isTrue);
    expect(mayPick(6 * 60), isFalse);
    expect(mayPick(null), isFalse);
    expect(mayPick(30), isTrue);
  });

  testDesktop('allowing something also gives it the own limit', (tester) async {
    serve(mine: {'timeout_minutes': 60});
    await openRole(tester);
    await tapOn(
      tester,
      find.descendant(of: row(_timeouts), matching: find.byType(Checkbox)),
    );
    expect(
      find.descendant(
        of: row(_timeouts),
        matching: find.textContaining('1 hour at most'),
      ),
      findsOne,
    );
    await tapOn(tester, button('Save'));
    expect(
      it.api.log,
      contains(
        'change role builder, may time_out_members, was , '
        'limits {timeout_minutes: 60}, were {timeout_minutes: null}',
      ),
    );
  });

  testDesktop('an older server shows no limits', (tester) async {
    serve(mine: null);
    await openRole(tester);
    await tapOn(tester, find.text(_timeouts));
    expect(find.text('Longest timeout'), findsNothing);
  });

  testDesktop('the limits of a share say who applies them', (tester) async {
    serve(allowed: {'share_screen'});
    await openRole(tester);
    await openRow(tester, 'Share a screen');
    await openRow(tester, 'Share in the call');
    for (final title in [
      'Largest picture',
      'Most frames per second',
      'Fastest for each shared screen',
    ]) {
      expect(find.text(title), findsOne);
    }
    expect(
      find.textContaining(
        "Each app applies this by itself, because the server can't look inside "
        'encrypted video.',
      ),
      findsOne,
    );
  });

  testDesktop('limits come along when a role is copied', (tester) async {
    serve(builders: {'ban_minutes': 60});
    await it.openSettings(tester, 'Roles');
    await tapOn(tester, find.widgetWithText(PickRow, 'Moderator'));
    await tapOn(tester, button('Copy from…'));
    await tapOn(tester, find.byType(DropdownButtonFormField<Role>));
    await tapOn(tester, find.text('Builder').last);
    expect(
      find.textContaining('Longest ban: 1 hour', findRichText: true),
      findsOne,
    );
    await tapOn(tester, button('Copy into Moderator'));
    await tapOn(tester, button('Save'));
    expect(
      it.api.log.where((line) => line.contains('limits {ban_minutes: 60}')),
      hasLength(1),
    );
  });

  Future<void> choose(WidgetTester tester, String action) async {
    await it.openSettings(tester, 'People');
    await tapOn(tester, find.byTooltip('Options for Tess'));
    await tapOn(tester, find.text(action).last);
  }

  testDesktop('a timeout offers only what is possible', (tester) async {
    serve(mine: {'timeout_minutes': 7});
    await choose(tester, 'Time out');
    expect(find.text('Your roles allow 7 minutes at most.'), findsOne);
    // The usual 10 minutes are too long.
    await tapOn(tester, button('Time out'));
    expect(it.api.log, contains('time out tess for 7: '));
  });

  testDesktop('a ban is for good, or ends', (tester) async {
    serve();
    await choose(tester, 'Ban from nullHybrid');
    expect(find.text('For good'), findsOne);
    await tapOn(tester, find.text('For good'));
    await tapOn(tester, find.text('3 days').last);
    expect(find.textContaining('until the ban ends, or someone'), findsOne);
    await tapOn(tester, button('Ban'));
    expect(it.api.log, contains('ban tess for 4320: '));
  });

  testDesktop('nobody with a limit bans for good', (tester) async {
    serve(mine: {'ban_minutes': 1440});
    await choose(tester, 'Ban from nullHybrid');
    expect(find.text('For good'), findsNothing);
    expect(find.text('Your roles allow 1 day at most.'), findsOne);
    await tapOn(tester, button('Ban'));
    expect(it.api.log, contains('ban tess for 1440: '));
  });

  testDesktop('a ban on an older server has no end', (tester) async {
    serve(mine: null);
    await choose(tester, 'Ban from nullHybrid');
    expect(find.text('For how long'), findsNothing);
    await tapOn(tester, button('Ban'));
    expect(it.api.log, contains('ban tess: '));
  });

  testDesktop('the bans say when they end', (tester) async {
    serve();
    it.permissions.banned = [
      Ban(
        userId: 'zed',
        username: 'zed',
        createdAt: DateTime(2026, 1, 2, 3, 4),
        until: DateTime(2099, 1, 2, 3, 4),
      ),
    ];
    await it.openSettings(tester, 'People');
    expect(find.textContaining('Ends Jan 2, 2099'), findsOne);
  });

  testDesktop('an invite keeps to the limits', (tester) async {
    serve(mine: {'invite_uses': 1, 'invite_hours': 48});
    await it.openSettings(tester, 'Invites');
    expect(find.text('Your roles allow 1 person at most'), findsOne);
    expect(find.text('Your roles allow 2 days at most'), findsOne);
    await tapOn(tester, button('Make invite'));
    expect(it.api.log, contains('invite to s1 for 1, 48 hours'));
  });

  testDesktop('"why" and the preview say the limits', (tester) async {
    serve();
    it.permissions
      ..whyAnswer = const Reasons(
        [],
        limits: [
          LimitReason(limit: 'timeout_minutes', most: 60, roleIds: ['builder']),
          LimitReason(limit: 'ban_minutes'),
          LimitReason(limit: 'from_a_newer_server', most: 1),
        ],
      )
      ..seen = const Preview(limits: {'timeout_minutes': 60});
    await it.openSettings(tester, 'Channel permissions');
    await tapOn(tester, button('Why can they do this?'));
    await tapOn(tester, find.text('Choose a person'));
    await tapOn(tester, find.widgetWithText(PickRow, 'Tess'));
    expect(find.text('1 hour, from the role Builder'), findsOne);
    expect(
      find.descendant(
        of: row('Longest ban'),
        matching: find.text("The server's limit"),
      ),
      findsOne,
    );
    await tapOn(tester, find.text('See the channel list as Tess'));
    expect(find.text('Longest timeout: 1 hour'), findsOne);
  });

  testDesktop('the log says what changed', (tester) async {
    serve();
    await it.open(tester);
    LogEntry entry(String action, Json details) => LogEntry.fromJson({
      'id': 'e',
      'created_at': '2026-01-02T03:04:05Z',
      'action': action,
      'actor_id': 'ann',
      'user_id': action == 'member_banned' ? 'tess' : null,
      'role_id': action == 'role_updated' ? 'builder' : null,
      'details': details,
    });
    final changed = entry('role_updated', {
      'limits': {
        'from': {'timeout_minutes': 60, 'ban_minutes': 60},
        'to': {'timeout_minutes': 120, 'newer': 3},
      },
    });
    final text = logText(it.session, changed);
    expect(text, contains('set a limit: Longest timeout: 2 hours'));
    expect(text, contains('set a limit: newer: 3'));
    expect(text, contains('took away the limit: Longest ban'));
    expect(
      logText(it.session, entry('member_banned', {'minutes': 1440})),
      contains('banned Tess for 1 day'),
    );
    final context = tester.element(find.byType(Scaffold).first);
    expect(
      logDetails(context, it.session, changed),
      contains((
        'Limits, before',
        'Longest timeout: 1 hour; Longest ban: 1 hour',
      )),
    );
  });
}
