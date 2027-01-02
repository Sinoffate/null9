import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/http_null9_api.dart';
import 'package:null9/api/live_updates.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/call/call_socket.dart';
import 'package:null9/call/share_part.dart';
import 'package:null9/home_network/home_place.dart';
import 'package:null9/home_network/home_ways.dart';

import '../call/fake_program.dart';
import 'machines.dart';

/// Nobody can have this name, so it never answers.
const _name = 'voice.invalid';
final _address = ServerAddress.parse(_name);
final _url = _address.api('/');

HomePlace _at(Machine machine) =>
    HomePlace(InternetAddress.loopbackIPv4, machine.port);

/// Everything in the app that connects to a server, the way that the app does it.
final _kinds = <String, Future<void> Function()>{
  'a request': () async {
    final api = HttpNull9Api(_address)..token = 'secret';
    try {
      await api.servers();
    } finally {
      api.close();
    }
  },
  'the live updates': () async =>
      (await connectLive(_address, 'secret')).close(),
  'the quiet connection': () async =>
      (await connectQuiet(_address, 'secret', withStreams: false)).close(),
  // The media library has no other way to its server than this one.
  'a call': () async => (await CallSocket.connect(
    Uri.parse('wss://$_name/rtc'),
    headers: {'Authorization': 'Bearer secret'},
  )).dispose(),
  'a call with a port in its address': () async =>
      (await CallSocket.connect(Uri.parse('wss://$_name:443/rtc'))).dispose(),
};

