/// Says what one person hears and sees, many times a second, while the network of a person in
/// a call changes. tests/networks/README.md says how to run it. It runs twice at the same time:
/// as the one who stays, and as the one who moves.
// The kit keeps its reconnecting to itself.
// ignore_for_file: implementation_imports, invalid_use_of_internal_member
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus_platform_interface/connectivity_plus_platform_interface.dart';
import 'package:flutter/widgets.dart' hide ConnectionState;
import 'package:livekit_client/livekit_client.dart' hide Session;
import 'package:livekit_client/src/types/internal.dart';
import 'package:null9/api/http_null9_api.dart';
import 'package:null9/api/live_updates.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/call/call_network.dart';
import 'package:null9/call/livekit_call_service.dart';
import 'package:null9/call/readable.dart';
import 'package:null9/call/tolerant_connectivity.dart';
import 'package:null9/call/watch_connection.dart';
import 'package:null9/call/whisper_agreement.dart';
import 'package:null9/call/whispers.dart';
import 'package:null9/state/known_devices.dart';
import 'package:null9/state/session.dart';
import 'package:null9/voice_input/voice_settings.dart';

import '../test/fake_voice.dart';
import 'test_server.dart';
import 'watch_person.dart';

/// Where a phone asks what to do. The computer passes it on over the cable.
final _askAt = Uri.parse('http://127.0.0.1:9100/');

const _every = Duration(milliseconds: 40);

void _say(String what, Object? value) {
  // A phone keeps only what is printed.
  // ignore: avoid_print
  print('NETWORKS ${jsonEncode({'t': _now(), what: value})}');
}

int _now() => DateTime.now().millisecondsSinceEpoch;

/// What this program should do. It waits until it is told.
Future<Map<String, Object?>> _plan() async {
  if (Platform.environment['NULL9_NETWORKS'] case final file?) {
    while (!File(file).existsSync()) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return jsonDecode(File(file).readAsStringSync()) as Map<String, Object?>;
  }
  while (true) {
    final client = HttpClient();
    try {
      final answer = await (await client.getUrl(_askAt)).close();
      final text = await utf8.decodeStream(answer);
      if (answer.statusCode == HttpStatus.ok) {
        final plan = jsonDecode(text) as Map<String, Object?>;
        _say('ahead', _now() - (plan['now']! as int));
        return plan;
      }
    } on IOException {
      // Not yet.
    } finally {
      client.close();
    }
    await Future<void>.delayed(const Duration(milliseconds: 500));
  }
}

/// Stands in for a system that names its network. It reads the name from a file.
class _NamedNetwork extends ConnectivityPlatform {
  _NamedNetwork(this._file);

  final File _file;

  List<ConnectivityResult> _read() => [
    ConnectivityResult.values.byName(_file.readAsStringSync().trim()),
  ];

  @override
  Future<List<ConnectivityResult>> checkConnectivity() async => _read();

  /// Ends as soon as nobody listens, which the kit waits for before it connects again.
  @override
  Stream<List<ConnectivityResult>> get onConnectivityChanged {
    Timer? looks;
    late final StreamController<List<ConnectivityResult>> names;
    names = StreamController(
      onListen: () {
        var before = _read();
        names.add(before);
        looks = Timer.periodic(const Duration(milliseconds: 20), (_) {
          final now = _read();
          if (now.single != before.single) names.add(before = now);
        });
      },
      onCancel: () => looks?.cancel(),
    );
    return names.stream;
  }
}

/// The app of one person, without its screens.
class _App {
  _App._(this.session, this.service);

  final Session session;
  final LiveKitCallService service;

  /// How many connections for messages it has opened.
  int connections = 0;

  static Future<_App> start(Uri server, String token) async {
    final service = LiveKitCallService();
    final address = ServerAddress.parse('$server');
    final api = HttpNull9Api(address)..token = token;
    late final _App app;
    final session = Session(
      knownDevices: KnownDevices(null),
      triesNext: () => true,
      address: address,
      api: api,
      account: await api.me(),
      connectLive: () async {
        final socket = await connectLive(address, token);
        app.connections++;
        return socket;
      },
      // Open whatever is heard, so that the sound never stops.
      voice: voiceFor(service, settings: const VoiceSettings(threshold: 0)),
      onEnded: (end) => _say('problem', 'signed out: $end'),
    )..showsWhispers = true;
    app = _App._(session, service);
    session.start();
    await until(
      'the app is connected',
      () => session.liveStatus.value.isConnected && session.server != null,
    );
    return app;
  }

  Future<void> join(String channel) async {
    await session.joinCall(
      session.server!.channels.firstWhere((one) => one.id == channel),
    );
    await until(
      'they are in the call',
      () => service.state.value.isPrivate,
      () => '${session.callNotice}',
    );
  }

