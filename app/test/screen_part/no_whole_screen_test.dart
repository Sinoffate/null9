import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/covering_app.dart';
import 'package:null9/call/share_support.dart';
import 'package:null9/call/stream_sender.dart';
import 'package:null9/call/streaming.dart';
import 'package:null9/call/watching_shares.dart';

class _Watching extends Fake implements WatchingShares {
  @override
  bool get isSharing => false;
  @override
  Future<void> prepare() async {}
  @override
  set sharedPlace(Object? place) {}
  @override
  void restPointing({required bool rests}) {}
}

class _Server extends Fake implements StreamServer {
  var hasBegun = false;

  @override
  String get channelId => 'room';
  @override
  Future<StreamPlace> begin() {
    hasBegun = true;
    throw const CallException('No.');
  }
}

void main() {
  test('a stream never falls back to a screen that nobody checks', () async {
    final server = _Server();
    final sender = StreamSender(
      watching: _Watching(),
      // It does not start, so only the kit could capture the screen.
      sharePart: '/no/share/part',
      support: const ShareSupport(
        screens: true,
        windows: true,
        checksApps: true,
      ),
      hasBuiltInNoiseRemoval: () => false,
      openScreen: (_, _) => fail('That would show everything.'),
    )..coverFor(const [CoveringApp(file: 'mail.exe', name: 'Mail')]);
    await expectLater(
      sender.start(
        const ShareSource(id: '0', name: 'Screen 1', kind: ShareKind.screen),
        server: server,
        frameRate: 30,
      ),
      throwsA(
        isA<CallException>().having(
          (one) => one.message,
          'it',
          noCheckOfScreen,
        ),
      ),
    );
    expect(server.hasBegun, isFalse);
    expect(sender.state.value.isOn, isFalse);
  });

  test('a stream of a part never falls back to the whole screen', () async {
    var hasOpened = false;
    final server = _Server();
    final sender = StreamSender(
      watching: _Watching(),
      // No graphics card encodes here, so only the kit could capture it.
      support: const ShareSupport(screens: true, windows: true),
      hasBuiltInNoiseRemoval: () => false,
      openScreen: (_, _) async {
        hasOpened = true;
        return null;
      },
    );
    await expectLater(
      sender.start(
        const ShareSource(id: '0', name: 'Screen 1', kind: ShareKind.screen),
        server: server,
        frameRate: 30,
        pickPart: (_) => fail('There is nothing to choose from.'),
      ),
      throwsA(
        isA<CallException>().having((one) => one.message, 'it', noPartOfScreen),
      ),
    );
    expect(hasOpened, isFalse);
    expect(server.hasBegun, isFalse);
    expect(sender.state.value.isOn, isFalse);
  });
}
