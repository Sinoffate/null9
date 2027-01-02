import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/home_network/home_link.dart';
import 'package:null9/home_network/home_place.dart';
import 'package:null9/home_network/home_ways.dart';

import 'fake_wifi.dart';
import 'machines.dart';

const _name = 'voice.invalid';
final _url = Uri.parse('https://$_name/');

HomePlace _at(int port) => HomePlace(InternetAddress.loopbackIPv4, port);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // The real network, not the one that widget tests get.
  HttpOverrides.global = null;
  late Certificates certificates;
  late FakeWifi wifi;
  late HomeWays ways;

  setUpAll(() async => certificates = await Certificates.make());
  tearDownAll(() => certificates.delete());
  setUp(() {
    wifi = FakeWifi();
    ways = HomeWays(link: const PhoneLink());
    addTearDown(ways.dispose);
  });

  Future<Machine> start({String name = _name, int port = 0}) async {
    final machine = await Machine.start(
      await certificates.of(name),
      port: port,
    );
    addTearDown(machine.stop);
    return machine;
  }

  Future<String> ask(Uri url) async {
    final client = HttpClient()..connectionFactory = ways.connect;
    try {
      final answer = await (await client.getUrl(url)).close();
      return await utf8.decodeStream(answer);
    } finally {
      client.close(force: true);
    }
  }

  test('only connections to this server take the Wi-Fi', () async {
    final machine = await start();
    expect(await ways.look(_url, _at(machine.port)), HomeAnswer.found);
    expect(wifi.log, ['hold', 'connect 127.0.0.1']);

    expect(await ask(_url), '[]');
    expect(machine.heard, ['/']);
    expect(wifi.log, hasLength(3));

    final other = await start(name: 'localhost');
    expect(await ask(Uri.parse('https://localhost:${other.port}/')), '[]');
    await expectLater(
      ask(Uri.parse('https://other.invalid/')),
      throwsA(anything),
    );
    expect(wifi.log, hasLength(3), reason: 'others go as always');
  });

  test('lets go of the Wi-Fi once the way is closed', () async {
    final machine = await start();
    await ways.look(_url, _at(machine.port));
    ways.close(_url);
    expect(wifi.log.last, 'release');
    await expectLater(ask(_url), throwsA(anything));
    expect(wifi.log.last, 'release');
  });

  test('keeps it as long as another server needs it', () async {
    final one = await start();
    final two = await start(name: 'two.invalid');
    final second = Uri.parse('https://two.invalid/');
    await ways.look(_url, _at(one.port));
    await ways.look(second, _at(two.port));
    ways.close(_url);
    expect(wifi.log, isNot(contains('release')));
    expect(await ask(second), '[]');
    ways.close(second);
    expect(wifi.log.where((one) => one == 'release'), hasLength(1));
  });

  test('lets go when nobody or someone else is there', () async {
    wifi.isThere = false;
    expect(await ways.look(_url, _at(1)), HomeAnswer.nobody);
    expect(wifi.log, ['hold', 'connect 127.0.0.1', 'release']);

    wifi.isThere = true;
    final other = await start(name: 'other.invalid');
    expect(await ways.look(_url, _at(other.port)), HomeAnswer.other);
    expect(other.heard, isEmpty);
    expect(wifi.log.last, 'release');
  });

  test('lets go when the app is done with all servers', () async {
    final machine = await start();
    final own = HomeWays(link: const PhoneLink());
    await own.look(_url, _at(machine.port));
    own.dispose();
    expect(wifi.log.last, 'release');
  });

  test('carries much both ways, and leaves nothing behind', () async {
    final echo = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(echo.close);
    echo.listen((socket) => socket.cast<List<int>>().pipe(socket).ignore());
    final socket = await const PhoneLink().connect(
      _at(echo.port),
      const Duration(seconds: 5),
    );
    final random = Random(1);
    final sent = Uint8List.fromList([
      for (var i = 0; i < 4 << 20; i++) random.nextInt(256),
    ]);
    socket.add(sent);
    socket.close().ignore();
    final got = BytesBuilder(copy: false);
    await socket.forEach(got.add);
    expect(listEquals(got.takeBytes(), sent), isTrue);
    expect(File(wifi.doors.single).parent.existsSync(), isFalse);
  });
}