  /// The sound of [person] that comes into this call.
  RemoteTrack? soundOf(String person, {required bool whispers}) => service
      .room
      ?.remoteParticipants
      .values
      .where((one) => one.identity.startsWith(person))
      .expand((one) => one.audioTrackPublications)
      .where((one) => Whisper.isName(one.name) == whispers)
      .map((one) => one.track)
      .nonNulls
      .firstOrNull;

  Map<String, Object?> get state {
    final call = service.state.value;
    return {
      'phase': call.phase.name,
      'people': call.people.length,
      'code': call.code,
      'messages': session.liveStatus.value.isConnected ? connections : 0,
    };
  }
}

Future<num> _decoded(Track? track) async {
  try {
    return decodedSoFar(
      await (track as RemoteTrack?)?.receiver?.getStats() ?? const [],
    );
  } catch (_) {
    return 0; // The connection is being rebuilt.
  }
}

/// The kind of network that sound leaves through, and the address on it.
Future<String?> _route(Room? room) async {
  try {
    final reports = await room?.engine.publisher?.pc.getStats() ?? const [];
    final transport = reports.where((one) => one.type == 'transport').first;
    final pair = reports.firstWhere(
      (one) => one.id == transport.values['selectedCandidatePairId'],
    );
    final ours = reports
        .firstWhere((one) => one.id == pair.values['localCandidateId'])
        .values;
    return '${ours['networkType']} ${ours['ip'] ?? ours['address']} '
        '${ours['protocol']}';
  } catch (_) {
    return null;
  }
}

