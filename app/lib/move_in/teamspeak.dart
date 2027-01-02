import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../api/models.dart';
import 'plan.dart';
import 'teamspeak_plan.dart';

/// Where the questions for a TeamSpeak server go.
class TeamSpeakAddress {
  const TeamSpeakAddress._(this.host, this.port, {required this.isEncrypted});

  /// Reads what a person types. Without `http` or `https` it is encrypted, except for an
  /// address in the home network, or a name that only such a network has. Throws a [MoveException] that says what to type.
  factory TeamSpeakAddress.parse(String typed) {
    const problem = MoveException(
      'Type the address of the TeamSpeak server, like ts.example.com or '
      '192.168.1.5.',
    );
    final match = RegExp(
      r'^(?:(https?)://)?(\[[0-9a-fA-F:.]+\]|[A-Za-z0-9._-]+)(?::(\d{1,5}))?/?$',
      caseSensitive: false,
    ).firstMatch(typed.trim());
    if (match == null) throw problem;
    final host = match[2]!.replaceAll(RegExp(r'[\[\]]'), '');
    final literal = InternetAddress.tryParse(host);
    if (match[2]!.startsWith('[') && literal == null) throw problem;
    final isEncrypted = switch (match[1]?.toLowerCase()) {
      'https' => true,
      'http' => false,
      _ => !(literal == null ? _isHomeName(host) : isAtHome(literal)),
    };
    final port = match[3] == null
        ? (isEncrypted ? 10443 : 10080)
        : int.parse(match[3]!);
    if (port == 0 || port > 65535) throw problem;
    return TeamSpeakAddress._(host, port, isEncrypted: isEncrypted);
  }

  final String host;
  final int port;
  final bool isEncrypted;

  /// Where it leads is still checked before a key goes there.
  static bool _isHomeName(String host) =>
      !host.contains('.') ||
      RegExp(
        r'\.(local|lan|home|internal|localdomain|home\.arpa)$',
        caseSensitive: false,
      ).hasMatch(host);
}

/// Whether an address is this device or in a home network, by the ranges reserved for that.
/// Those that internet providers share between customers are not.
bool isAtHome(InternetAddress address) {
  var bytes = address.rawAddress;
  if (bytes.length == 16) {
    final isOldInNew =
        bytes.take(10).every((byte) => byte == 0) &&
        bytes[10] == 0xFF &&
        bytes[11] == 0xFF;
    if (!isOldInNew) {
      return address.isLoopback ||
          bytes[0] & 0xFE == 0xFC ||
          bytes[0] == 0xFE && bytes[1] & 0xC0 == 0x80;
    }
    bytes = Uint8List.sublistView(bytes, 12);
  }
  return switch (bytes) {
    [10 || 127, ...] => true,
    [172, final second, ...] => second >= 16 && second <= 31,
    [192, 168, ...] => true,
    _ => false,
  };
}

/// One of the servers that a TeamSpeak program runs.
class TeamSpeakServer {
  const TeamSpeakServer(this.id, this.name);

  final int id;
  final String name;
}

/// Asks a TeamSpeak server for its channels, groups and permissions, over the web query of
/// TeamSpeak 3 and 6. Use it for one [read].
class TeamSpeakReader {
  TeamSpeakReader(
    this.address, {
    this.pause = const Duration(seconds: 1),
    this.timeout = const Duration(seconds: 15),
    Future<List<InternetAddress>> Function(String host)? lookup,
  }) : _lookup = lookup ?? InternetAddress.lookup;

  final TeamSpeakAddress address;

  /// Between two questions. After 10 in 3 seconds TeamSpeak stops answering this address for
  /// 10 minutes, and it already gets there with half a second.
  final Duration pause;
  final Duration timeout;
  final Future<List<InternetAddress>> Function(String host) _lookup;

  HttpClient? _client;
  bool _isClosed = false;
  bool _hasAnswered = false;

  static const _largest = 4 * 1024 * 1024;

  /// The commands that need `scope=manage` are those for groups.
  static const keyCommand = 'apikeyadd scope=manage lifetime=1';

