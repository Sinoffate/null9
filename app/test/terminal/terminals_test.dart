import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/keys/api.dart';
import 'package:null9/call/keys/terminals.dart';
import 'package:null9/call/keys/whispers.dart';
import 'package:null9/call/watch_agreement.dart';
import 'package:null9/terminal/own_terminal.dart';
import 'package:null9/terminal/terminal_part.dart';
import 'package:null9/terminal/terminals.dart';

import 'fake_terminal.dart';

const _ben = 'ben:1';

class _Sharer extends Fake implements SpeakerGroup {
  int now = 0;
  final letInNow = <int>[];
  List<CallMember> others = [];

  @override
  int epoch() => now;
  @override
  Uint8List confirmationTag() => Uint8List(2);
  @override
  Uint8List? takeGroupInfo() => Uint8List(4);
  @override
  List<CallMember> members() => [
    CallMember(identity: 'me:1', deviceKey: Uint8List(1)),
    ...others,
  ];
  @override
  WhisperOffer offer({required String device, required List<int> keyPackage}) =>
      WhisperOffer(
        reference: Uint8List.fromList([keyPackage[0]]),
        deviceKey: Uint8List.fromList([keyPackage[1]]),
      );
  @override
  void letIn({required List<int> reference}) => letInNow.add(reference.single);
  @override
  void withdraw({required String device}) {}
  @override
  CommitResult receiveCommit({required int epoch, required List<int> commit}) {
    now++;
    return CommitResult.newEpoch;
  }

  @override
  Uint8List sealPicture({required List<int> picture}) =>
      Uint8List.fromList(picture);
  @override
  void stop() {}
}

class _Viewer extends Fake implements ListenerGroup {
  @override
  int epoch() => 1;
  @override
  Uint8List confirmationTag() => Uint8List(2);
  @override
  List<CallMember> members() => [
    CallMember(identity: _ben, deviceKey: Uint8List.fromList([2])),
    CallMember(identity: 'me:1', deviceKey: Uint8List(1)),
  ];
  @override
  TerminalNews open({required List<int> message}) => TerminalNews(
    kind: TerminalNewsKind.picture,
    picture: picture(1, utf8.decode(message), whole: true),
  );
  @override
  void stop() {}
}

