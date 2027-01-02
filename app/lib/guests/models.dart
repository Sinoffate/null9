import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../api/host_info.dart';
import '../api/models.dart';
import '../api/null9_api.dart';
import '../api/server_address.dart';

DateTime _time(Object? json) => DateTime.parse(json! as String).toLocal();

/// A guest in a call, as the server names them. They have no account.
@immutable
class Guest {
  const Guest({required this.name, this.guestOf, this.expiresAt});

  Guest.fromJson(Json json)
    : name = json['name'] as String,
      guestOf = json['guest_of'] as String?,
      expiresAt = switch (json['expires_at']) {
        final String time => _time(time),
        _ => null,
      };

  final String name;

  /// The id of the member who made their pass. Another guest hears of it only while that
  /// member is in the call.
  final String? guestOf;

  /// When their pass ends. Null for another guest, who isn't told.
  final DateTime? expiresAt;

  @override
  bool operator ==(Object other) =>
      other is Guest &&
      other.name == name &&
      other.guestOf == guestOf &&
      other.expiresAt == expiresAt;
  @override
  int get hashCode => Object.hash(name, guestOf, expiresAt);
}

/// What stands beside the name of a guest. The app draws it, so nobody can type it.
@immutable
class GuestSign {
  const GuestSign({this.host, this.until});

  /// The name of whoever brought them. Null if that person can't be named now.
  final String? host;

  /// When their pass ends. Null if this person isn't told.
  final DateTime? until;

  String get text => host == null ? 'Guest' : 'Guest of $host';

  /// The same within a sentence.
  String get inText => host == null ? 'guest' : 'guest of $host';

  @override
  bool operator ==(Object other) =>
      other is GuestSign && other.host == host && other.until == until;
  @override
  int get hashCode => Object.hash(host, until);
}

/// A pass for one call, as members see it. The server keeps no code that could be shown.
class GuestPass {
  const GuestPass({
    required this.id,
    required this.madeBy,
    required this.expiresAt,
    this.maxUses = 1,
    this.uses = 0,
    this.maySpeak = true,
    this.guests = const [],
  });

  GuestPass.fromJson(Json json)
    : id = json['id'] as String,
      madeBy = json['made_by'] as String,
      expiresAt = _time(json['expires_at']),
      maxUses = json['max_uses'] as int,
      uses = json['uses'] as int,
      maySpeak = json['may_speak'] as bool,
      guests = listOf(
        json['guests'],
        (guest) =>
            (id: guest['user_id'] as String, name: guest['name'] as String),
      );

  static const mostUses = 10;
  static const longest = Duration(hours: 24);

  final String id;
  final String madeBy;
  final DateTime expiresAt;
  final int maxUses;
  final int uses;
  final bool maySpeak;

  /// Those who came with it and have not left.
  final List<({String id, String name})> guests;

  bool get isUsedUp => uses >= maxUses;
}

/// The answer to making a pass. The [code] is never given again.
class NewGuestPass {
  const NewGuestPass({
    required this.pass,
    required this.code,
    this.olderApps = const [],
  });

  NewGuestPass.fromJson(Json json)
    : pass = GuestPass.fromJson(json),
      code = json['code'] as String,
      olderApps = [
        for (final id in json['older_apps'] as List? ?? const []) id as String,
      ];

  final GuestPass pass;
  final String code;

  /// The people in the call whose app doesn't show who is a guest.
  final List<String> olderApps;

  // The code is left out so that it cannot end up in a log.
  @override
  String toString() => 'NewGuestPass(${pass.id})';
}

/// The link of a pass: the server's address and a code.
@immutable
class GuestLink {
  const GuestLink(this.address, this.code);

  /// Reads a link that a page or a program gives to the app, or that someone pasted. Null for
  /// anything that is not exactly one.
  static GuestLink? read(String text) {
    final match = _link.firstMatch(text);
    if (match == null) return null;
    final (scheme, host) = (match[1]!, match[2]!);
    try {
      return GuestLink(
        ServerAddress.parse('${scheme == 'http' ? 'http' : 'https'}://$host'),
        match[3]!,
      );
    } on FormatException {
      return null;
    }
  }

  static final _link = RegExp(
    r'^(null9|https?)://([A-Za-z0-9.:[\]-]{1,260})/guest#([A-Za-z0-9_-]{16,64})$',
  );