void main() {
  late Certificates certificates;
  late SecurityContext right;
  late Map<String, SecurityContext?> wrong;

  setUpAll(() async {
    certificates = await Certificates.make();
    right = await certificates.of(_name);
    wrong = {
      'a certificate that it made itself': await certificates.of(
        _name,
        selfMade: true,
      ),
      'a good certificate for another name': await certificates.of(
        'other.invalid',
      ),
      'no certificate': null,
    };
  });
  tearDownAll(() => certificates.delete());
  tearDown(() => homeWays.close(_url));

  Future<Machine> start(SecurityContext? context, {int port = 0}) async {
    final machine = await Machine.start(context, port: port);
    addTearDown(machine.stop);
    return machine;
  }

  for (final MapEntry(key: kind, value: connect) in _kinds.entries) {
    group(kind, () {
      test('goes home only after the person asked', () async {
        final machine = await start(right);
        await expectLater(connect(), throwsA(anything));
        expect(machine.connections, 0);

        expect(await homeWays.look(_url, _at(machine)), HomeAnswer.found);
        expect(machine.heard, isEmpty, reason: 'looking says nothing');
        await connect();
        expect(machine.heard, hasLength(1));

        homeWays.close(_url);
        final before = machine.connections;
        await expectLater(connect(), throwsA(anything));
        expect(machine.connections, before);
      });

      for (final who in [
        'a certificate that it made itself',
        'a good certificate for another name',
        'no certificate',
      ]) {
        test('says nothing to a machine with $who', () async {
          final server = await start(right);
          final ends = <HomeEnd>[];
          await homeWays.look(_url, _at(server), onEnd: ends.add);
          // This device is now in another network, where someone else has that address.
          await server.stop();
          final other = await start(wrong[who], port: server.port);
          await expectLater(connect(), throwsA(anything));
          expect(other.connections, 1);
          expect(other.heard, isEmpty);
          expect(ends, [HomeEnd.other]);

          // It doesn't go there again.
          await expectLater(connect(), throwsA(anything));
          expect(other.connections, 1);
        });
      }
    });
  }

  test('looking tells who is there', () async {
    for (final context in wrong.values) {
      final machine = await start(context);
      expect(await homeWays.look(_url, _at(machine)), HomeAnswer.other);
      expect(machine.heard, isEmpty);
      expect(homeWays.hasOpen, isFalse);
    }
    final gone = await start(right);
    await gone.stop();
    expect(await homeWays.look(_url, _at(gone)), HomeAnswer.nobody);
  });

  test('a machine that never answers is not waited for long', () async {
    final silent = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(silent.close);
    silent.listen((socket) => socket.listen((_) {}, onError: (_) {}));
    final ways = HomeWays(patience: const Duration(milliseconds: 200));
    addTearDown(ways.dispose);
    final place = HomePlace(InternetAddress.loopbackIPv4, silent.port);
    expect(await ways.look(_url, place), HomeAnswer.nobody);
  });

  test('what still waits for the name goes home after the press', () async {
    final silent = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final waiting = <Socket>[];
    silent.listen(waiting.add);
    addTearDown(() {
      for (final socket in waiting) {
        socket.destroy();
      }
      return silent.close();
    });
    final url = Uri.parse('https://localhost:${silent.port}/');
    final machine = await start(await certificates.of('localhost'));

    final task = await homeWays.connect(url, null, null);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(waiting, hasLength(1));
    expect(machine.connections, 0);

    expect(await homeWays.look(url, _at(machine)), HomeAnswer.found);
    (await task.socket.timeout(const Duration(seconds: 2))).destroy();
    expect(machine.connections, 2);
    expect(homeWays.placeOf(url), isNotNull);
    homeWays.close(url);

    final cancelled = await homeWays.connect(url, null, null);
    cancelled.cancel();
    await expectLater(cancelled.socket, throwsA(isA<SocketException>()));
  });

  test('the share part hears where the server is', () async {
    final program = FakeProgram();
    final part = SharePart(program);
    addTearDown(program.end);
    Future<Object?> home() async {
      await part.connect(
        address: 'wss://$_name/rtc',
        token: 'secret',
        track: 'watch:g',
      );
      return (program.commands.last! as Map)['connect']['home'];
    }

    expect(await home(), isNull);
    final machine = await start(right);
    await homeWays.look(_url, _at(machine));
    expect(await home(), '127.0.0.1:${machine.port}');
    homeWays.close(_url);
    expect(await home(), isNull);
  });

  test('another server has no way at home', () async {
    final machine = await start(right);
    await homeWays.look(_url, _at(machine));
    expect(homeWays.placeOf(Uri.parse('wss://$_name/rtc')), _at(machine));
    expect(homeWays.placeOf(Uri.parse('https://$_name:8443/')), isNull);
    expect(homeWays.placeOf(Uri.parse('https://other.invalid/')), isNull);
  });

  test('keeps when the certificate ends', () async {
    final machine = await start(right);
    await homeWays.look(_url, _at(machine));
    final left = homeWays.certificateEndsOf(_url)!.difference(DateTime.now());
    expect(left.inHours, inInclusiveRange(22, 24));
  });

  group('once the name answers again', () {
    late Machine home;
    late int port;
    late Uri url;
    setUp(() async {
      final context = await certificates.of('localhost');
      home = await start(context);
      final name = await start(context);
      port = name.port;
      url = Uri.parse('https://localhost:$port/');
      await name.stop();
    });

    test('the next connection ends the way at home', () async {
      final ways = HomeWays();
      addTearDown(ways.dispose);
      final ends = <HomeEnd>[];
      expect(
        await ways.look(url, _at(home), onEnd: ends.add),
        HomeAnswer.found,
      );
      final context = await certificates.of('localhost');
      final name = await start(context, port: port);
      final before = home.connections;
      final task = await ways.connect(url, null, null);
      (await task.socket).destroy();
      expect(name.connections, 1);
      expect(home.connections, before);
      expect(ends, [HomeEnd.nameAnswers]);
      expect(ways.placeOf(url), isNull);
    });

    test('it notices that by itself', () async {
      final ways = HomeWays(looksEvery: const Duration(milliseconds: 50));
      addTearDown(ways.dispose);
      final ended = Completer<HomeEnd>();
      await ways.look(url, _at(home), onEnd: ended.complete);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(ended.isCompleted, isFalse);

      // Nor does anyone else at that name count.
      final other = await start(
        await certificates.of('other.invalid'),
        port: port,
      );
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(other.connections, isPositive);
      expect(ended.isCompleted, isFalse);
      await other.stop();

      await start(await certificates.of('localhost'), port: port);
      expect(await ended.future, HomeEnd.nameAnswers);
    });
  });
}
