import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/call/call_service.dart';

import '../permissions/open_app.dart';
import '../voice_input/fake_watcher.dart';

/// The app with three rooms in an interface that is a scene.
class SceneApp extends OpenApp {
  SceneApp(String interface) {
    watcher = FakeWatcher();
    settings.interface = interface;
    final base = serverWith();
    api.serverList = [
      ServerDetails(
        id: base.id,
        name: base.name,
        seq: base.seq,
        ownerId: base.ownerId,
        roles: base.roles,
        permissions: all,
        channels: [
          for (final (id, kind) in const [
            ('Workshop', ChannelKind.voice),
            ('Lounge', ChannelKind.voice),
            ('Raid', ChannelKind.voice),
            ('netcode', ChannelKind.text),
            ('raids', ChannelKind.text),
          ])
            Channel(id: id, name: id, kind: kind, permissions: all),
        ],
      ),
    ];
    api.memberList = [
      ...people,
      for (var n = 0; n < 30; n++)
        Member(id: 'p$n', username: 'p$n', displayName: 'Person number $n'),
    ];
  }

  Channel channel(String id) => session.channelHere(id)!;

  /// Says who is in which room, and what the server says about them.
  Future<void> show(
    WidgetTester tester,
    Map<String, Map<String, Map<String, Object>>> calls,
  ) async {
    live.push({
      'type': 'presence',
      'server_id': 's1',
      'online': [for (final one in api.memberList) one.id],
      'calls': calls,
    });
    await tester.pumpAndSettle();
  }

  /// Joins Workshop, with [others] in it.
  Future<void> joinWorkshop(
    WidgetTester tester,
    Map<String, Map<String, Object>> others,
  ) async {
    await session.joinCall(channel('Workshop'));
    await show(tester, {
      'Workshop': {'ann': {}, ...others},
    });
    connect([for (final id in others.keys) personOf(id)]);
    await tester.pumpAndSettle();
  }

  void connect(
    List<CallPerson> others, {
    NotPrivate? notPrivate,
    Set<String> overdue = const {},
  }) => calls.state.value = CallState(
    phase: CallPhase.inCall,
    isMicrophoneOpen: true,
    code: notPrivate == null ? '01234 56789 01234 56789 01234 56789' : null,
    notPrivate: notPrivate,
    overdue: overdue,
    people: [personOf('ann', isMe: true), ...others],
  );
}

CallPerson personOf(
  String id, {
  bool isMe = false,
  bool isTalking = false,
  bool isEncrypted = true,
}) => CallPerson(
  id: '$id:1',
  name: id,
  isMe: isMe,
  isMuted: false,
  isEncrypted: isEncrypted,
  deviceKey: 'key of $id',
  isTalking: isTalking,
);

/// Everything about the call that a scene must never change by itself.
(CallState, int, int) callOf(OpenApp it) =>
    (it.calls.state.value, it.calls.leaveCount, it.calls.stopShareCount);

/// The smallest and the largest window that people use.
const sceneSizes = [Size(1024, 640), Size(3440, 1440)];