void main() {
  late FakeTerminalHost host;
  late FakeTerminalProgram program;
  late Terminals terminals;
  late _Sharer sharer;

  /// Runs a test on a clock that only moves when told to.
  void testTerminals(
    String name,
    Future<void> Function(WidgetTester) body, {
    String? path = 'null9-terminal',
  }) => testWidgets(name, (tester) async {
    host = FakeTerminalHost()
      ..inCall[_ben] = base64Encode([2])
      ..terminals['ben'] = ['g'];
    program = FakeTerminalProgram();
    sharer = _Sharer();
    terminals = Terminals(
      host,
      program: () => path,
      start: (path, onAnswer) async => TerminalPart(program, onAnswer),
      read: readFake,
      makeAgreement: (host, onChanged) => WatchAgreement.forTerminals(
        host: host,
        onChanged: onChanged,
        create: ({
          required device,
          required groupId,
          required serverKey,
          required channelId,
        }) => sharer,
        join: ({
          required device,
          required groupId,
          required serverKey,
          required channelId,
          required sharer,
          required epoch,
          required confirmationTag,
          required welcome,
        }) => _Viewer(),
      ),
    );
    await body(tester);
    terminals.reset();
    program.end();
    await tester.pump(const Duration(seconds: 5));
  });

  void receive(
    String group,
    String type, [
    Map<String, Object?> more = const {},
  ]) => terminals.receive({'type': type, 'group_id': group, ...more});

  void welcome() => receive('g', 'watch_welcome', {
    'sharer': _ben,
    'server_key': base64Encode([9]),
    'epoch': 1,
    'confirmation_tag': base64Encode([1]),
    'welcome': base64Encode([1]),
  });

  testTerminals('shows our own to those in the call only', (tester) async {
    final own = terminals.open()!;
    expect(terminals.open(), same(own));
    await tester.pump();
    program.say(0);
    expect(host.sent, isEmpty);
    own.ask();
    program.say(6, pictureBytes(1, 'a', whole: true));
    own.show();
    program.say(2, pictureBytes(1, 'a', whole: true));
    expect(own.phase, OwnTerminalPhase.live);
    expect(host.sent.single['type'], 'watch_start_terminal');
    final id = own.share!.group!.groupId;
    receive(id, 'watch_started');
    receive(id, 'watch_offer', {
      'device': _ben,
      'key_package': base64Encode([1, 2]),
    });
    sharer.others = [
      CallMember(identity: _ben, deviceKey: Uint8List.fromList([2])),
    ];
    receive(id, 'watch_commit', {
      'epoch': 0,
      'commit': base64Encode([1]),
      'proposals': <Object?>[],
    });
    await tester.pump();
    program.say(2, pictureBytes(2, 'b', whole: true));
    final socket = host.sockets[id]!.single;
    expect(socket.sent.last, endsWith('b'));

    // Leaving the call ends it at once, without a word from the server.
    host.callChannelId = null;
    terminals.callChanged();
    expect(own.phase, OwnTerminalPhase.private);
    expect(socket.isClosed, isTrue);
    expect(host.sent.last['type'], 'watch_leave');
    expect(program.isClosed, isFalse);
  });

  testTerminals('watches what someone in the call shows', (tester) async {
    expect(terminals.canWatch('here', 'ben'), isTrue);
    expect(terminals.canWatch('here', 'cleo'), isFalse);
    expect(terminals.canWatch('there', 'ben'), isFalse);
    terminals
      ..watch('here', 'ben')
      ..watch('here', 'ben');
    await tester.pump();
    expect(host.sent.single['type'], 'watch_ask');
    expect(terminals.canWatch('here', 'ben'), isFalse);
    final open = terminals.watched.single;
    welcome();
    expect(open.terminal.watch!.phase, WatchPhase.watching);
    host.sockets['g']!.single.incoming.add(
      Uint8List.fromList(utf8.encode('hello')),
    );
    expect(open.terminal.screen.rows.first.single.text, 'hello');

    terminals.close(open);
    expect(open.terminal.screen.isEmpty, isTrue);
    expect(host.sent.last['type'], 'watch_leave');
    expect(terminals.watched, isEmpty);
  });

  testTerminals('ends what we watch when we leave the call', (tester) async {
    terminals.watch('here', 'ben');
    await tester.pump();
    welcome();
    host.callChannelId = null;
    terminals.callChanged();
    final open = terminals.watched.single;
    expect(open.isEnded, isTrue);
    expect(host.sockets['g']!.single.isClosed, isTrue);
    // Trying again puts another one in its place.
    host.callChannelId = 'here';
    terminals.watch('here', 'ben');
    await tester.pump();
    expect(terminals.watched.single, isNot(open));
  });

  testTerminals('says when there is nothing to watch, or no connection', (
    tester,
  ) async {
    terminals.watch('here', 'cleo');
    await tester.pump();
    expect(terminals.watched.single.hasFailed, isTrue);
    host.isDown = true;
    terminals.watch('here', 'ben');
    await tester.pump();
    expect(terminals.watched.last.hasFailed, isTrue);
    expect(host.sent, isEmpty);
  });

  testTerminals('has none of its own without the program', (_) async {
    expect(terminals.canOpen, isFalse);
    expect(terminals.open(), isNull);
  }, path: null);

  testTerminals('signing out ends everything', (tester) async {
    terminals
      ..open()
      ..watch('here', 'ben');
    await tester.pump();
    welcome();
    terminals.reset();
    expect(terminals.own, isNull);
    expect(terminals.watched, isEmpty);
    await tester.pump();
    expect(program.isClosed, isTrue);
  });
}
