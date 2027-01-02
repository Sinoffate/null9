import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/link_previews/link_fetcher.dart';
import 'package:null9/link_previews/link_picture.dart';
import 'package:null9/profiles/picture_format.dart';

import '../profiles/drawings.dart';

/// Each stands for a web server on this device, so that every check of addresses is real.
const _site = '1.1.1.1', _other = '9.9.9.9';

void main() {
  // The tests of Flutter would answer every request themselves.
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  late HttpServer server;
  late Future<void> Function(HttpRequest request) answer;
  final asked = <String>[];
  final headers = <HttpHeaders>[];
  final connected = <String>[];
  late Map<String, List<String>> names;
  late int resolved;

  setUp(() async {
    for (final list in [asked, headers, connected]) {
      list.clear();
    }
    resolved = 0;
    names = {
      'a.example': [_site],
      'b.example': [_other],
    };
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.autoCompress = false;
    server.listen((request) async {
      asked.add('${request.headers.host}${request.uri}');
      headers.add(request.headers);
      try {
        await answer(request);
        await request.response.close();
      } on Exception {
        // The app hung up.
      }
    });
    addTearDown(() => server.close(force: true));
  });

  LinkFetcher fetcher({
    Duration limit = const Duration(seconds: 10),
    String proxy = 'DIRECT',
    List<String> own = const [],
    int? port,
    SecurityContext? trusted,
  }) => LinkFetcher(
    resolve: (name) async {
      resolved++;
      return [
        for (final address in names[name] ?? [name]) InternetAddress(address),
      ];
    },
    connect: (address, wanted) {
      connected.add('${address.address}:$wanted');
      return Socket.connect(server.address, port ?? server.port);
    },
    ownAddresses: () async => [for (final one in own) InternetAddress(one)],
    proxyFor: (_) => proxy,
    trusted: trusted,
    limit: limit,
  );

  Future<FoundPreview?> find(String link) => fetcher().find(Uri.parse(link));

  Future<void> page(HttpRequest request, [String more = '']) async {
    request.response.headers.contentType = ContentType.html;
    request.response.write('<title>Peaks</title>$more');
  }

  Future<void> redirect(HttpRequest request, String to) async {
    request.response
      ..statusCode = 302
      ..headers.set('location', to);
  }

  /// A page with the picture /p, for which [picture] answers.
  Future<void> withPicture(
    HttpRequest request,
    Future<void> Function(HttpResponse response) picture,
  ) => request.uri.path == '/p'
      ? picture(request.response)
      : page(request, '<meta property="og:image" content="/p">');

  test('brings the words and a small new picture', () async {
    answer = (request) => withPicture(request, (response) async {
      response.headers.contentType = ContentType('image', 'png');
      response.add(stillPicture);
    });
    final found = (await find('http://a.example/x'))!;
    expect(found.title, 'Peaks');
    final picture = readBackdrop(found.picture!)!;
    expect((picture.width, picture.height), (240, 240));
    expect(found.picture, isNot(stillPicture));
    expect(asked, ['a.example/x', 'a.example/p']);
    // To the address that was checked, which was looked up once for each connection.
    expect(connected, ['$_site:80', '$_site:80']);
    expect(resolved, 2);
  });

  test('says nothing about the person', () async {
    answer = (request) {
      request.response.cookies.add(Cookie('who', '1'));
      return withPicture(request, (_) async {});
    };
    await find('http://a.example/x#here');
    expect(asked, hasLength(2));
    for (final sent in headers) {
      final names = <String>[];
      sent.forEach((name, _) => names.add(name));
      expect(names..sort(), [
        'accept',
        'accept-encoding',
        'connection',
        'host',
        'user-agent',
      ]);
      expect(
        sent.value('user-agent'),
        'Mozilla/5.0 (compatible; Null9 link preview)',
      );
    }
  });

  test('refuses private addresses, however they are written', () async {
    answer = page;
    names.addAll({
      'router.example': ['192.168.1.1'],
      'mapped.example': ['::ffff:127.0.0.1'],
      // One that is fine does not help.
      'both.example': [_site, '10.0.0.1'],
      'none.example': [],
    });
    for (final link in [
      'http://127.0.0.1/',
      'http://[::1]/',
      'http://169.254.169.254/latest/meta-data/',
      'http://router.example/',
      'http://mapped.example/',
      'http://both.example/',
      'http://none.example/',
    ]) {
      expect(await find(link), isNull, reason: link);
    }
    expect(connected, isEmpty);
  });

  test(
    'looks names up as the system does, so no way of writing helps',
    () async {
      for (final link in ['http://localhost/', 'http://127.1/']) {
        expect(await const LinkFetcher().find(Uri.parse(link)), isNull);
      }
    },
  );

  test('refuses devices in the same network', () async {
    answer = page;
    names['nas.example'] = ['2a00:1:2:3::99'];
    names['door.example'] = ['8.8.4.7'];
    final beside = fetcher(own: ['2a00:1:2:3::10', '8.8.4.200']);
    for (final link in ['http://nas.example', 'http://door.example']) {
      expect(await beside.find(Uri.parse(link)), isNull);
      expect(connected, isEmpty);
      expect(await find(link), isNotNull);
      connected.clear();
    }
  });

  test('opens nothing if the system does not name its addresses', () async {
    answer = page;
    final blind = LinkFetcher(
      resolve: (_) async => [InternetAddress(_site)],
      connect: (_, _) => fail('connected'),
      ownAddresses: () => throw const SocketException('not allowed'),
      proxyFor: (_) => 'DIRECT',
    );
    expect(await blind.find(Uri.parse('http://a.example')), isNull);
  });

  test('leaves the picture alone if it is not wanted', () async {
    answer = (request) => withPicture(request, (_) async {});
    final found = await fetcher().find(
      Uri.parse('http://a.example/x'),
      withPicture: false,
    );
    expect((found!.title, found.picture), ('Peaks', null));
    expect(asked, ['a.example/x']);
  });

  test(
    'refuses redirects and pictures that lead to private addresses',
    () async {
      names['router.example'] = ['192.168.1.1'];
      for (final to in ['http://10.0.0.1/', 'http://router.example/reboot']) {
        answer = (request) => redirect(request, to);
        expect(await find('http://a.example'), isNull);
        answer = (request) =>
            page(request, '<meta property="og:image" content="$to">');
        expect((await find('http://a.example'))!.picture, isNull);
      }
      expect(connected.toSet(), {'$_site:80'});
    },
  );

  test('checks a name again when a redirect leads back to it', () async {
    answer = (request) {
      names['a.example'] = ['127.0.0.1'];
      return redirect(request, '/again');
    };
    expect(await find('http://a.example'), isNull);
    expect(asked, ['a.example/']);
  });

  test('follows three redirects and no more', () async {
    var left = 3;
    answer = (request) => left-- > 0
        ? redirect(request, 'http://${left.isEven ? 'b' : 'a'}.example/$left')
        : page(request);
    expect(await find('http://a.example'), isNotNull);
    expect(asked, hasLength(4));
    left = 4;
    asked.clear();
    expect(await find('http://a.example'), isNull);
    expect(asked, hasLength(4));
  });

  test('opens web addresses on the usual ports only', () async {
    answer = page;
    for (final link in [
      'http://a.example:8080/',
      'http://a.example:22/',
      'http://name:password@a.example/',
    ]) {
      expect(await find(link), isNull, reason: link);
    }
    for (final to in [
      'file:///etc/passwd',
      'ftp://a.example/',
      'http://a.example:25/',
      'http://me@b.example/',
      'http://',
    ]) {
      connected.clear();
      answer = (request) => redirect(request, to);
      expect(await find('http://a.example'), isNull, reason: to);
      expect(connected, hasLength(1), reason: to);
    }
  });

  test('gives up on slow and endless answers', () async {
    final quick = fetcher(limit: const Duration(milliseconds: 400));
    final clock = Stopwatch()..start();
    answer = (_) => Future.delayed(const Duration(seconds: 5));
    expect(await quick.find(Uri.parse('http://a.example')), isNull);
    // A little at a time, for ever.
    answer = (request) async {
      request.response
        ..headers.contentType = ContentType.html
        ..bufferOutput = false;
      while (clock.elapsed < const Duration(seconds: 5)) {
        request.response.write(' ');
        await request.response.flush();
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    };
    expect(await quick.find(Uri.parse('http://a.example')), isNull);
    expect(clock.elapsed, lessThan(const Duration(seconds: 3)));

    // The words stay if only the picture is slow.
    answer = (request) =>
        withPicture(request, (_) => Future.delayed(const Duration(seconds: 5)));
    final found = await quick.find(Uri.parse('http://a.example'));
    expect((found!.title, found.picture), ('Peaks', null));
  });

  test('reads only the start of a page, and no large picture', () async {
    var sent = 0;
    var picture = 'nothing yet';
    // Without the server of Dart, which goes on as if nothing happened once the app hangs up.
    final endless = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(endless.close);
    endless.listen((socket) {
      var isOpen = true;
      socket.done.ignore();
      socket.listen(
        (request) async {
          final isPage = !latin1.decode(request).startsWith('GET /p');
          socket.write(
            'HTTP/1.1 200 OK\r\nContent-Type: ${isPage ? 'text/html' : 'image/png'}'
            '\r\n\r\n',
          );
          if (isPage) {
            socket.write(
              '<title>Peaks</title><meta property="og:image" content="/p">',
            );
          }
          sent = 0;
          while (isOpen && sent < 200 * 1024 * 1024) {
            socket.add(Uint8List(64 * 1024));
            sent += 64 * 1024;
            try {
              await socket.flush();
            } on Exception {
              break;
            }
          }
          if (!isPage) picture = sent < 50 * 1024 * 1024 ? 'cut off' : 'read';
        },
        onDone: () => isOpen = false,
        onError: (_) => isOpen = false,
      );
    });
    final found = await fetcher(port: endless.port)
        .find(Uri.parse('http://a.example'));
    expect((found!.title, found.picture), ('Peaks', null));
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(picture, 'cut off');
  });

  test('takes nothing but pages and pictures', () async {
    for (final type in ['application/json', 'image/png', 'text/plain']) {
      answer = (request) async {
        request.response.headers.contentType = ContentType.parse(type);
        request.response.write('<title>Peaks</title>');
      };
      expect(await find('http://a.example'), isNull, reason: type);
    }
    answer = (request) async {
      request.response.statusCode = 404;
      await page(request);
    };
    expect(await find('http://a.example'), isNull);
    // Packed, which could unpack to anything.
    answer = (request) async {
      request.response.headers
        ..contentType = ContentType.html
        ..set('content-encoding', 'gzip');
      request.response.add(gzip.encode(utf8.encode('<title>Peaks</title>')));
    };
    expect(await find('http://a.example'), isNull);
  });

  test('shows no picture of the wrong kind', () async {
    final enormous = Uint8List.fromList(stillPicture);
    ByteData.sublistView(enormous)
      ..setUint32(16, 60000)
      ..setUint32(20, 60000);
    for (final (type, file) in [
      (
        'image/svg+xml',
        utf8.encode('<svg xmlns="http://www.w3.org/2000/svg"/>'),
      ),
      ('image/png', utf8.encode('<script>')),
      ('image/png', stillPicture.sublist(0, 60)),
      ('image/png', enormous),
      ('text/html', stillPicture),
      ('image/png', writeBackdrop(Uint8List(4), 1, 1, bits: 0)),
    ]) {
      answer = (request) => withPicture(request, (response) async {
        response.headers.contentType = ContentType.parse(type);
        response.add(file);
      });
      final found = (await find('http://a.example'))!;
      expect(found.picture, isNull, reason: '$type, ${file.length} bytes');
    }
  });

  test('never goes around a proxy', () async {
    answer = page;
    final behind = fetcher(proxy: 'PROXY 10.0.0.2:3128');
    expect(await behind.find(Uri.parse('http://a.example')), isNull);
    expect(resolved, 0);
    expect(connected, isEmpty);
  });

  group('over https', () {
    late HttpServer locked;
    late SecurityContext trusted;

    setUpAll(() async {
      final folder = await Directory.systemTemp.createTemp('null9-');
      addTearDown(() => folder.delete(recursive: true));
      final (key, certificate) = ('${folder.path}/key', '${folder.path}/cert');
      final made = await Process.run('openssl', [
        ...['req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '1'],
        ...['-keyout', key, '-out', certificate, '-subj', '/CN=a.example'],
        ...['-addext', 'subjectAltName=DNS:a.example'],
      ]);
      expect(made.exitCode, 0, reason: '${made.stderr}');
      trusted = SecurityContext()..setTrustedCertificates(certificate);
      locked = await HttpServer.bindSecure(
        InternetAddress.loopbackIPv4,
        0,
        SecurityContext()
          ..useCertificateChain(certificate)
          ..usePrivateKey(key),
      );
      locked.listen((request) async {
        asked.add('${request.headers.host}${request.uri}');
        await answer(request);
        await request.response.close();
      });
      addTearDown(() => locked.close(force: true));
    });

    Future<FoundPreview?> findLocked(String link, {bool trusts = true}) =>
        fetcher(
          port: locked.port,
          trusted: trusts ? trusted : null,
        ).find(Uri.parse(link));

    test('the certificate has to fit the name', () async {
      answer = page;
      expect((await findLocked('https://a.example/x'))!.title, 'Peaks');
      expect(asked, ['a.example/x']);
      expect(connected, ['$_site:443']);
      expect(await findLocked('https://b.example/x'), isNull);
      expect(await findLocked('https://a.example/x', trusts: false), isNull);
      expect(asked, hasLength(1));
    });

    test('gives up on a site that never finishes the handshake', () async {
      final silent = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(silent.close);
      silent.listen((socket) => socket.listen(null));
      final clock = Stopwatch()..start();
      final quick = fetcher(
        port: silent.port,
        limit: const Duration(milliseconds: 400),
      );
      expect(await quick.find(Uri.parse('https://a.example')), isNull);
      expect(clock.elapsed, lessThan(const Duration(seconds: 3)));
    });

    test('nothing leads from there to an open connection', () async {
      answer = (request) => redirect(request, 'http://a.example/');
      expect(await findLocked('https://a.example'), isNull);
      answer = (request) => page(
        request,
        '<meta property="og:image" content="http://a.example/p">',
      );
      expect((await findLocked('https://a.example'))!.picture, isNull);
      expect(connected, ['$_site:443', '$_site:443']);
    });
  });

  test('a picture has its shape, and white where it is see-through', () async {
    final clear = writeStill(plain(stillSide, const [0, 0, 0, 0]));
    final small = readBackdrop((await makeLinkPicture(clear))!)!;
    expect(small.pixels.sublist(0, 4), [252, 252, 252, 255]);
    final wide = Uint8List(1000 * 100 * 4)..fillRange(0, 1000 * 100 * 4, 255);
    final made = readBackdrop(
      (await makeLinkPicture(writeBackdrop(wide, 1000, 100, bits: 0)))!,
    )!;
    expect((made.width, made.height), (420, 42));
  });
}