  /// Sets a key of `scope=manage` when a TeamSpeak 6 server starts.
  static const keyVariable = 'TSSERVER_QUERY_ADMIN_API_KEY';

  /// Stops, and forgets what was read. What is being read ends with a [MoveException].
  void close() {
    _isClosed = true;
    _client?.close(force: true);
  }

  /// Reads everything and works out what it becomes here. It only asks, and changes nothing
  /// there. The [key] is kept nowhere: it is gone once this is done.
  ///
  /// [choose] picks one if there are several servers. [onProgress] is told how many questions
  /// are answered, and how many there will be.
  Future<MovePlan> read(
    String key, {
    required Future<TeamSpeakServer> Function(List<TeamSpeakServer>) choose,
    void Function(int done, int all)? onProgress,
  }) async {
    // Dart puts a value that can't be in a header into its error, so check it first.
    if (!RegExp(r'^[A-Za-z0-9_+/=-]{8,200}$').hasMatch(key)) {
      throw const MoveException(
        'That is not a key that Null9 can use. It takes at least 8 letters and '
        'numbers, without spaces.',
      );
    }
    try {
      final client = await _connect();
      if (_isClosed) throw const MoveException('Stopped.');
      return await _readAll(
        (path) => _ask(client, key, path),
        choose,
        onProgress,
      );
    } on MoveException {
      rethrow;
    } on FormatException {
      throw await _unexpected();
    } on TypeError {
      throw await _unexpected();
    } on HandshakeException {
      throw await _noWay(
        'The connection to this server can’t be trusted. Its certificate is '
        'missing, too old or for another address.',
      );
    } on TimeoutException {
      throw await _silence();
    } on IOException {
      throw await _silence();
    } finally {
      close();
    }
  }

  Future<MoveException> _unexpected() async {
    const what = 'The server answered something unexpected.';
    return _hasAnswered ? const MoveException(what) : await _noWay(what);
  }

  Future<MoveException> _silence() async => _isClosed
      ? const MoveException('Stopped.')
      : _hasAnswered
      ? const MoveException(
          'The server stopped answering. It may take a break of 10 minutes. '
          'Nothing was made here.',
        )
      : await _noWay(
          'The server did not answer on port ${address.port}. Check the '
          'address, and that its web query is on.',
        );

  /// Says [what] went wrong before the first answer, and what to try if it is the name.
  Future<MoveException> _noWay(String what) async {
    if (_isClosed) return const MoveException('Stopped.');
    if (InternetAddress.tryParse(address.host) != null) {
      return MoveException(what);
    }
    List<InternetAddress> found;
    try {
      found = await _lookup(address.host).timeout(timeout);
    } on Exception {
      found = const [];
    }
    if (found.isEmpty) {
      return const MoveException(
        'This device can’t find a server of that name. Type its IP address, '
        'like 192.168.1.5.',
      );
    }
    final hint = address.isEncrypted && found.every(isAtHome)
        ? ' At home you can also type http:// in front of it, without '
              'encryption.'
        : '';
    return MoveException(
      '$what If the name leads to a web proxy, type the IP address of the '
      'machine that TeamSpeak runs on.$hint',
    );
  }

  Future<HttpClient> _connect() async {
    final client = HttpClient()
      ..connectionTimeout = timeout
      // More than one counts as an attack there.
      ..maxConnectionsPerHost = 1
      ..userAgent = 'Null9';
    _client = client;
    if (address.isEncrypted) return client;
    final found = await _lookup(address.host).timeout(timeout);
    if (found.isEmpty || !found.every(isAtHome)) {
      throw const MoveException(
        'This connection is not encrypted, so the key could be read on its '
        'way. Outside your home network, use an address with https, or do '
        'this from the network of the server.',
      );
    }
    // Go to an address that was checked. Looking it up again could give another one.
    return client
      ..findProxy = ((_) => 'DIRECT')
      ..connectionFactory = (uri, _, _) async =>
          ConnectionTask.fromSocket(_firstOf(found, uri.port), () {});
  }

