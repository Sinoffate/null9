/// One person in a home network, for the trial of issue 971. It does what a file or the computer
/// at the other end of the cable says, and tells all the time what arrives.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus_platform_interface/connectivity_plus_platform_interface.dart';
import 'package:flutter/widgets.dart' hide ConnectionState;
import 'package:livekit_client/livekit_client.dart' hide Session;
import 'package:null9/api/http_null9_api.dart';
import 'package:null9/api/live_updates.dart';
import 'package:null9/api/models.dart' show Account;
import 'package:null9/api/server_address.dart';
import 'package:null9/call/livekit_call_service.dart';
import 'package:null9/call/readable.dart';
import 'package:null9/call/share_support.dart';
import 'package:null9/home_network/home_place.dart';
import 'package:null9/home_network/home_ways.dart';
import 'package:null9/state/known_devices.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/state/session.dart';
import 'package:null9/voice_input/voice_settings.dart';

import '../test/fake_settings_store.dart';
import '../test/fake_voice.dart';

final _orders = Platform.environment['NULL9_ORDERS'];
final _askAt = Uri.parse('http://127.0.0.1:9100/');

void _say(Map<String, Object?> what) {
  // A phone keeps only what is printed.
  // ignore: avoid_print
  print(
    'HOME ${jsonEncode({'t': DateTime.now().millisecondsSinceEpoch, ...what})}',
  );
}

Future<List<Object?>> _readOrders() async {
  try {
    if (_orders case final file?) {
      return jsonDecode(File(file).readAsStringSync()) as List;
    }
    final client = HttpClient();
    try {
      final answer = await (await client.getUrl(_askAt)).close();
      return jsonDecode(await utf8.decodeStream(answer)) as List;
    } finally {
      client.close();
    }
  } on Object {
    return const []; // Not there yet, or only half written.
  }
}

class _Person {
  Session? session;
  Account? account;
  final settings = Settings(FakeSettingsStore())
    ..isTestVersion = true
    ..triesLater = true;
  late LiveKitCallService service;
  late ServerAddress address;
  late String token;
  var lives = 0;

  Future<void> open(Map<String, Object?> order) async {
    session?.dispose();
    address = ServerAddress.parse(order['server']! as String);
    token = order['token']! as String;
    final part = order['part'] as String?;
    service = part == null
        ? LiveKitCallService()
        : LiveKitCallService(
            sharePart: part,
            shareSupport: const ShareSupport(
              screens: true,
              windows: true,
              desktopAsks: true,
              desktopOffers: true,
            ),
          );
    final api = HttpNull9Api(address)..token = token;
    // Later it is the one that the app kept, as after a start.
    final isFirst = account == null;
    final own = account ??= await api.me();
    final opened = session = Session(
      knownDevices: KnownDevices(null),
      triesNext: () => true,
      address: address,
      api: api,
      account: own,
      settings: settings,
      triesLater: () => true,
      connectLive: () async {
        final since = Stopwatch()..start();
        try {
          final socket = await connectLive(address, token);
          lives++;
          _say({'live': 'open', 'ms': since.elapsedMilliseconds});
          return socket;
        } on Object catch (error) {
          _say({'live': '$error', 'ms': since.elapsedMilliseconds});
          rethrow;
        }
      },
      voice: voiceFor(service, settings: const VoiceSettings(threshold: 0)),
      onEnded: (end) => _say({'ended': '$end'}),
    );
    opened.start();
    opened.atHome!.addListener(() => _say({'step': opened.atHome!.step.name}));
    if (!isFirst) return;
    await _until(
      'the messages are connected',
      () => opened.liveStatus.value.isConnected && opened.server != null,
    );
  }

  Future<void> join(String channel) async {
    final session = this.session!;
    await session.joinCall(
      session.server!.channels.firstWhere((one) => one.id == channel),
    );
    await _until(
      'the call is encrypted',
      () => service.state.value.isPrivate,
      () => '${service.state.value.phase} ${session.callNotice}',
    );
  }

