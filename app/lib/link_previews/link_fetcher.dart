import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../api/models.dart';
import '../message_body/web_link.dart';
import 'link_picture.dart';
import 'page_reader.dart';
import 'public_address.dart';

/// Why a page was not looked at. Nobody gets to see it.
class _Refused implements Exception {
  const _Refused(this.reason);

  final String reason;

  @override
  String toString() => reason;
}

typedef _Answer = ({Uri from, ContentType? type, Uint8List bytes});

/// Looks at the page behind a link that the person just sent. The page is a stranger's, and
/// so may the link be, so this keeps to what
/// `docs/decisions/0029-the-senders-app-fetches-link-previews.md` allows.
class LinkFetcher {
  const LinkFetcher({
    @visibleForTesting this.resolve = InternetAddress.lookup,
    @visibleForTesting this.connect = _connect,
    @visibleForTesting this.ownAddresses = _ownAddresses,
    @visibleForTesting this.proxyFor = HttpClient.findProxyFromEnvironment,
    @visibleForTesting this.trusted,
    @visibleForTesting this.limit = const Duration(seconds: 10),
  });

  final Future<List<InternetAddress>> Function(String host) resolve;
  final Future<Socket> Function(InternetAddress address, int port) connect;
  final Future<List<InternetAddress>> Function() ownAddresses;
  final String Function(Uri url) proxyFor;

  /// Whose certificates count. Null for those that the system trusts.
  final SecurityContext? trusted;

  /// For everything about one link together.
  final Duration limit;

  static const _maxRedirects = 3;
  static const _maxPage = 512 * 1024;
  static const _maxPicture = 5 * 1024 * 1024;

  static Future<Socket> _connect(InternetAddress address, int port) =>
      Socket.connect(address, port, timeout: const Duration(seconds: 4));

  /// If the system doesn't tell, nothing is opened.
  static Future<List<InternetAddress>> _ownAddresses() async => [
    for (final network in await NetworkInterface.list()) ...network.addresses,
  ];

  /// Null if there is nothing to show, for whatever reason.
  Future<FoundPreview?> find(Uri link, {bool withPicture = true}) async {
    // Going around a proxy could show the site an address that the person hides.
    if (proxyFor(link) != 'DIRECT') return null;
    final clock = Stopwatch()..start();
    var isOver = false;
    final client = HttpClient()
      ..autoUncompress = false
      ..userAgent = 'Mozilla/5.0 (compatible; Null9 link preview)'
      ..findProxy = ((_) => 'DIRECT')
      ..connectionFactory = (url, _, _) async {
        final socket = await _open(url);
        if (isOver) {
          socket.destroy();
          throw const _Refused('too late');
        }
        return ConnectionTask.fromSocket(Future.value(socket), socket.destroy);
      };
    try {
      final page = await _get(
        client,
        link,
        _maxPage,
        isPage: true,
      ).timeout(limit);
      final facts = await _read(page.bytes, page.type?.charset);
      if (facts == null) return null;
      Uint8List? picture;
      if (facts.picture case final address? when withPicture) {
        try {
          picture = await _picture(
            client,
            page.from,
            address,
          ).timeout(limit - clock.elapsed);
        } on Exception {
          // The words are still worth showing.
        }
      }
      return FoundPreview(
        title: facts.title,
        description: facts.description,
        picture: picture,
      );
    } on Exception {
      return null;
    } finally {
      // Whatever is still going on ends here.
      isOver = true;
      client.close(force: true);
    }
  }

  /// Beside the app, so that no page can make it stand still.
  static Future<PageFacts?> _read(Uint8List page, String? charset) =>
      Isolate.run(() => readPage(page, charset: charset));

  Future<Uint8List?> _picture(
    HttpClient client,
    Uri page,
    String address,
  ) async {
    final url = _next(page, address);
    final file = await _get(client, url, _maxPicture, isPage: false);
    return makeLinkPicture(file.bytes);
  }

  /// Where [address] leads from [page]. Never from a locked connection to an open one.
  static Uri _next(Uri page, String address) {
    final Uri next;
    try {
      next = page.resolve(address.trim());
    } on FormatException {
      throw const _Refused('not an address');
    }
    if (page.isScheme('https') && !next.isScheme('https')) {
      throw const _Refused('from https to something else');
    }
    return next;
  }

  Future<_Answer> _get(
    HttpClient client,
    Uri url,
    int limit, {
    required bool isPage,
  }) async {
    var at = url;
    for (var redirects = 0; redirects <= _maxRedirects; redirects++) {
      final fine = parseWebLink('$at');
      if (fine == null || (fine.port != 80 && fine.port != 443)) {
        throw const _Refused('an address that this does not open');
      }
      final request = await client.getUrl(fine);
      request
        ..followRedirects = false
        ..persistentConnection = false;
      request.headers
        ..set(HttpHeaders.acceptHeader, isPage ? 'text/html' : 'image/*')
        // A small packed file can hold an enormous page.
        ..set(HttpHeaders.acceptEncodingHeader, 'identity');
      final response = await request.close();
      if (const {301, 302, 303, 307, 308}.contains(response.statusCode)) {
        final to = response.headers.value(HttpHeaders.locationHeader);
        // Not read, because it could go on for ever.
        await response.listen(null).cancel();
        if (to == null) throw const _Refused('a redirect to nowhere');
        at = _next(fine, to);
        continue;
      }
      final type = response.headers.contentType;
      final isRight = isPage
          ? const {
              'text/html',
              'application/xhtml+xml',
            }.contains(type?.mimeType)
          : type?.primaryType == 'image';
      final packing = response.headers.value(HttpHeaders.contentEncodingHeader);
      if (response.statusCode != 200 ||
          !isRight ||
          (packing != null && packing != 'identity')) {
        await response.listen(null).cancel();
        throw const _Refused('not what was asked for');
      }
      final bytes = BytesBuilder(copy: false);
      await for (final part in response) {
        bytes.add(part);
        if (bytes.length < limit) continue;
        if (!isPage) throw const _Refused('too large');
        // What a page says about itself stands at its start.
        break;
      }
      final all = bytes.takeBytes();
      return (
        from: fine,
        type: type,
        bytes: all.length > limit ? Uint8List.sublistView(all, 0, limit) : all,
      );
    }
    throw const _Refused('too many redirects');
  }

  /// Connects to the very address that was checked. Asking for the name a second time could
  /// bring up another one.
  Future<Socket> _open(Uri url) async {
    final addresses = await resolve(url.host);
    final own = await ownAddresses();
    if (addresses.isEmpty ||
        !addresses.every((a) => isPublicAddress(a) && !isNearby(a, own))) {
      throw const _Refused('not a public address');
    }
    Socket? socket;
    for (final address in addresses.take(3)) {
      try {
        socket = await connect(address, url.port);
        break;
      } on SocketException {
        // Some networks have IPv6 that leads nowhere.
      }
    }
    if (socket == null) throw const _Refused('no answer');
    if (!url.isScheme('https')) return socket;
    // Closes [socket] itself if it fails.
    final securing = SecureSocket.secure(
      socket,
      host: url.host,
      context: trusted,
    );
    try {
      return await securing.timeout(limit);
    } on TimeoutException {
      // Dart can't close it before the site answers or hangs up.
      securing.then((late) => late.destroy()).ignore();
      rethrow;
    }
  }
}
