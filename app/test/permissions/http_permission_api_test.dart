import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/permissions/http_permission_api.dart';
import 'package:null9/permissions/models.dart';
import 'package:null9/permissions/protection.dart';

void main() {
  late List<(String, String, Json?, Map<String, String>?)> requests;
  Object? answer;
  late HttpPermissionApi api;

  setUp(() {
    requests = [];
    answer = null;
    api = HttpPermissionApi((method, path, {body, query}) async {
      requests.add((method, path, body, query));
      return answer;
    });
  });

  const effect = {
    'channels': ['c1'],
    'unchanged_channels': ['c2'],
    'people': [
      {
        'user_id': 'u1',
        'gained': <String>[],
        'lost': ['speak'],
      },
    ],
    'more_people': false,
    'check': 'abc',
  };
  const change = PermissionOverride(
    Subject.person('u1'),
    allow: {'speak'},
    deny: {'connect'},
  );
  const body = {
    'allow': ['speak'],
    'deny': ['connect'],
    'knows_parts': true,
  };

  test('tries an override, then saves exactly what was shown', () async {
    answer = effect;
    const place = Place.channel('c1');
    final result = await api.tryOverride('s1', place, change);
    expect(result.people.single.lost, {'speak'});
    expect(result.unchangedChannels, ['c2']);
    answer = null;
    await api.saveOverride('s1', place, change, check: result.check);
    const path = '/channels/c1/overrides/members/u1';
    for (final (method, sentTo, sent, _) in requests) {
      expect((method, sentTo), ('PUT', path));
      expect(sent, body);
    }
    expect(requests.map((request) => request.$4), [
      {'dry_run': 'true'},
      {'expect': 'abc'},
    ]);
  });

  test('tries a copy, then saves exactly what was shown', () async {
    answer = effect;
    const place = Place.group('g1');
    const from = Place.channel('c2');
    final result = await api.tryCopy('s1', place, from: from, withPeople: true);
    answer = null;
    await api.saveCopy(
      's1',
      place,
      from: from,
      withPeople: true,
      check: result.check,
    );
    for (final (method, sentTo, sent, _) in requests) {
      expect(
        (method, sentTo),
        ('POST', '/servers/s1/groups/g1/overrides/copy'),
      );
      expect(sent, {'channel_id': 'c2', 'people': true});
    }
    expect(requests.map((request) => request.$4), [
      {'dry_run': 'true'},
      {'expect': 'abc'},
    ]);
  });

  test('asks for part of the log, and names the people in it', () async {
    answer = {
      'entries': [
        {
          'id': 'e1',
          'created_at': '2026-01-02T03:04:05Z',
          'actor_id': 'u1',
          'by_server': false,
          'action': 'member_banned',
          'user_id': 'u2',
          'role_id': null,
          'channel_id': 'c1',
          'group_id': null,
          'role_name': null,
          'place_name': 'general',
          'details': <String, Object?>{},
        },
      ],
      'has_more': false,
      'people': [
        {'id': 'u2', 'username': 'max', 'display_name': 'Max'},
      ],
    };
    final page = await api.log('s1', placeId: 'c1', since: DateTime.utc(2026));
    expect(requests.single.$4, {
      'place_id': 'c1',
      'since': '2026-01-01T00:00:00.000Z',
    });
    final found = page.entries.single;
    expect((found.placeName, found.user?.username), ('general', 'max'));
    expect(found.actor, isNull);
    expect(page.canFilterByPlaceAndTime, isTrue);
  });

  test('reads the log of an older server', () async {
    answer = {'entries': <Object>[], 'has_more': false};
    expect((await api.log('s1')).canFilterByPlaceAndTime, isFalse);
  });

  test('says what a role allowed before it was changed', () async {
    await api.updateRole(
      's1',
      'r1',
      permissions: {'speak'},
      expected: {'speak', 'connect'},
    );
    expect(requests.single.$3, {
      'permissions': ['speak'],
      'knows_parts': true,
      'expected_permissions': ['speak', 'connect'],
    });
  });

  test('sends only the limits to change, and what they were', () async {
    await api.updateRole(
      's1',
      'r1',
      limits: {'ban_minutes': 60, 'share_fps': null},
      expectedLimits: {'ban_minutes': null, 'share_fps': 30},
    );
    await api.createRole('s1', name: 'new', limits: {'invite_uses': 5});
    await api.ban('s1', 'u1', minutes: 60);
    await api.ban('s1', 'u1');
    expect(requests.map((request) => request.$3), [
      {
        'limits': {'ban_minutes': 60, 'share_fps': null},
        'expected_limits': {'ban_minutes': null, 'share_fps': 30},
      },
      {
        'name': 'new',
        'permissions': <String>[],
        'limits': {'invite_uses': 5},
        'knows_parts': true,
      },
      {'reason': '', 'minutes': 60},
      {'reason': ''},
    ]);
  });

  test(
    'sends always and never with what they were, and tries them first',
    () async {
      await api.updateRole(
        's1',
        'r1',
        always: {'speak'},
        never: {},
        expectedAlways: {},
        expectedNever: {'speak'},
      );
      expect(requests.single.$3, {
        'always': ['speak'],
        'never': <String>[],
        'expected_always': <String>[],
        'expected_never': ['speak'],
      });
      answer = {
        'opened_channels': ['c1'],
        'people': [
          {
            'user_id': 'u1',
            'gained': ['view_channel'],
            'lost': <String>[],
          },
        ],
        'more_people': true,
      };
      final effect = await api.tryRole(
        's1',
        'r1',
        const RoleRules(
          permissions: {'speak'},
          always: {'speak'},
          never: {'poke'},
        ),
      );
      expect(requests.last.$3, {
        'permissions': ['speak'],
        'always': ['speak'],
        'never': ['poke'],
        'knows_parts': true,
      });
      expect(effect.openedChannels, ['c1']);
      expect(effect.people.single.gained, {'view_channel'});
      expect(effect.hasMorePeople, isTrue);
    },
  );

  test('says who may act on a role and give it, and what was there', () async {
    await api.updateRole(
      's1',
      'r1',
      ownOnly: {'speak'},
      expectedOwnOnly: {},
      givers: {'r2'},
      expectedGivers: {'r3'},
      protection: {Act.timeOut: {}, Act.mute: null},
      expectedProtection: {
        Act.timeOut: null,
        Act.mute: {'r2'},
      },
    );
    expect(requests.single.$3, {
      'own_only': ['speak'],
      'expected_own_only': <String>[],
      'givers': ['r2'],
      'expected_givers': ['r3'],
      'protection': {'time_out': <String>[], 'mute': null},
      'expected_protection': {
        'time_out': null,
        'mute': ['r2'],
      },
    });
    answer = {
      'opened_channels': <String>[],
      'people': <Object>[],
      'more_people': false,
      'handed_out': ['speak'],
      'handed_out_by': ['r2'],
      'protection': {
        'time_out': {
          'stopped': ['u1'],
          'allowed': <String>[],
        },
        'mute': {
          'stopped': <String>[],
          'allowed': ['u1'],
        },
        'from_a_newer_server': {
          'stopped': ['u1'],
        },
      },
    };
    final effect = await api.tryRole(
      's1',
      'r1',
      const RoleRules(givers: {'r2'}, protection: {Act.timeOut: {}}),
    );
    expect(requests.last.$3, {
      'permissions': <String>[],
      'always': <String>[],
      'never': <String>[],
      'givers': ['r2'],
      'protection': {'time_out': <String>[]},
      'knows_parts': true,
    });
    expect(effect.handedOut, {'speak'});
    expect(effect.handedOutBy, ['r2']);
    expect(effect.stopped, {
      Act.timeOut: ['u1'],
    });
  });

  test('tells taking the color of a role away from keeping it', () async {
    await api.updateRole('s1', 'r1', name: 'new');
    await api.updateRole('s1', 'r1', color: (to: const Color(0xFF00FF7F)));
    await api.updateRole('s1', 'r1', color: (to: null));
    await api.updateRole('s1', 'r1', isHiddenInList: false);
    expect(requests.map((request) => request.$3), [
      {'name': 'new'},
      {'color': '#00ff7f'},
      {'color': null},
      {'hidden_in_list': false},
    ]);
  });

  test('names the group and role of an override', () async {
    await api.saveOverride(
      's1',
      const Place.group('g1'),
      const PermissionOverride(Subject.role('r1')),
      check: 'abc',
    );
    expect(requests.single.$2, '/servers/s1/groups/g1/overrides/r1');
  });

  test('tells moving out of a group from not moving', () async {
    await api.saveChannel('c1', const ChannelChange(name: 'new'));
    await api.saveChannel('c1', const ChannelChange.move(null), check: 'abc');
    expect(requests[0].$3, {'name': 'new'});
    expect(requests[0].$4, isEmpty);
    expect(requests[1].$3, {'group_id': null});
    expect(requests[1].$4, {'expect': 'abc'});
  });

  test('puts a channel or group after another one, or first', () async {
    await api.saveChannel('c1', const ChannelChange(after: (id: 'c2')));
    await api.saveChannel(
      'c1',
      const ChannelChange.move('g1', after: (id: null)),
    );
    await api.saveGroup('s1', 'g1', const GroupChange(after: (id: null)));
    expect(requests[0].$3, {'after': 'c2'});
    expect(requests[1].$3, {'group_id': 'g1', 'after': null});
    expect(requests[2].$2, '/servers/s1/groups/g1');
    expect(requests[2].$3, {'after': null});
  });

  test('makes, changes and deletes spacers', () async {
    await api.createSpacer(
      's1',
      const SpacerChange(
        style: SpacerStyle.line,
        kind: ChannelKind.text,
        after: (id: null),
      ),
    );
    await api.saveSpacer('s1', 'x', const SpacerChange(group: (id: null)));
    await api.deleteSpacer('s1', 'x');
    expect(requests[0].$2, '/servers/s1/spacers');
    expect(requests[0].$3, {'style': 'line', 'kind': 'text', 'after': null});
    expect(requests[1].$2, '/servers/s1/spacers/x');
    expect(requests[1].$3, {'group_id': null});
    expect(
      (requests[2].$1, requests[2].$2),
      ('DELETE', '/servers/s1/spacers/x'),
    );
  });

  test('reads overrides, reasons and previews', () async {
    answer = [
      {
        'role_id': 'r1',
        'allow': ['speak'],
        'deny': <String>[],
      },
      {'user_id': 'u1', 'allow': <String>[], 'deny': <String>[]},
    ];
    final overrides = await api.overrides('s1', const Place.channel('c1'));
    expect(overrides.map((entry) => entry.subject), const [
      Subject.role('r1'),
      Subject.person('u1'),
    ]);

    answer = {
      'group_id': null,
      'permissions': [
        {
          'permission': 'speak',
          'allowed': true,
          'decided_by': 'roles',
          'role_ids': ['r1'],
        },
      ],
    };
    final reasons = await api.reasons('c1', 'u1');
    expect(reasons.all.single.roleIds, ['r1']);

    answer = {
      'permissions': <String>[],
      'channels': [
        {
          'id': 'c1',
          'permissions': ['view_channel'],
        },
      ],
    };
    final preview = await api.preview('s1', const Subject.role('r1'));
    expect(preview.channels, {
      'c1': {'view_channel'},
    });
    expect(requests.last.$4, {'role_id': 'r1'});
    await api.preview(
      's1',
      const Subject.role('r1'),
      heldIn: const Place.group('g1'),
    );
    expect(requests.last.$4, {'role_id': 'r1', 'group_id': 'g1'});
  });

  test('gives and takes roles in one place, after trying it', () async {
    answer = [
      {'channel_id': 'c1', 'user_id': 'u1', 'role_id': 'r1'},
      {'group_id': 'g1', 'user_id': 'u1', 'role_id': 'r1'},
    ];
    final held = await api.placeRoles('s1');
    const inChannel = PlaceRole(
      Place.channel('c1'),
      userId: 'u1',
      roleId: 'r1',
    );
    const inGroup = PlaceRole(Place.group('g1'), userId: 'u1', roleId: 'r1');
    expect(held, const [inChannel, inGroup]);
    answer = {
      'opened_channels': <String>[],
      'people': [
        {
          'user_id': 'u1',
          'gained': ['speak'],
          'lost': <String>[],
        },
      ],
      'more_people': false,
    };
    final effect = await api.tryPlaceRole('s1', inChannel, isGiven: true);
    expect(effect.people.single.gained, {'speak'});
    answer = null;
    await api.setPlaceRole('s1', inChannel, isGiven: true);
    await api.setPlaceRole('s1', inGroup, isGiven: false);
    expect(requests, const [
      ('GET', '/servers/s1/place-roles', null, null),
      ('PUT', '/channels/c1/members/u1/roles/r1', null, {'dry_run': 'true'}),
      ('PUT', '/channels/c1/members/u1/roles/r1', null, null),
      ('DELETE', '/servers/s1/groups/g1/members/u1/roles/r1', null, null),
    ]);
  });

  test('moderates a call', () async {
    answer = [
      {'user_id': 'u1', 'kind': 'muted', 'set_by': 'u2', 'created_at': 'x'},
      {'user_id': 'u1', 'kind': 'removed', 'set_by': null, 'created_at': 'x'},
    ];
    final limits = await api.callLimits('c1');
    expect(limits.map((limit) => limit.isTakenOut), [false, true]);

    await api.setMutedInCall('c1', 'u1', isMuted: true);
    expect(requests.last.$1, 'PUT');
    expect(requests.last.$2, '/channels/c1/call/members/u1/mute');
    for (final (isStopped, method) in [(true, 'PUT'), (false, 'DELETE')]) {
      await api.setCameraStopped('c1', 'u1', isStopped: isStopped);
      expect(requests.last.$1, method);
      expect(requests.last.$2, '/channels/c1/call/members/u1/camera-stop');
    }
    await api.setTakenOut('c1', 'u1', isTakenOut: false);
    expect(requests.last.$1, 'DELETE');
    expect(requests.last.$2, '/channels/c1/call/members/u1/removal');
    await api.moveToCall('c1', 'u1', toChannelId: 'c2');
    expect(requests.last.$2, '/channels/c1/call/members/u1/move');
    expect(requests.last.$3, {'channel_id': 'c2'});
  });

  test('changes only what is given of a server', () async {
    await api.updateServer('s1', name: 'New');
    await api.updateServer('s1', screenLimits: const ScreenLimits(maxFps: 30));
    await api.updateServer('s1', isRecordingAllowed: false);
    await api.updateServer(
      's1',
      away: (const Away(channelId: 'c1', minutes: 20),),
    );
    await api.updateServer('s1', away: (null,));
    await api.updateServer('s1', maxViewers: 0);
    await api.updateServer('s1', hasLinkPreviews: false);
    await api.updateServer('s1', seerrAddress: ('https://a.example',));
    await api.updateServer('s1', seerrAddress: (null,));
    expect(requests.map((one) => (one.$1, one.$2)).toSet(), {
      ('PATCH', '/servers/s1'),
    });
    expect(requests.map((one) => one.$3), [
      {'name': 'New'},
      {
        'screen_limits': {'max_height': null, 'max_fps': 30, 'max_kbps': null},
      },
      {'recording_allowed': false},
      {
        'away': {'channel_id': 'c1', 'minutes': 20},
      },
      {'away': null},
      {'max_viewers': 0},
      {'link_previews': false},
      {'seerr_address': 'https://a.example'},
      {'seerr_address': null},
    ]);
  });

  test('takes an answer that it cannot read for another kind of server', () {
    answer = {'people': 'none'};
    expect(
      api.tryChannel('c1', const ChannelChange(name: 'new')),
      throwsA(
        isA<ApiException>().having(
          (error) => error.problem,
          'problem',
          ApiProblem.notNull9,
        ),
      ),
    );
  });

  test('starts, changes and ends a lockdown, and asks who joined', () async {
    await api.startLockdown('s1', minutes: 60, isReadOnly: true);
    await api.changeLockdown('s1', isReadOnly: false);
    await api.endLockdown('s1');
    const path = '/servers/s1/lockdown';
    expect(
      [for (final (method, to, body, _) in requests) (method, to, '$body')],
      [
        ('POST', path, '{minutes: 60, read_only: true}'),
        ('PATCH', path, '{read_only: false}'),
        ('DELETE', path, 'null'),
      ],
    );
    answer = {
      'joined': [
        {
          'user_id': 'u1',
          'username': 'zed',
          'display_name': 'Zed',
          'joined_at': '2026-01-02T09:00:00Z',
          'seq': 7,
          'invite_id': 'i1',
          'invited_by': 'u2',
        },
        {
          'user_id': 'u2',
          'username': 'lou',
          'display_name': 'Lou',
          'joined_at': '2026-01-02T08:00:00Z',
          'seq': 3,
          'invite_id': null,
          'invited_by': null,
        },
      ],
      'has_more': true,
    };
    final page = await api.joinedLately('s1', hours: 24, before: 9);
    expect(requests.last.$2, '/servers/s1/joined-lately');
    expect(requests.last.$4, {'hours': '24', 'before': '9'});
    expect(page.hasMore, isTrue);
    final (first, last) = (page.people.first, page.people.last);
    expect((first.userId, first.seq, first.invitedBy), ('u1', 7, 'u2'));
    expect(last.invitedBy, isNull);
  });

  test('reads the lockdown of a server, unless the server is older', () {
    const server = {
      'id': 's1',
      'name': 'nullHybrid',
      'seq': 1,
      'owner_id': 'u1',
      'permissions': <String>[],
      'roles': <Json>[],
      'groups': <Json>[],
      'channels': <Json>[],
      'threads': {'unread': 0, 'mentioned': 0},
      'screen_limits': {'max_height': null, 'max_fps': null, 'max_kbps': null},
    };
    expect(ServerDetails.fromJson(server).knowsLockdown, isFalse);
    final off = ServerDetails.fromJson({...server, 'lockdown': null});
    expect((off.knowsLockdown, off.lockdown), (true, null));
    final on = ServerDetails.fromJson({
      ...server,
      'lockdown': {
        'until': '2026-01-02T09:00:00Z',
        'read_only': true,
        'started_by': 'u2',
      },
    }).inParts.lockdown!;
    expect(on.until.toUtc(), DateTime.utc(2026, 1, 2, 9));
    expect((on.isReadOnly, on.startedBy), (true, 'u2'));
  });
}
