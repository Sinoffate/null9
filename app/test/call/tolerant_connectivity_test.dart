import 'dart:async';

import 'package:connectivity_plus_platform_interface/connectivity_plus_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/tolerant_connectivity.dart';
import 'package:null9/home_network/home_place.dart';
import 'package:null9/home_network/home_ways.dart';

import '../home_network/fake_ways.dart';

class _NoNetworkManager extends ConnectivityPlatform {
  bool listened = false;

  @override
  Future<List<ConnectivityResult>> checkConnectivity() async =>
      throw Exception('no NetworkManager');

  @override
  Stream<List<ConnectivityResult>> get onConnectivityChanged {
    listened = true;
    return Stream.error(Exception('no NetworkManager'));
  }
}

/// Fails a second time in the background, like a system with no message bus.
class _FailsTwice extends ConnectivityPlatform {
  @override
  Future<List<ConnectivityResult>> checkConnectivity() async {
    unawaited(Future<void>.error(Exception('no message bus')));
    throw Exception('no message bus');
  }
}

class _Working extends ConnectivityPlatform {
  @override
  Future<List<ConnectivityResult>> checkConnectivity() async => [
    ConnectivityResult.ethernet,
  ];

  @override
  Stream<List<ConnectivityResult>> get onConnectivityChanged =>
      Stream.value([ConnectivityResult.wifi]);
}

/// Windows while only the internet is gone.
class _NoInternet extends ConnectivityPlatform {
  final changes = StreamController<List<ConnectivityResult>>();

  @override
  Future<List<ConnectivityResult>> checkConnectivity() async => [
    ConnectivityResult.none,
  ];

  @override
  Stream<List<ConnectivityResult>> get onConnectivityChanged => changes.stream;
}

void main() {
  test('a server at home needs no internet', () async {
    final inner = _NoInternet();
    final ways = FakeWays();
    final connectivity = TolerantConnectivity(inner, ways: ways);
    expect(await connectivity.checkConnectivity(), [ConnectivityResult.none]);
    final changes = <ConnectivityResult>[];
    final listening = connectivity.onConnectivityChanged.listen(
      (found) => changes.addAll(found),
    );
    await pumpEventQueue();

    await ways.look(Uri(), HomePlace.parse('192.168.1.20')!, onEnd: (_) {});
    expect(await connectivity.checkConnectivity(), [ConnectivityResult.other]);
    inner.changes.add([ConnectivityResult.none]);
    await pumpEventQueue();
    ways.end(HomeEnd.nameAnswers);
    await pumpEventQueue();
    expect(changes, [
      ConnectivityResult.other,
      ConnectivityResult.other,
      ConnectivityResult.none,
    ]);
    expect(await connectivity.checkConnectivity(), [ConnectivityResult.none]);
    await listening.cancel();
  });

  test('counts as connected when the system cannot say', () async {
    final connectivity = TolerantConnectivity(_NoNetworkManager());
    expect(await connectivity.checkConnectivity(), [ConnectivityResult.other]);
  });

  test('survives a second failure in the background', () async {
    final connectivity = TolerantConnectivity(_FailsTwice());
    expect(await connectivity.checkConnectivity(), [ConnectivityResult.other]);
    expect(await connectivity.onConnectivityChanged.toList(), isEmpty);
  });

  test('does not listen for changes the system cannot report', () async {
    final inner = _NoNetworkManager();
    final changes = TolerantConnectivity(inner).onConnectivityChanged;
    expect(await changes.toList(), isEmpty);
    expect(inner.listened, isFalse);
  });

  test('passes on what a working system reports', () async {
    final connectivity = TolerantConnectivity(_Working());
    expect(await connectivity.checkConnectivity(), [
      ConnectivityResult.ethernet,
    ]);
    expect(await connectivity.onConnectivityChanged.toList(), [
      [ConnectivityResult.wifi],
    ]);
  });
}
