// Someone in a call who can share a terminal and read those of others, without screens.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/livekit_client.dart' show Room;
import 'package:null9/api/server_address.dart';
import 'package:null9/call/key_agreement.dart';
import 'package:null9/call/keys/api.dart';
import 'package:null9/call/keys/terminals.dart';
import 'package:null9/call/share_support.dart';
import 'package:null9/call/watch_agreement.dart';
import 'package:null9/call/watching.dart' show ShareDevice;
import 'package:null9/terminal/own_terminal.dart';
import 'package:null9/terminal/terminal_part.dart';
import 'package:null9/terminal/terminal_screen.dart';
import 'package:null9/terminal/terminal_socket.dart';
import 'package:null9/terminal/terminals.dart';

import 'plain_connection.dart';
import 'test_server.dart';

/// The program of the terminal, or a script that starts it.
final terminalProgram = Platform.environment['NULL9_TERMINAL_PART'];

/// Counts what arrives, as the network would see it.
class _Counted implements TerminalSocket {
  _Counted(this._socket, this._person);

  final TerminalSocket _socket;
  final TerminalPerson _person;

  @override
  Stream<Uint8List> get messages => _socket.messages.map((message) {
    _person
      ..count += 1
      ..bytes += message.length;
    return message;
  });
  @override
  Future<void> send(Uint8List message) => _socket.send(message);
  @override
  void close() => _socket.close();
}

/// One person with a real connection and real keys, who may be in the call.
class TerminalPerson implements TerminalHost {
  /// Someone new, with a connection to the server but not in the call.
  static Future<TerminalPerson> of(TestCall call) async {
    final server = await call.person();
    server.messages.listen((message) {
      if (message['server_key'] case final String key) {
        _serverKeys[server.channelId] = base64Decode(key);
      }
    });
    return TerminalPerson(server, (await server.access()).identity);
  }

  TerminalPerson(this.server, this.me) {
    server.others.listen((message) {
      if (message['type'] == 'presence') {
        final calls = message['calls'] as Map<String, Object?>? ?? const {};
        _presence = calls[server.channelId] as Map<String, Object?>? ?? {};
        terminals.sharesChanged();
      }
      terminals.receive(message);
    });
    server.reconnections.listen((_) => terminals.reconnected());
    terminals.addListener(_look);
  }

  final TestPerson server;
  final String me;
  @override
  String? get identity => null;
  late final CallDevice device = CallDevice(identity: me);
  late final Terminals terminals = Terminals(
    this,
    program: () => terminalProgram,
    start: (program, onAnswer) => TerminalPart.start(program, onAnswer),
  );
  KeyAgreement? call;
  Room? room;
  Map<String, Object?> _presence = const {};
  bool _isInCall = false;
  bool isCutOff = false;
  final _sockets = <TerminalSocket>[];

  int count = 0;
  int bytes = 0;

  /// Everything that this person could ever read of another's terminal.
  final read = StringBuffer();

  /// Whether [read] grows. It would hide how much memory the app itself needs.
  bool keepsAll = true;
  OpenTerminal? _looksAt;

  void _look() {
    final now = terminals.watched.firstOrNull;
    if (now == null || now == _looksAt) return;
    _looksAt = now;
    now.terminal.screen.addListener(() {
      if (keepsAll) read.writeln(textOf(now.terminal.screen));
    });
  }

  /// All text that is there, with a line for each row.
  static String textOf(TerminalScreen screen) => [
    for (final line in screen.lines) line == null ? '(missing)' : _text(line),
    for (final row in screen.rows) _text(row),
  ].join('\n');

  static String _text(List<TerminalRun> row) =>
      row.map((run) => run.text).join();

  /// What this person sees of the other's terminal now.
  String get sees => terminals.watched.isEmpty
      ? ''
      : textOf(terminals.watched.first.terminal.screen);

  Future<void> join() async {
    final access = await server.access();
    room = Room();
    await room!.connect(
      access.server,
      access.token,
      connectOptions: plainConnection,
    );
    call = await server.joinKeysOnly(device.forCall());
    await until('they are in the call', () => call!.phase == KeyPhase.ready);
    _isInCall = true;
    terminals.callChanged();
  }

  Future<void> goAway() async {
    terminals.reset();
    call?.leave();
    await room?.disconnect();
    await room?.dispose();
    await server.disconnect();
  }

  Future<void> leave() async {
    _isInCall = false;
    terminals.callChanged();
    call?.leave();
    await room?.disconnect();
  }

  OwnTerminal get own => terminals.own!;

  /// Runs a command in the shell.
  void run(String command) {
    own
      ..type(command)
      ..press(const TerminalKey(TerminalKeyName.enter));
  }

  /// What the person who shares sees in their own window.
  String get ownText => own.screen.rows.map(_text).join('\n');

  Future<void> open() async {
    terminals.open()!.resize(80, 24);
    await until('the shell is there', () => !own.screen.isEmpty);
    run(r'PS1="ready> "; clear');
    await until('it is ready', () => ownText.startsWith('ready>'));
  }

  /// Looks at what the others would see, and agrees. Again, if it changed meanwhile.
  Future<void> show() async {
    own.ask();
    await until('it is live', () {
      if (own.question != null) own.show();
      return own.phase == OwnTerminalPhase.live;
    });
  }

  void watch(TerminalPerson sharer) =>
      terminals.watch(server.channelId, sharer.server.id);

  Future<void> cutOff() async {
    isCutOff = true;
    for (final socket in _sockets) {
      socket.close();
    }
    await server.disconnect();
  }

  Future<void> comeBack() async {
    isCutOff = false;
    await server.connect();
    call!.reconnected();
  }

  Set<String> get viewers => {
    for (final viewer in own.share?.viewers ?? const <WatchDevice>[])
      viewer.identity,
  };

  @override
  String? get callChannelId => _isInCall ? server.channelId : null;
  @override
  Future<void> prepare() async {}
  @override
  Future<TerminalSocket?> connect(String groupId) async {
    if (isCutOff) return null;
    final socket = await connectTerminal(
      ServerAddress.parse('http://$testServer'),
      server.token,
      groupId,
    );
    if (socket == null) return null;
    _sockets.add(socket);
    return _Counted(socket, this);
  }

  @override
  ShareDevice describe(String channelId, WatchDevice device) =>
      throw UnimplementedError();
  @override
  List<int>? get serverKey =>
      call?.phase == KeyPhase.ready ? _serverKeys[server.channelId] : null;
  @override
  String? keyInCall(String identity) {
    for (final member in call?.members ?? const <CallMember>[]) {
      if (member.identity == identity) return base64Encode(member.deviceKey);
    }
    return null;
  }

  @override
  WatchTrust trustOf(String userId, String deviceKey) => WatchTrust.notCompared;
  @override
  Iterable<String> sharesOf(String channelId, String userId) => [
    ...((_presence[userId] as Map<String, Object?>?)?['terminals']
                as List<Object?>? ??
            const [])
        .cast<String>(),
  ];
  @override
  Set<ShareFormat> get playableFormats => const {};
  @override
  void cannotPlay(ShareFormat format) {}
  @override
  CallDevice newDevice() => device.forCall();
  @override
  void send(Map<String, Object?> message) => server.send(message);
}

/// The server's key in each call, as it told the first person there.
final _serverKeys = <String, List<int>>{};

Future<Duration> until(
  String what,
  bool Function() isTrue, {
  Duration within = const Duration(seconds: 25),
}) async {
  final watch = Stopwatch()..start();
  while (!isTrue()) {
    if (watch.elapsed > within) fail('Timed out waiting until $what');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  return watch.elapsed;
}