/// Says what each way to the server does, for some seconds.
Future<void> _pairs(Room? room) async {
  final sent = <String, Object?>{};
  for (var i = 0; i < 40; i++) {
    try {
      final reports = await room?.engine.publisher?.pc.getStats() ?? const [];
      final byId = {for (final one in reports) one.id: one.values};
      final chosen = reports
          .firstWhere((one) => one.type == 'transport')
          .values['selectedCandidatePairId'];
      _say('pairs', [
        for (final one in reports)
          if (one.type == 'candidate-pair')
            [
              if (one.id == chosen) '*',
              one.id,
              byId[one.values['localCandidateId']]?['networkType'],
              byId[one.values['localCandidateId']]?['candidateType'],
              byId[one.values['localCandidateId']]?['usernameFragment'],
              byId[one.values['remoteCandidateId']]?['candidateType'],
              one.values['priority'],
              one.values['state'],
              'asked ${one.values['requestsSent']}',
              'answered ${one.values['responsesReceived']}',
              if (sent[one.id] != one.values['bytesSent']) 'sends',
            ].join(' '),
      ]);
      for (final one in reports) {
        sent[one.id] = one.values['bytesSent'];
      }
    } catch (_) {
      _say('pairs', 'none');
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}

/// Says what has arrived whenever that changes, for as long as the program runs.
Future<void> _report(
  _App app,
  Map<String, Track? Function()> tracks, {
  Room? Function()? room,
}) async {
  final before = <String, Object?>{};
  void tell(String what, Object? value) {
    if (before[what] == value) return;
    before[what] = value;
    _say(what, value);
  }

  app.service.state.addListener(() {
    app.state.forEach(tell);
  });
  app.session.liveStatus.addListener(() => app.state.forEach(tell));
  app.state.forEach(tell);
  for (var round = 0; ; round++) {
    await Future.wait([
      for (final MapEntry(key: name, value: track) in tracks.entries)
        _decoded(track()).then((count) => tell(name, count)),
    ]);
    if (room != null && round % 10 == 0) {
      tell('route', await _route(room()));
    }
    await Future<void>.delayed(_every);
  }
}

Future<void> _stay(Map<String, Object?> plan) async {
  final server = Uri.parse(plan['server']! as String);
  final call = await TestCall.create();
  final attic = await call.anotherChannel();
  final tokens = <String>[];
  final ids = <String>[];
  for (var i = 0; i < 3; i++) {
    final person = await call.person();
    // Only the app's own connection may speak for them.
    await person.disconnect();
    tokens.add(person.token);
    ids.add(person.id);
  }
  final talker = await _App.start(server, tokens[0]);
  final listener = await _App.start(server, tokens[1]);
  await talker.join(call.channel);
  await listener.join(attic);
  final stream = await talker.session.startStream(
    talker.session.server!.channels.firstWhere((one) => one.id == attic),
    title: 'Hills',
    source: (await talker.service.shareSources()).first,
    frameRate: 30,
    maxKbps: 1500,
    height: 360,
    width: 640,
  );
  _say('others', {
    'token': tokens[2],
    'call': call.channel,
    'attic': attic,
    'talker': ids[0],
    'listener': ids[1],
    'stream': stream!.id,
  });
  unawaited(
    _report(talker, {'voice': () => talker.soundOf(ids[2], whispers: false)}),
  );
  await _report(listener, {
    'whisper': () => listener.soundOf(ids[2], whispers: true),
  });
}

Future<void> _move(Map<String, Object?> plan) async {
  if (plan['network'] case final String file) {
    // The app itself uses this one where there is no NetworkManager.
    ConnectivityPlatform.instance = TolerantConnectivity(
      _NamedNetwork(File(file)),
    );
  }
  final others = (plan['others']! as Map).cast<String, String>();
  final [attic, talker, stream] = [
    others['attic']!,
    others['talker']!,
    others['stream']!,
  ];
  final app = await _App.start(
    Uri.parse(plan['server']! as String),
    others['token']!,
  );
  await app.join(others['call']!);
  final watching = app.service.watching;
  Room? watchRoom() => switch (watching.connectionTo(attic)) {
    final WatchConnection connection => connection.room,
    _ => null,
  };
  await until(
    'there is something to watch',
    () => watching.canWatchStream(attic, stream),
  );
  watching.watch(attic, talker, streamId: stream);
  if (plan['whispers'] == true) {
    CallWhispers whispers() => app.service.state.value.whispers;
    await app.service.setWhisperTargets([
      WhisperTarget(
        keyId: 'k',
        channelId: attic,
        people: {others['listener']!},
      ),
    ]);
    await app.service.startWhisper('k');
    await until(
      'it asks',
      () => whispers().sent.firstOrNull?.asking.isNotEmpty ?? false,
    );
    await app.service.answerWhisper(
      whispers().sent.single.asking.single,
      mayListen: true,
    );
    await until('the whisper is heard', () => whispers().isHeard);
  }

  final connectivity = ConnectivityPlatform.instance;
  var network = await connectivity.checkConnectivity();
  _say('network', '$network');
  connectivity.onConnectivityChanged.listen((next) {
    if ('$next' == '$network') return;
    network = next;
    _say('network', '$next');
    if (next.contains(ConnectivityResult.none)) return;
    unawaited(_pairs(app.service.room));
    if (plan['prefer'] == true) {
      receiving = plan['receiving'] as int?;
      unwritable = plan['unwritable'] as int?;
      unawaited(
        preferNetwork(next.first.name).then(
          (count) => _say('preferred', '$count'),
          onError: (Object error) => _say('preferred', '$error'),
        ),
      );
    }
    if (plan['atOnce'] != true) return;
    // What the app could do: not wait until the old connection fails.
    for (final room in [app.service.room, watchRoom()]) {
      unawaited(room?.engine.handleReconnect(ClientDisconnectReason.signal));
    }
  });
  // What the connection that the stream comes over goes through.
  final seen = <Room>{};
  var before = '';
  Timer.periodic(const Duration(milliseconds: 100), (_) {
    final room = watchRoom();
    if (room != null && seen.add(room)) {
      room.createListener()
        ..on<RoomReconnectingEvent>((_) => _say('link', 'reconnecting'))
        ..on<RoomResumingEvent>((_) => _say('link', 'resuming'))
        ..on<RoomAttemptReconnectEvent>(
          (event) => _say('link', 'attempt ${event.attempt}'),
        )
        ..on<RoomReconnectedEvent>((_) => _say('link', 'reconnected'))
        ..on<RoomDisconnectedEvent>(
          (event) => _say('link', 'ended: ${event.reason?.name}'),
        );
    }
    final watched = watching.state.value.watched.firstOrNull;
    final now =
        'connection ${seen.length} ${room?.connectionState.name}, '
        '${watched?.phase.name} ${watched?.end?.name}, '
        'picture ${watched?.hasPicture}';
    if (now != before) _say('watching', before = now);
  });
  await _report(app, {
    'voice': () => app.soundOf(talker, whispers: false),
    'picture': () => watching.trackOf(watching.state.value.watched.single),
  }, room: () => app.service.room);
}

/// Something that moves, for the stream.
class _Moving extends StatefulWidget {
  const _Moving();

  @override
  State<_Moving> createState() => _MovingState();
}

class _MovingState extends State<_Moving> {
  // Drawing more often without a graphics card would hold up everything else here.
  late final Timer _steps = Timer.periodic(
    const Duration(milliseconds: 100),
    (_) => setState(() => _place = (_place + 0.05) % 1),
  );
  double _place = 0;

  @override
  void initState() {
    super.initState();
    _steps;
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
      child: SizedBox(width: 60, height: 200),
    ),
  );
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final plan = await _plan();
  final stays = plan['stays'] == true;
  runApp(
    Directionality(
      textDirection: TextDirection.ltr,
      child: stays ? const _Moving() : const SizedBox(),
    ),
  );
  SecurityContext.defaultContext.setTrustedCertificatesBytes(
    utf8.encode(plan['certificate']! as String),
  );
  try {
    await (stays ? _stay(plan) : _move(plan));
  } on Object catch (error, trace) {
    _say('problem', '$error\n$trace');
    if (Platform.isLinux) exit(1);
  }
}
