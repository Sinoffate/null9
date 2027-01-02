import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/move_in/plan.dart';
import 'package:null9/move_in/teamspeak.dart';

import 'files.dart';

const _key = 'not-a-real-key';

Future<TeamSpeakServer> _only(List<TeamSpeakServer> servers) =>
    fail('There is only one to choose from.');

/// Answers like a real TeamSpeak server.
class _Server {
  final Json file = teamSpeakFile(6);
  final asked = <Uri>[];
  final keys = <String?>{};
  final connections = <int>{};

  /// Takes over a request. False leaves it to the file.
  bool Function(HttpRequest)? instead;
  late final HttpServer _http;

  String get address => 'http://127.0.0.1:${_http.port}';

  Future<void> start() async {
    _http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _http.listen((request) {
      asked.add(request.uri);
      keys.add(request.headers.value('x-api-key'));
      connections.add(request.connectionInfo!.remotePort);
      if (instead?.call(request) ?? false) return;
      final path = request.uri.pathSegments;
      final query = request.uri.queryParameters;
      final body = switch (path.last) {
        'servergrouppermlist' => permissionList(
          (file['servergrouppermlist'] as Json)[query['sgid']] as Json,
        ),
        'channelpermlist' => permissionList(
          (file['channelpermlist'] as Json)[query['cid']] as Json,
        ),
        final command => file[command],
      };
      send(request, 200, {
        'body': body,
        'status': {'code': 0, 'message': 'ok'},
      });
    });
  }

  void send(HttpRequest request, int status, Object? body) {
    request.response
      ..statusCode = status
      ..write(jsonEncode(body))
      ..close();
  }

  void refuse(HttpRequest request, int status, int code) =>
      send(request, status, {
        'status': {'code': code, 'message': 'words with $_key'},
      });

  Future<void> stop() => _http.close(force: true);
}