  /// A name can have several addresses, and the server may listen on only one of them.
  Future<Socket> _firstOf(List<InternetAddress> found, int port) async {
    final each = timeout ~/ found.length;
    SocketException? problem;
    for (final one in found) {
      if (_isClosed) break;
      try {
        final socket = await Socket.connect(one, port, timeout: each);
        if (!_isClosed) return socket;
        socket.destroy();
      } on SocketException catch (error) {
        problem = error;
      }
    }
    throw problem ?? const SocketException.closed();
  }

  /// The list that a command answers with.
  Future<List<Json>> _ask(HttpClient client, String key, String path) async {
    final uri = Uri.parse(
      '${address.isEncrypted ? 'https' : 'http'}://'
      '${address.host.contains(':') ? '[${address.host}]' : address.host}'
      ':${address.port}/$path',
    );
    final (status, bytes) = await () async {
      final request = await client.getUrl(uri);
      request
        ..followRedirects = false
        ..headers.set('x-api-key', key);
      final response = await request.close();
      final bytes = BytesBuilder(copy: false);
      await for (final part in response) {
        bytes.add(part);
        if (bytes.length > _largest) throw const FormatException('too long');
      }
      return (response.statusCode, bytes.takeBytes());
    }().timeout(timeout);
    if (status != HttpStatus.ok && status != HttpStatus.unauthorized) {
      throw const FormatException('not an answer');
    }
    final json = jsonDecode(utf8.decode(bytes)) as Json;
    _hasAnswered = true;
    // Its own words are not shown: they could be anything.
    return switch ((json['status'] as Json)['code'] as int) {
      0 when status == HttpStatus.ok => (json['body'] as List).cast<Json>(),
      // Nothing found.
      1281 => const [],
      5120 => throw const MoveException(
        'This key may not read the groups. It needs scope=manage.',
      ),
      5122 => throw const MoveException(
        'The server does not know this key. It may have run out, or be for '
        'another server on the same machine.',
      ),
      final code => throw MoveException(
        'The server refused to answer (error $code).',
      ),
    };
  }

  Future<MovePlan> _readAll(
    Future<List<Json>> Function(String path) ask,
    Future<TeamSpeakServer> Function(List<TeamSpeakServer>) choose,
    void Function(int done, int all)? onProgress,
  ) async {
    var done = 0;
    var all = 5;
    Future<List<Json>> next(String path) async {
      if (done > 0) await Future<void>.delayed(pause);
      if (_isClosed) throw const MoveException('Stopped.');
      final answer = await ask(path);
      done++;
      onProgress?.call(done, all);
      return answer;
    }

    final servers = [
      for (final one in await next('serverlist'))
        if (one['virtualserver_status'] == 'online')
          TeamSpeakServer(
            int.parse(one['virtualserver_id'] as String),
            one['virtualserver_name'] as String,
          ),
    ];
    if (servers.isEmpty) {
      throw const MoveException('No server is running at this address.');
    }
    final server = servers.length == 1 ? servers.first : await choose(servers);
    final at = server.id;
    // There is more in it, like the password of the server, scrambled. Keep only these.
    final info =
        (await next('$at/serverinfo')).firstOrNull ??
        (throw const FormatException('no name'));
    final about = {
      for (final name in const [
        'virtualserver_name',
        'virtualserver_default_server_group',
      ])
        name: info[name],
    };
    final channels = await next('$at/channellist?-topic&-flags&-voice&-limits');
    final groups = await next('$at/servergrouplist');
    final people = [
      for (final group in groups)
        if (isForPeople(group)) int.parse(group['sgid'] as String),
    ];
    final ids = [for (final one in channels) int.parse(one['cid'] as String)];
    all += people.length + ids.length;
    final channelGroups = await next('$at/channelgrouplist');
    return planFromTeamSpeak(
      TeamSpeakAnswers(
        server: about,
        channels: channels,
        groups: groups,
        channelGroups: channelGroups,
        groupPermissions: {
          for (final id in people)
            '$id': await next('$at/servergrouppermlist?sgid=$id&-permsid'),
        },
        channelPermissions: {
          for (final id in ids)
            '$id': await next('$at/channelpermlist?cid=$id&-permsid'),
        },
      ),
    );
  }
}
