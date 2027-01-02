import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/keys/api.dart';
import 'package:null9/call/keys/terminals.dart';
import 'package:null9/call/share_support.dart';
import 'package:null9/call/watch_agreement.dart';
import 'package:null9/call/watching.dart';
import 'package:null9/call/call_key_link.dart';
import 'package:null9/terminal/terminal_socket.dart';
import 'package:null9/terminal/terminals.dart';

/// The program of a terminal at the other end of the pipes.
class FakeTerminalProgram implements Process {
  FakeTerminalProgram() {
    _input.stream
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(
          (line) => heard.add(jsonDecode(line) as Object),
          onDone: () => isClosed = true,
        );
  }

  final _input = StreamController<List<int>>();
  final _output = StreamController<List<int>>(sync: true);
  final _exit = Completer<int>();
  final heard = <Object>[];

  /// Whether the app closed the pipe.
  bool isClosed = false;
  bool wasKilled = false;

  /// What it heard since the last time.
  List<Object> takeHeard() {
    final all = [...heard];
    heard.clear();
    return all;
  }

  void say(int kind, [List<int> body = const []]) => sayBytes([
    kind,
    ...Uint8List(4)
      ..buffer.asByteData().setUint32(0, body.length, Endian.little),
    ...body,
  ]);

  void sayBytes(List<int> bytes) {
    if (!_output.isClosed) _output.add(bytes);
  }

  void end() {
    if (_exit.isCompleted) return;
    _exit.complete(0);
    unawaited(_output.close());
  }

  @override
  late final IOSink stdin = IOSink(_input);
  @override
  Stream<List<int>> get stdout => _output.stream;
  @override
  Stream<List<int>> get stderr => const Stream.empty();
  @override
  Future<int> get exitCode => _exit.future;
  @override
  int get pid => 1;
  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    if (signal != ProcessSignal.sigkill) {
      throw StateError('It could ignore $signal.');
    }
    wasKilled = true;
    end();
    return true;
  }
}

/// A picture as the program gives it, as far as the tests look at it: its number, whether it
/// is whole, and a letter that stands for what is on the screen.
Uint8List pictureBytes(int number, String text, {bool whole = false}) =>
    Uint8List.fromList([
      1,
      ...Uint8List(4)..buffer.asByteData().setUint32(0, number, Endian.little),
      whole ? 1 : 0,
      ...utf8.encode(text),
    ]);

/// Stands in for the library's reader. Text with several lines makes a picture that is that
/// high, and a `!` in front says that rows are missing in it.
TerminalPicture? readFake({required List<int> bytes}) {
  if (bytes.length < 6) return null;
  final number = ByteData.sublistView(Uint8List.fromList(bytes))
      .getUint32(1, Endian.little);
  final text = utf8.decode(bytes.sublist(6));
  final rows = text.replaceFirst(RegExp('^!'), '').split('\n');
  if (rows.length > 1 || text.startsWith('!')) {
    return TerminalPicture(
      number: number,
      isWhole: true,
      left: text.startsWith('!') ? TerminalLeft.rows : TerminalLeft.nothing,
      columns: 100,
      height: rows.length,
      cursor: TerminalPlace(row: rows.length - 1, column: 0),
      firstLine: 0,
      lines: const [],
      rows: [
        for (final (place, one) in rows.indexed)
          TerminalRow(place: place, runs: [run(one)]),
      ],
    );
  }
  return picture(number, text, whole: bytes[5] == 1);
}

TerminalRun run(String text) => TerminalRun(
  text: text,
  columns: text.length,
  isWide: false,
  isMarked: false,
  color: 0xeaf3f0,
  behind: 0x0c1113,
  bold: false,
  underlined: false,
);

/// A picture with [text] in its first row.
TerminalPicture picture(
  int number,
  String text, {
  bool whole = false,
  int columns = 20,
  int height = 5,
  int firstLine = 0,
  List<String> lines = const [],
  int row = 0,
}) => TerminalPicture(
  number: number,
  isWhole: whole,
  left: TerminalLeft.nothing,
  columns: columns,
  height: height,
  firstLine: firstLine,
  lines: [
    for (final line in lines) [run(line)],
  ],
  rows: [
    TerminalRow(place: row, runs: [run(text)]),
  ],
);

class FakeTerminalSocket implements TerminalSocket {
  final incoming = StreamController<Uint8List>(sync: true);
  final sent = <String>[];
  bool isClosed = false;

  /// Until then, there is no room for the next message.
  Completer<void>? isFull;

  @override
  Stream<Uint8List> get messages => incoming.stream;
  @override
  Future<void> send(Uint8List message) async {
    sent.add(utf8.decode(message));
    await isFull?.future;
  }

  @override
  void close() => isClosed = true;
}

/// The app around the terminals, without a server.
class FakeTerminalHost implements TerminalHost {
  @override
  String? callChannelId = 'here';
  @override
  String? get identity => null;
  final terminals = <String, List<String>>{};
  final inCall = <String, String>{};
  final sent = <Map<String, Object?>>[];
  final sockets = <String, List<FakeTerminalSocket>>{};
  bool isDown = false;

  @override
  Future<void> prepare() async {
    if (isDown) throw StateError('no');
  }

