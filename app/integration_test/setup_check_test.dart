// The check of a server's setup, against a real Null9 server and a real media server. The
// README says how to run it, and how to close a port for it.
@Timeout(Duration(minutes: 2))
library;

import 'dart:io';

import 'package:connectivity_plus_platform_interface/connectivity_plus_platform_interface.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:null9/api/http_null9_api.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/call/check_room.dart';
import 'package:null9/call/tolerant_connectivity.dart';
import 'package:null9/setup_check/findings.dart';
import 'package:null9/setup_check/livekit_test_call.dart';
import 'package:null9/setup_check/own_address.dart';
import 'package:null9/setup_check/setup_check.dart';
import 'package:null9/setup_check/test_call.dart';

import 'test_server.dart';

/// The ports that are closed during this test, such as `7882 7881`.
final _closed = (Platform.environment['NULL9_TEST_CLOSED'] ?? '').split(' ');

/// Calls it a server somewhere else, because this one is in the same house.
class _FromOutside implements Null9Api {
  _FromOutside(this._api);

  final Null9Api _api;

  @override
  Future<({Origin origin, int inCalls})?> lookAtSetup() async {
    final found = await _api.lookAtSetup();
    expect(found?.origin, Origin.sameHouse);
    return (origin: Origin.outside, inCalls: 0);
  }

  @override
  Future<({Certificate? certificate, bool? passesLive})> lookAtFront() =>
      _api.lookAtFront();

  @override
  Future<CheckPlace?> startSetupCheck() => _api.startSetupCheck();

  @override
  Future<void> endSetupCheck() => _api.endSetupCheck();

  @override
  Future<void> receiveSetupUpload(
    void Function(int bytes) onBytes, {
    required Future<void> stopped,
  }) => _api.receiveSetupUpload(onBytes, stopped: stopped);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // As the app does when it starts.
  setUpAll(
    () => ConnectivityPlatform.instance = TolerantConnectivity(
      ConnectivityPlatform.instance,
    ),
  );

  testWidgets('finds the ports that are closed, and no others', (_) async {
    final api = HttpNull9Api(ServerAddress.parse('http://$testServer'));
    final account = await ask(
      'POST',
      '/sign-in',
      body: {'username': 'ann', 'password': testPassword},
    );
    api.token = (account as Map)['token'] as String;
    final check = SetupCheck(
      api: _FromOutside(api),
      host: '127.0.0.1',
      testCall: const LiveKitTestCall(),
      askOwnAddress: findsOwnAddress,
      isLive: () => true,
      isPhone: false,
    );
    addTearDown(check.dispose);
    final watch = Stopwatch()..start();
    await check.start();
    final found = check.findings;
    debugPrint('Took ${watch.elapsed}');
    debugPrint(found.copied(app: 'test', server: 'test', now: DateTime.now()));
    expect(check.step, SetupStep.done);
    CallResult of(String port) =>
        _closed.contains(port) ? CallResult.blocked : CallResult.through;
    expect(found.voice, of('7882'));
    expect(found.secondWay, of('7881'));
    expect(found.findsOwnAddress, !_closed.contains('3478'));
    expect(found.uploadMbps, greaterThan(8));
    expect(watch.elapsed, lessThan(const Duration(seconds: 40)));
  });

  testWidgets('a room that is gone says nothing about the ports', (_) async {
    final result = await const LiveKitTestCall().run(
      const CheckPlace(
        server: 'ws://127.0.0.1:9',
        sendToken: 'x',
        hearToken: 'y',
      ),
      CallWay.udp,
      stopped: Future.delayed(const Duration(seconds: 20)),
    );
    expect(result, CallResult.notStarted);
  });
}