  Future<void> share() async {
    final source = (await service.shareSources()).first;
    await service.startShare(source, frameRate: 30, maxKbps: 1500);
    await _until(
      'the share is sent',
      () => service.state.value.shares.any((one) => one.isEncrypted),
      () => '${service.state.value.shareNotice}',
    );
  }

  Future<void> watch(String channel, String who) async {
    await _until(
      'there is something to watch',
      () => session!.callers(channel)[who]?.watchGroups.isNotEmpty ?? false,
    );
    service.watching.watch(channel, who);
    await _until(
      'there is a picture',
      () => service.watching.state.value.watched.any((one) => one.hasPicture),
      () => service.watching.state.value.watched
          .map((one) => '${one.phase} ${one.end}')
          .join(),
    );
  }

  RemoteTrack? get voice => service.room?.remoteParticipants.values
      .expand((one) => one.audioTrackPublications)
      .map((one) => one.track)
      .nonNulls
      .firstOrNull;

  Track? get picture {
    final watched = service.watching.state.value.watched.firstOrNull;
    return watched == null ? null : service.watching.trackOf(watched);
  }
}

Future<void> _until(
  String what,
  bool Function() isTrue, [
  String Function()? seen,
]) async {
  final since = Stopwatch()..start();
  while (!isTrue()) {
    if (since.elapsed > const Duration(seconds: 45)) {
      throw StateError('Never: $what. ${seen?.call() ?? ''}');
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

Future<num> _decoded(Track? track) async {
  try {
    return decodedSoFar(
      await (track as RemoteTrack?)?.receiver?.getStats() ?? const [],
    );
  } on Object {
    return 0; // The connection is being rebuilt.
  }
}

/// Both ends of the way that sound takes.
Future<String?> _route(Room? room) async {
  try {
    final reports = await room?.engine.publisher?.pc.getStats() ?? const [];
    final transport = reports.where((one) => one.type == 'transport').first;
    final pair = reports.firstWhere(
      (one) => one.id == transport.values['selectedCandidatePairId'],
    );
    String end(String which) {
      final at = reports.firstWhere((one) => one.id == pair.values[which]);
      return '${at.values['ip'] ?? at.values['address']}:${at.values['port']}'
          ' ${at.values['candidateType']} ${at.values['networkType'] ?? ''}';
    }

    return '${end('localCandidateId')} > ${end('remoteCandidateId')}';
  } on Object {
    return null;
  }
}

Future<void> _report(_Person person) async {
  final before = <String, Object?>{};
  void tell(String what, Object? value) {
    if (before[what] == value) return;
    before[what] = value;
    _say({what: value});
  }

  String? seen;
  for (var round = 0; ; round++) {
    await Future<void>.delayed(const Duration(milliseconds: 40));
    final session = person.session;
    if (session == null) continue;
    final call = person.service.state.value;
    tell('phase', call.phase.name);
    tell('people', call.people.length);
    tell('code', call.code);
    tell('notice', session.callNotice ?? call.notice);
    tell('share notice', call.shareNotice);
    tell('connected', session.liveStatus.value.isConnected);
    tell('voice', await _decoded(person.voice));
    tell('picture', await _decoded(person.picture));
    if (round % 10 == 0) tell('route', await _route(person.service.room));
    final last = session.timeline?.messages.lastOrNull?.body;
    if (last != seen) tell('message', seen = last);
    if (round % 25 == 0) {
      tell(
        'system',
        '${await ConnectivityPlatform.instance.checkConnectivity().then((found) => found.map((one) => one.name).toList()).catchError((Object _) => ['?'])}',
      );
    }
  }
}

Future<Object?> _do(_Person person, Map<String, Object?> order) async {
  switch (order['do']) {
    case 'trust':
      SecurityContext.defaultContext.setTrustedCertificatesBytes(
        utf8.encode(order['certificate']! as String),
      );
    case 'press':
      // What the button does, or an address that someone typed.
      final atHome = person.session!.atHome!;
      await atHome.look(switch (order['at']) {
        final String at => HomePlace.parse(at),
        _ => null,
      });
      return atHome.step.name;
    case 'learned':
      return '${person.session!.atHome!.known}';
    case 'connected':
      await _until(
        'the messages are connected',
        () =>
            person.session!.liveStatus.value.isConnected &&
            person.session!.server != null,
      );
    case 'open':
      try {
        await person.open(order);
      } on Object {
        // What the app's own words leave out.
        final url = Uri.parse(order['server']! as String);
        for (var i = 0; i < 3; i++) {
          try {
            final task = await homeWays.connect(url, null, null);
            (await task.socket).destroy();
            _say({'again': 'connected'});
          } on Object catch (error) {
            _say({'again': '${error.runtimeType} $error'});
          }
        }
        rethrow;
      }
    case 'select':
      person.session!.selectChannel(order['channel']! as String);
    case 'join':
      await person.join(order['channel']! as String);
    case 'leave':
      await person.service.leave();
    case 'share':
      await person.share();
    case 'stop share':
      await person.service.stopShare();
    case 'watch':
      await person.watch(order['channel']! as String, order['who']! as String);
    case 'say':
      await person.session!.timeline!.send(order['text']! as String);
    case 'ask':
      // A new connection, as the first one after a start.
      final api = HttpNull9Api(person.address)..token = person.token;
      try {
        return (await api.me()).id;
      } finally {
        api.close();
      }
    case 'close':
      person.session?.dispose();
      person.session = null;
    case 'fetch':
      // Another server, the way that the app goes to any.
      final client = HttpClient()..connectionFactory = homeWays.connect;
      try {
        final url = Uri.parse(order['url']! as String);
        final answer = await (await client.getUrl(url)).close();
        await answer.drain<void>();
        return answer.statusCode;
      } finally {
        client.close();
      }
    case 'bulk':
      // Much at once, to something that says everything back.
      final url = Uri.parse(order['url']! as String);
      final found = await homeWays.look(
        url,
        HomePlace.parse(order['at']! as String),
      );
      if (found != HomeAnswer.found) return '$found';
      final socket = await (await homeWays.connect(url, null, null)).socket;
      final sent = List.filled(
        1 << 20,
        0,
      ).indexed.map((one) => one.$1 * 31 + (one.$1 >> 8) & 255).toList();
      final times = order['megabytes']! as int;
      var got = 0;
      var isSame = true;
      unawaited(() async {
        for (var i = 0; i < times; i++) {
          socket.add(sent);
          await socket.flush();
        }
      }());
      await for (final part in socket) {
        for (final byte in part) {
          isSame = isSame && byte == sent[got++ % sent.length];
        }
        if (got == times * sent.length) break;
      }
      socket.destroy();
      homeWays.close(url);
      return '$got bytes, the same: $isSame';
    case 'look up':
      final found = await InternetAddress.lookup(order['name']! as String);
      return '$found';
    case 'end':
      exit(0);
  }
  return null;
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    const Directionality(textDirection: TextDirection.ltr, child: _Moving()),
  );
  final person = _Person();
  unawaited(_report(person));
  _say({'ready': true});
  for (var done = 0; ;) {
    final orders = await _readOrders();
    if (orders.length <= done) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      continue;
    }
    final order = (orders[done++]! as Map).cast<String, Object?>();
    final since = Stopwatch()..start();
    Object? result;
    var isDone = false;
    try {
      result = await _do(person, order);
      isDone = true;
    } on Object catch (error) {
      result = '$error';
    }
    _say({
      'did': done,
      'what': order['do'],
      'worked': isDone,
      'ms': since.elapsedMilliseconds,
      'result': result,
    });
  }
}

/// Something that moves, to share.
class _Moving extends StatefulWidget {
  const _Moving();

  @override
  State<_Moving> createState() => _MovingState();
}

class _MovingState extends State<_Moving> {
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
