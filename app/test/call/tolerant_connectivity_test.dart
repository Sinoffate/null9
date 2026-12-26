import 'dart:async';

import 'package:connectivity_plus_platform_interface/connectivity_plus_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/tolerant_connectivity.dart';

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

void main() {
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
