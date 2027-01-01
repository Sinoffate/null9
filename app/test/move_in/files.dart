import 'dart:convert';
import 'dart:io';

typedef Json = Map<String, dynamic>;

/// What a real TeamSpeak server of this version answered, shortened. Permissions are kept
/// as one object for each group and channel.
Json teamSpeakFile(int version) => jsonDecode(
  File('test/move_in/files/teamspeak-$version.json').readAsStringSync(),
) as Json;

/// The answers of `servergrouppermlist` and `channelpermlist` as TeamSpeak writes them.
List<Json> permissionList(Json permissions) => [
  for (final MapEntry(:key, :value) in permissions.entries)
    {
      'permsid': key,
      'permvalue': '$value',
      'permnegated': '0',
      'permskip': '0',
    },
];