  final ServerAddress address;
  final String code;

  /// For a browser, which keeps what stands behind the `#` to itself.
  String get link => '${address.guestPage}#$code';

  @override
  bool operator ==(Object other) =>
      other is GuestLink && other.address == address && other.code == code;
  @override
  int get hashCode => Object.hash(address, code);

  // As for [NewGuestPass].
  @override
  String toString() => 'GuestLink($address)';
}

/// What a pass is for, before someone uses it.
class GuestOffer {
  const GuestOffer({
    required this.serverName,
    required this.channelName,
    required this.madeBy,
    required this.expiresAt,
    this.maySpeak = true,
    this.isRecorded = false,
    this.isSomeoneThere = true,
    this.host = HostInfo.nothing,
  });

  GuestOffer.fromJson(Json json)
    : serverName = json['server_name'] as String,
      channelName = json['channel_name'] as String,
      madeBy = json['made_by'] as String,
      expiresAt = _time(json['expires_at']),
      maySpeak = json['may_speak'] as bool,
      isRecorded = json['is_recorded'] as bool? ?? false,
      isSomeoneThere = json['is_someone_there'] as bool? ?? true,
      host = HostInfo.read(json);

  final String serverName;
  final String channelName;

  /// The name of whoever made it.
  final String madeBy;
  final DateTime expiresAt;
  final bool maySpeak;

  /// Whether someone in the call records it now.
  final bool isRecorded;

  /// Whether a member is in the call. Nobody comes in before that.
  final bool isSomeoneThere;
  final HostInfo host;
}

/// The way in, after a pass was used.
typedef GuestEntry = ({
  String token,
  String userId,
  String sessionId,
  String channelId,
  DateTime expiresAt,
});

/// The use of a pass on this device, from joining until it ends.
@immutable
class GuestStay {
  const GuestStay({
    required this.address,
    required this.token,
    required this.userId,
    required this.sessionId,
    required this.channelId,
    required this.expiresAt,
    required this.serverName,
    required this.channelName,
    required this.madeBy,
    required this.name,
    this.maySpeak = true,
  });

  final ServerAddress address;
  final String token;
  final String userId;
  final String sessionId;
  final String channelId;
  final DateTime expiresAt;
  final String serverName;
  final String channelName;

  /// The name of whoever made the pass.
  final String madeBy;

  /// What this person called themselves.
  final String name;

  /// Whether the pass lets them speak at all.
  final bool maySpeak;

  /// For the system's key store, with the [key] of this device for the call.
  String encode(String? key) => jsonEncode({
    'address': '$address',
    'token': token,
    'user_id': userId,
    'session_id': sessionId,
    'channel_id': channelId,
    'expires_at': expiresAt.toUtc().toIso8601String(),
    'server_name': serverName,
    'channel_name': channelName,
    'made_by': madeBy,
    'name': name,
    'may_speak': maySpeak,
    'key': ?key,
  });

  /// Null if [text] was not written by [encode].
  static (GuestStay, String? key)? decode(String text) {
    try {
      final json = jsonDecode(text) as Json;
      return (
        GuestStay(
          address: ServerAddress.parse(json['address'] as String),
          token: json['token'] as String,
          userId: json['user_id'] as String,
          sessionId: json['session_id'] as String,
          channelId: json['channel_id'] as String,
          expiresAt: _time(json['expires_at']),
          serverName: json['server_name'] as String,
          channelName: json['channel_name'] as String,
          madeBy: json['made_by'] as String,
          name: json['name'] as String,
          maySpeak: json['may_speak'] as bool,
        ),
        json['key'] as String?,
      );
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  // The token is left out so that it cannot end up in a log.
  @override
  String toString() => 'GuestStay($address)';
}

/// What the server answers to a guest. Each call throws an [ApiException] when it does not
/// work out.
abstract interface class GuestApi {
  /// Needs no token, and uses nothing up.
  Future<GuestOffer> look(String code);

  /// Uses the pass once.
  Future<GuestEntry> join(String code, String name);

  /// Access to the media server for the call of the pass.
  Future<CallGrant> call();

  /// The picture of someone in the call. It is untrusted.
  Future<Uint8List> readPicture(String pictureId);

  /// The use of the pass is not given back.
  Future<void> leave();
}