void main() {
  group('An address', () {
    test('gets the usual ports, and is encrypted unless it is at home', () {
      for (final (typed, uri) in [
        ('ts.example.com', 'https://ts.example.com:10443'),
        (' https://ts.example.com/ ', 'https://ts.example.com:10443'),
        ('ts.example.com:12000', 'https://ts.example.com:12000'),
        ('https://ts.example.com:443', 'https://ts.example.com:443'),
        ('192.168.1.5', 'http://192.168.1.5:10080'),
        ('192.168.1.5:9000', 'http://192.168.1.5:9000'),
        ('localhost', 'http://localhost:10080'),
        ('[fd00::1]', 'http://[fd00::1]:10080'),
        ('http://nas.local', 'http://nas.local:10080'),
        ('8.8.8.8', 'https://8.8.8.8:10443'),
        // Names that only a home network has.
        ('tower', 'http://tower:10080'),
        ('Tower:9000', 'http://Tower:9000'),
        ('nas.local', 'http://nas.local:10080'),
        ('ts.lan', 'http://ts.lan:10080'),
        ('ts.home.arpa', 'http://ts.home.arpa:10080'),
        ('https://tower', 'https://tower:10443'),
        ('ts.local.example.com', 'https://ts.local.example.com:10443'),
      ]) {
        final TeamSpeakAddress(:isEncrypted, :host, :port) =
            TeamSpeakAddress.parse(typed);
        final scheme = isEncrypted ? 'https' : 'http';
        final name = host.contains(':') ? '[$host]' : host;
        expect('$scheme://$name:$port', uri, reason: typed);
      }
    });

    test('that makes no sense is refused', () {
      for (final typed in [
        '',
        'ftp://ts.example.com',
        'https://me:secret@ts.example.com',
        'ts.example.com:99999',
        'https://ts.example.com/1/channellist',
        'a b',
      ]) {
        expect(
          () => TeamSpeakAddress.parse(typed),
          throwsA(isA<MoveException>()),
          reason: typed,
        );
      }
    });

    test('is at home only in the ranges for that', () {
      for (final (address, isHome) in [
        ('10.1.2.3', true),
        ('172.16.0.1', true),
        ('172.31.0.1', true),
        ('172.32.0.1', false),
        ('192.168.0.1', true),
        ('127.0.0.1', true),
        ('::1', true),
        ('fd00::1', true),
        ('fe80::1', true),
        ('::ffff:192.168.0.1', true),
        ('::ffff:8.8.8.8', false),
        ('100.64.0.1', false),
        ('192.169.0.1', false),
        ('2001:4860:4860::8888', false),
      ]) {
        expect(isAtHome(InternetAddress(address)), isHome, reason: address);
      }
    });
  });

  group('Reading a server', () {
    late _Server server;
    setUp(() async {
      server = _Server();
      await server.start();
    });
    tearDown(() => server.stop());

    TeamSpeakReader reader({
      Duration pause = Duration.zero,
      Duration timeout = const Duration(seconds: 5),
      Future<List<InternetAddress>> Function(String)? lookup,
      String? address,
    }) => TeamSpeakReader(
      TeamSpeakAddress.parse(address ?? server.address),
      pause: pause,
      timeout: timeout,
      lookup: lookup,
    );

    Future<String> problem(Future<Object?> reading) async {
      try {
        await reading;
      } on MoveException catch (problem) {
        expect(problem.message, isNot(contains(_key)));
        return problem.message;
      }
      return 'none';
    }

    test('gives everything in it, over one connection', () async {
      final steps = <(int, int)>[];
      final plan = await reader().read(
        _key,
        choose: _only,
        onProgress: (done, all) => steps.add((done, all)),
      );
      expect(plan.name, 'TeamSpeak 6 Server');
      expect(plan.roles, hasLength(3));
      expect(plan.groups.single.name, 'Games');
      expect(server.keys, {_key});
      expect(server.connections, hasLength(1));
      expect(steps.last.$1, steps.last.$2);
      expect(steps.last.$2, server.asked.length);
      expect(server.asked.map((uri) => '$uri'), isNot(contains(_key)));
    });

    test('waits between two questions', () async {
      final watch = Stopwatch()..start();
      server.instead = (request) {
        if (server.asked.length < 4) return false;
        server.refuse(request, 200, 1);
        return true;
      };
      await problem(
        reader(pause: const Duration(milliseconds: 100))
            .read(_key, choose: _only),
      );
      expect(watch.elapsedMilliseconds, greaterThanOrEqualTo(290));
    });

    test('asks which one, if there are several', () async {
      (server.file['serverlist'] as List).addAll([
        {
          'virtualserver_id': '4',
          'virtualserver_name': 'Second',
          'virtualserver_status': 'online',
        },
        {
          'virtualserver_id': '5',
          'virtualserver_name': 'Off',
          'virtualserver_status': 'offline',
        },
      ]);
      List<String>? names;
      await reader().read(
        _key,
        choose: (servers) async {
          names = [for (final one in servers) one.name];
          return servers.last;
        },
      );
      expect(names, ['TeamSpeak 6 Server', 'Second']);
      expect(server.asked.last.path, startsWith('/4/'));
    });

    test('takes an empty list for what it is', () async {
      server.instead = (request) {
        if (!request.uri.path.endsWith('/channelpermlist')) return false;
        server.refuse(request, 200, 1281);
        return true;
      };
      expect((await reader().read(_key, choose: _only)).rows, isNotEmpty);
    });

    test('says what is wrong with a key', () async {
      server.instead = (request) {
        server.refuse(request, 401, 5122);
        return true;
      };
      expect(
        await problem(reader().read(_key, choose: _only)),
        contains('does not know'),
      );
      server.instead = (request) {
        server.refuse(request, 401, 5120);
        return true;
      };
      expect(
        await problem(reader().read(_key, choose: _only)),
        contains('manage'),
      );
    });

    test('never sends something that cannot be a key', () async {
      final message = await problem(
        reader().read('no key\r\nx: y', choose: _only),
      );
      expect(message, contains('not a key'));
      // People can make up their own, so say what fits.
      expect(message, contains('8 letters and numbers'));
      expect(message, isNot(contains('x: y')));
      expect(server.asked, isEmpty);
    });

    test('gives nothing if the connection breaks halfway', () async {
      server.instead = (request) {
        if (server.asked.length < 9) return false;
        request.response.detachSocket(writeHeaders: false).then((socket) {
          socket.destroy();
        });
        return true;
      };
      expect(
        await problem(reader().read(_key, choose: _only)),
        contains('stopped answering'),
      );
    });

    test('gives up on a server that says nothing', () async {
      server.instead = (request) => true;
      expect(
        await problem(
          reader(timeout: const Duration(milliseconds: 200))
              .read(_key, choose: _only),
        ),
        contains('did not answer'),
      );
    });

    test('goes to no other address', () async {
      server.instead = (request) {
        request.response.headers.set('location', '${server.address}/elsewhere');
        server.send(request, 302, null);
        return true;
      };
      expect(
        await problem(reader().read(_key, choose: _only)),
        contains('unexpected'),
      );
      expect(server.asked, hasLength(1));
    });

    test('refuses to go on without the name of the server', () async {
      final answers = <void Function(HttpRequest)>[
        (request) => server.refuse(request, 200, 1281),
        (request) => server.send(request, 200, {
          'body': <Object>[],
          'status': {'code': 0, 'message': 'ok'},
        }),
      ];
      for (final answer in answers) {
        server.instead = (request) {
          if (!request.uri.path.endsWith('/serverinfo')) return false;
          answer(request);
          return true;
        };
        expect(
          await problem(reader().read(_key, choose: _only)),
          'The server answered something unexpected.',
        );
      }
    });

    test('refuses other answers', () async {
      server.instead = (request) {
        server.send(request, 200, ['hello']);
        return true;
      };
      expect(
        await problem(reader().read(_key, choose: _only)),
        contains('unexpected'),
      );
    });

    test('stops when it is closed', () async {
      final one = reader(pause: const Duration(milliseconds: 50));
      final reading = problem(
        one.read(
          _key,
          choose: _only,
          onProgress: (done, _) {
            if (done == 2) one.close();
          },
        ),
      );
      expect(await reading, isNot('none'));
      final asked = server.asked.length;
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(server.asked, hasLength(asked));
      expect(asked, lessThan(5));
    });

    test('sends no key unencrypted to an address outside', () async {
      final looked = <String>[];
      final message = await problem(
        reader(
          address: 'http://ts.example.com',
          lookup: (host) async {
            looked.add(host);
            return [InternetAddress('192.168.0.1'), InternetAddress('8.8.8.8')];
          },
        ).read(_key, choose: _only),
      );
      expect(message, contains('not encrypted'));
      expect(looked, ['ts.example.com']);
    });

    test('sends no key to a short name that leads outside', () async {
      final message = await problem(
        reader(
          address: 'tower',
          lookup: (_) async => [InternetAddress('8.8.8.8')],
        ).read(_key, choose: _only),
      );
      expect(message, contains('not encrypted'));
    });

    test('tries every address of a name', () async {
      final port = Uri.parse(server.address).port;
      final plan = await reader(
        address: 'tower:$port',
        // The server listens on the last one only.
        lookup: (_) async => [
          InternetAddress.loopbackIPv6,
          InternetAddress('127.0.0.2'),
          InternetAddress.loopbackIPv4,
        ],
      ).read(_key, choose: _only);
      expect(plan.rows, isNotEmpty);
      expect(server.connections, hasLength(1));
    });

    test('says that it can not find a name', () async {
      for (final address in ['tower', 'ts.example.invalid']) {
        final message = await problem(
          reader(
            address: address,
            lookup: (_) async => throw const SocketException('no such host'),
          ).read(_key, choose: _only),
        );
        expect(message, contains('can’t find'), reason: address);
        expect(message, contains('192.168.1.5'), reason: address);
      }
    });

    test('says how to reach a server at home without encryption', () async {
      final port = Uri.parse(server.address).port;
      final message = await problem(
        reader(
          address: 'https://localhost:$port',
          lookup: (_) async => [InternetAddress.loopbackIPv4],
        ).read(_key, choose: _only),
      );
      expect(message, contains('http://'));
      // Only the person can choose that. The key was never sent.
      expect(server.keys, isEmpty);
    });

    test('names a web proxy as a possible cause', () async {
      server.instead = (request) {
        server.send(request, 502, 'Bad gateway');
        return true;
      };
      final port = Uri.parse(server.address).port;
      final message = await problem(
        reader(address: 'http://localhost:$port').read(_key, choose: _only),
      );
      expect(message, contains('unexpected'));
      expect(message, contains('web proxy'));
      // An IP address leads to no other machine.
      expect(
        await problem(reader().read(_key, choose: _only)),
        isNot(contains('proxy')),
      );
    });

    test('goes to the very address that was checked', () async {
      var looked = 0;
      final port = Uri.parse(server.address).port;
      final plan = await reader(
        address: 'http://ts.example.com:$port',
        lookup: (_) async {
          looked++;
          return [InternetAddress.loopbackIPv4];
        },
      ).read(_key, choose: _only);
      expect(plan.rows, isNotEmpty);
      expect(looked, 1);
    });
  });
}