  @override
  Future<TerminalSocket?> connect(String groupId) async {
    if (isDown) return null;
    final socket = FakeTerminalSocket();
    (sockets[groupId] ??= []).add(socket);
    return socket;
  }

  @override
  ShareDevice describe(String channelId, WatchDevice device) => ShareDevice(
    identity: device.identity,
    deviceKey: device.deviceKey,
    name: device.userId,
    trust: DeviceTrust.notVerified,
  );
  @override
  List<int>? get serverKey => callChannelId == null ? null : const [9];
  @override
  String? keyInCall(String identity) => inCall[identity];
  @override
  CallDevice newDevice() => _Device();
  @override
  Set<ShareFormat> get playableFormats => const {};
  @override
  void cannotPlay(ShareFormat format) {}
  @override
  void send(Map<String, Object?> message) => sent.add(message);
  @override
  Iterable<String> sharesOf(String channelId, String userId) =>
      terminals[userId] ?? const [];
  @override
  WatchTrust trustOf(String userId, String deviceKey) => WatchTrust.notCompared;
}

class _Device extends Fake implements CallDevice {
  @override
  Uint8List keyPackage() => Uint8List(3);
  @override
  void dispose() {}
}

/// The group of those who watch our own terminal, as a test says it is.
class FakeSharedWatch extends Fake implements SharedWatch {
  @override
  bool isStarted = true;
  @override
  bool maySend = true;
  @override
  FakeWatchGroup? group = FakeWatchGroup('g', 1);
  @override
  OwnShareEnd? end;
  @override
  String channelId = 'here';
  bool isStopped = false;
  @override
  List<WatchDevice> viewers = const [];
  @override
  List<WatchDevice> questions = const [];
  final takenOut = <String>{};
  @override
  void takeOut(String userId) => takenOut.add(userId);
  @override
  bool isTakingOut(String userId) => takenOut.contains(userId);
  final answers = <String, bool>{};
  @override
  void answer(WatchDevice device, {required bool mayWatch}) =>
      answers[device.identity] = mayWatch;

  /// Whether the group is about to change.
  bool isLocked = false;

  @override
  Uint8List? sealPicture(Uint8List picture) => isLocked || !maySend
      ? null
      : Uint8List.fromList(
          utf8.encode(
            '${picture[5] == 1 ? 'whole' : 'part'} '
            '${utf8.decode(picture.sublist(6))}',
          ),
        );
  @override
  Uint8List? sealPause() =>
      isLocked || !maySend ? null : Uint8List.fromList(utf8.encode('pause'));
  @override
  void stop() => isStopped = true;
}

class FakeWatchGroup extends Fake implements WatchGroup {
  FakeWatchGroup(this.groupId, this.epoch);

  @override
  final String groupId;
  @override
  int? epoch;
}

/// Opens messages of the form `<epoch> <what>`.
class FakeWatch extends Fake implements Watch {
  @override
  WatchPhase phase = WatchPhase.watching;
  @override
  String groupId = 'g';
  @override
  FakeWatchGroup? group = FakeWatchGroup('g', 1);
  @override
  WatchEnd? end;
  @override
  WatchDevice? sharer;
  @override
  List<WatchDevice> viewers = const [];
  @override
  String channelId = 'here';
  @override
  String userId = 'ben';
  bool isAccepted = false;
  @override
  void accept() => isAccepted = true;
  int joins = 0;
  bool isStopped = false;
  int count = 0;

  @override
  TerminalNews? open(Uint8List message) {
    if (phase != WatchPhase.watching) return null;
    final [epoch, what] = utf8.decode(message).split(' ');
    final ahead = int.parse(epoch) - group!.epoch!;
    if (ahead != 0) {
      return TerminalNews(
        kind: ahead > 0 ? TerminalNewsKind.early : TerminalNewsKind.late_,
      );
    }
    return switch (what) {
      'paused' => const TerminalNews(kind: TerminalNewsKind.paused),
      'wrong' => const TerminalNews(kind: TerminalNewsKind.wrong),
      'false' => const TerminalNews(kind: TerminalNewsKind.unopened),
      _ => TerminalNews(
        kind: TerminalNewsKind.picture,
        picture: picture(++count, what, whole: true),
      ),
    };
  }

  @override
  void joinAnew() => joins++;
  @override
  void stop() => isStopped = true;
}

/// Gives what a test made, without a server.
class FakeTerminalAgreement extends Fake implements WatchAgreement {
  FakeTerminalAgreement(this.onChanged);

  /// A test calls this after it changed something.
  final void Function() onChanged;
  @override
  FakeSharedWatch? shared;
  @override
  final List<FakeWatch> watches = [];

  @override
  SharedWatch? share(
    String channelId, {
    StreamPlace? stream,
    String? streamId,
  }) => shared = FakeSharedWatch();

  @override
  Watch? watch({
    required String channelId,
    required String userId,
    required String groupId,
  }) {
    final watch = FakeWatch()
      ..channelId = channelId
      ..userId = userId
      ..groupId = groupId;
    watches.add(watch);
    return watch;
  }

  @override
  void callChanged() {}
  @override
  void sharesChanged() {}
  @override
  void reconnected() {}
  @override
  void receive(Map<String, Object?> message) {}
  @override
  void close() {}
}
