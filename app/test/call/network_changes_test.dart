import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus_platform_interface/connectivity_plus_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/network_changes.dart';

class _System extends ConnectivityPlatform {
  final names = StreamController<List<ConnectivityResult>>(sync: true);

  @override
  Stream<List<ConnectivityResult>> get onConnectivityChanged => names.stream;
}

class _Address extends Fake implements InterfaceAddress {
  _Address(String text) : _address = InternetAddress(text);

  final InternetAddress _address;

  @override
  String get address => _address.address;
  @override
  InternetAddressType get type => _address.type;
  @override
  bool get isLoopback => _address.isLoopback;
  @override
  bool get isLinkLocal => _address.isLinkLocal;
}

class _Network extends Fake implements NetworkInterface {
  _Network(this.name, List<String> addresses)
    : addresses = [for (final one in addresses) _Address(one)];

  @override
  final String name;
  @override
  final List<InterfaceAddress> addresses;
}

void main() {
  test('goes by the kind that the system names', () {
    final system = _System();
    final changes = NamedNetworks(system);
    addTearDown(changes.dispose);
    final found = <NetworkKind>[];
    changes.changes.listen(found.add);
    void say(ConnectivityResult one) => system.names.add([one]);

    say(ConnectivityResult.wifi);
    say(ConnectivityResult.wifi);
    expect(found, isEmpty);
    say(ConnectivityResult.mobile);
    say(ConnectivityResult.none);
    expect(found, [NetworkKind.mobile]);
    say(ConnectivityResult.mobile);
    expect(found, [NetworkKind.mobile, NetworkKind.mobile]);
    system.names.add([ConnectivityResult.mobile, ConnectivityResult.wifi]);
    expect(found.last, NetworkKind.wifi);
  });

  group('on Linux', () {
    late List<NetworkInterface> there;
    late Set<String> cut;
    late SeenNetworks networks;
    late int count;
    final wifi = _Network('wlan0', ['192.0.2.5', 'fe80::1', '2001:db8::5']);
    final cable = _Network('eth0', ['198.51.100.5']);
    final mobile = _Network('wwan0', ['2001:db8:1::5']);

    Future<void> look(WidgetTester tester, List<NetworkInterface> now) async {
      there = now;
      await tester.pump(networks.every);
      await tester.pump();
    }

    void testSeen(String name, Future<void> Function(WidgetTester) body) =>
        testWidgets(name, (tester) async {
          count = 0;
          cut = {};
          there = [wifi, cable];
          networks = SeenNetworks(list: () async => there, isCut: cut.contains);
          networks.changes.listen((_) => count++);
          networks.isUrgent = true;
          await tester.pump();
          await body(tester);
          networks.dispose();
        });

    testSeen('sees a network go and come back', (tester) async {
      await look(tester, [wifi]);
      expect(count, 1);
      await look(tester, [wifi, cable]);
      expect(count, 2);
      await look(tester, [wifi, cable]);
      expect(count, 2);
    });

    testSeen('says nothing of a new one beside the old one', (tester) async {
      await look(tester, [wifi, cable, mobile]);
      await look(tester, [
        wifi,
        cable,
        _Network('wwan0', ['2001:db8:1::77']),
        _Network('docker0', ['172.17.0.1']),
        _Network('podman0', ['10.88.0.1']),
      ]);
      await look(tester, [wifi, cable, mobile]);
      expect(count, 0);
    });

    testSeen('waits for a network while there is none', (tester) async {
      await look(tester, []);
      expect(count, 0);
      await look(tester, [mobile]);
      expect(count, 1);
    });

    testSeen('sees a cable that was pulled out', (tester) async {
      cut.add('eth0');
      await look(tester, there);
      expect(count, 1);
    });

    testSeen('looks only while it is urgent', (tester) async {
      networks.isUrgent = false;
      await look(tester, [wifi]);
      networks.isUrgent = true;
      await tester.pump();
      expect(count, 0);
      await look(tester, [cable]);
      expect(count, 1);
    });
  });

  test('knows an address that only works at home', () async {
    Future<bool> ask(String host, [List<String>? found]) => isOnlyAtHome(
      host,
      look: (_) async => found == null
          ? throw const SocketException('Unknown')
          : [for (final one in found) InternetAddress(one)],
    );
    for (final host in ['192.168.1.2', '10.0.0.1', '172.20.1.1', 'fd00::1']) {
      expect(await ask(host), isTrue, reason: host);
    }
    for (final host in [
      '192.0.2.1',
      '172.32.0.1',
      '100.64.0.1',
      '2001:db8::1',
    ]) {
      expect(await ask(host), isFalse, reason: host);
    }
    expect(await ask('box.local'), isTrue);
    expect(await ask('voice.example.org'), isFalse);
    expect(await ask('voice.example.org', ['192.168.1.2']), isTrue);
    expect(
      await ask('voice.example.org', ['192.168.1.2', '192.0.2.1']),
      isFalse,
    );
  });
}
