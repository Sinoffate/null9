/// The whole app, screens and all, doing what tests/battery/work.py tells it. That measures how
/// much work a long call is for a phone. tests/battery/README.md says how to run it. It runs twice
/// at the same time: as the phone, and on the computer as the person they talk to.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:livekit_client/livekit_client.dart' show RemoteTrack;
import 'package:null9/api/http_null9_api.dart';
import 'package:null9/api/live_updates.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/call/call_room.dart';
import 'package:null9/call/livekit_call_service.dart';
import 'package:null9/main.dart' as null9;
import 'package:null9/screens/call_bar.dart';
import 'package:null9/screens/null9.dart';
import 'package:null9/state/known_devices.dart';
import 'package:null9/state/session.dart';
import 'package:null9/state/session_store.dart';
import 'package:null9/voice_input/voice_settings.dart';

import '../test/fake_voice.dart';
import 'test_server.dart';
import 'watch_person.dart';

/// Where this program asks what to do. A phone reaches the computer over the cable.
final _askAt =
    'http://127.0.0.1:${Platform.environment['NULL9_BATTERY_PORT'] ?? 9100}';

/// Waits for the next order. The computer answers only when it has one, so that waiting is no work
/// for the phone.
Future<Map<String, Object?>> _next(Object? answer) async {
  final client = HttpClient();
  try {
    final request = await client.postUrl(Uri.parse('$_askAt/'));
    final said = utf8.encode(jsonEncode(answer));
    request
      ..contentLength = said.length
      ..add(said);
    final response = await request.close();
    return jsonDecode(await utf8.decodeStream(response))
        as Map<String, Object?>;
  } finally {
    client.close();
  }
}

/// Does one order after the other for as long as the program runs.
Future<void> _obey(
  Map<String, Future<Object?> Function(Map<String, Object?> order)> orders,
) async {
  Object? answer = 'ready';
  while (true) {
    final order = await _next(answer);
    try {
      answer = {'done': await orders[order['do']]!(order)};
    } on Object catch (error, trace) {
      answer = {'problem': '$error\n$trace'};
    }
  }
}

Future<void> _isIn(Session session) => until(
  'they are in the call',
  () => session.calls.state.value.isPrivate,
  () => '${session.callNotice}',
);

/// The person on the other end, without screens. They talk all the time unless they are muted.
Future<void> _talk(Uri server) async {
  final call = await TestCall.create();
  final tokens = <String>[];
  for (var i = 0; i < 2; i++) {
    final person = await call.person();
    // Only the app's own connection may speak for them.
    await person.disconnect();
    tokens.add(person.token);
  }
  final service = LiveKitCallService();
  final address = ServerAddress.parse('$server');
  final api = HttpNull9Api(address)..token = tokens[0];
  final session = Session(
    knownDevices: KnownDevices(null),
    triesNext: () => true,
    address: address,
    api: api,
    account: await api.me(),
    connectLive: () => connectLive(address, tokens[0]),
    // Open whatever is heard, so that the sound never stops.
    voice: voiceFor(service, settings: const VoiceSettings(threshold: 0)),
    onEnded: (end) => stderr.writeln('signed out: $end'),
  )..start();
  await until(
    'the app is connected',
    () => session.liveStatus.value.isConnected && session.server != null,
  );
  final channel = session.server!.channels.firstWhere(
    (one) => one.id == call.channel,
  );
  await session.joinCall(channel);
  await _isIn(session);
  String? streamId;
  await _obey({
    'people': (_) async => {
      'token': tokens[1],
      'channel': call.channel,
      'talker': session.account.id,
    },
    'mute': (_) => service.setMuted(true),
    'unmute': (_) => service.setMuted(false),
    'stream': (order) async {
      final stream = await session.startStream(
        channel,
        title: 'Hills',
        source: (await service.shareSources()).first,
        frameRate: 30,
        maxKbps: order['kbps']! as int,
        height: order['height']! as int,
        width: order['width']! as int,
      );
      return streamId = stream!.id;
    },
    'state': (_) async => {
      'people': service.state.value.people.length,
      'stream': streamId,
    },
  });
}

/// Every widget of a kind that is on the screen now.
Iterable<T> _shown<T extends Widget>() {
  final found = <T>[];
  void look(Element element) {
    if (element.widget case final T widget) found.add(widget);
    element.visitChildren(look);
  }

  WidgetsBinding.instance.rootElement?.visitChildren(look);
  return found;
}

/// The phone. This is the app as people have it, but for where its orders come from.
Future<void> _bePhone(Map<String, Object?> plan) async {
  final address = ServerAddress.parse(plan['server']! as String);
  final token = plan['token']! as String;
  final account = await (HttpNull9Api(address)..token = token).me();
  await SystemSessionStore().save(SavedSession(address, token, account));
  await null9.main(const []);
  final app = _shown<Null9>().single.app;
  await until(
    'the app is connected',
    () =>
        app.session?.liveStatus.value.isConnected == true &&
        app.session?.server != null,
  );
  final session = app.session!;
  final calls = session.calls as LiveKitCallService;
  final watching = calls.watching;
  final channel = session.server!.channels.firstWhere(
    (one) => one.id == plan['channel'],
  );
  var frames = 0;
  SchedulerBinding.instance.addPersistentFrameCallback((_) => frames++);
  await _obey({
    'join': (_) async {
      await session.joinCall(channel);
      await _isIn(session);
      return null;
    },
    'leave': (_) => session.leaveCall(),
    'mute': (_) => calls.setMuted(true),
    'unmute': (_) => calls.setMuted(false),
    'watch': (order) async {
      final stream = order['stream']! as String;
      await until(
        'there is something to watch',
        () => watching.canWatchStream(channel.id, stream),
      );
      watching.watch(channel.id, order['talker']! as String, streamId: stream);
      await until(
        'there is a picture',
        () => watching.state.value.watched.any((one) => one.hasPicture),
      );
      // Puts it on the screen, as the button in the call does.
      _shown<CallBar>().first.onWatch();
      return null;
    },
    'unwatch': (_) async =>
        watching.state.value.watched.forEach(watching.close),
    // What has happened so far. The one who asks takes the difference.
    'count': (_) async {
      final watched = watching.state.value.watched.firstOrNull;
      final picture = watched == null ? null : watching.trackOf(watched);
      final state = calls.state.value;
      var (heard, sent) = (0, 0);
      if (calls.room case final room?) {
        for (final report in await reportsOf(room)) {
          if (report.values['kind'] != 'audio') continue;
          if (report.type == 'inbound-rtp') {
            heard += (report.values['packetsReceived'] as num? ?? 0).toInt();
          } else if (report.type == 'outbound-rtp') {
            sent += (report.values['packetsSent'] as num? ?? 0).toInt();
          }
        }
      }
      return {
        'frames': frames,
        'pictures': await countOf(picture as RemoteTrack?, 'framesDecoded'),
        'voice packets heard': heard,
        'voice packets sent': sent,
        'state': {
          'phase': state.phase.name,
          'private': state.isPrivate,
          'muted': state.isMuted,
          'people': state.people.length,
          'watching': watched?.phase.name,
          'screen': SchedulerBinding.instance.lifecycleState?.name,
        },
      };
    },
  });
}

/// Something that moves, for the stream.
class _Moving extends StatefulWidget {
  const _Moving();

  @override
  State<_Moving> createState() => _MovingState();
}

class _MovingState extends State<_Moving> {
  late final Timer _steps;
  double _place = 0;

  @override
  void initState() {
    super.initState();
    _steps = Timer.periodic(
      const Duration(milliseconds: 40),
      (_) => setState(() => _place = (_place + 0.02) % 1),
    );
  }

  @override
  void dispose() {
    _steps.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment(_place * 2 - 1, 0),
    child: const ColoredBox(
      color: Color(0xffff8000),
      child: SizedBox(width: 120, height: 400),
    ),
  );
}

Future<Map<String, Object?>> _plan() async {
  while (true) {
    try {
      return await _next('plan');
    } on IOException {
      // The cable or the computer is not ready yet.
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final plan = await _plan();
  SecurityContext.defaultContext.setTrustedCertificatesBytes(
    utf8.encode(plan['certificate']! as String),
  );
  if (plan['token'] != null) return _bePhone(plan);
  runApp(
    const Directionality(textDirection: TextDirection.ltr, child: _Moving()),
  );
  await _talk(Uri.parse(plan['server']! as String));
}
