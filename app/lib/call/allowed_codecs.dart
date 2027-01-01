import 'media_gate.dart';
import 'share_support.dart';

/// Leaves only the codecs in [sdp], which describes a connection, that
/// [isAllowedCodec] names, and the resending of their packets. The media library then
/// agrees on nothing else, so it never sets up a decoder for anything else either.
///
/// A dishonest server may write it so that the media library reads it differently from
/// us. So this keeps a codec only if a line in the usual form names it, and drops every
/// other line about codecs.
///
/// [newerIn] has the parts, counted from 0, in which a share that someone watches arrives.
/// Only those may have the formats [newer] too.
String withAllowedCodecs(
  String sdp, {
  Set<int> newerIn = const {},
  Set<ShareFormat>? newer,
}) {
  final parts = <List<String>>[[]];
  // As the media library splits them.
  for (final line in sdp.split(RegExp('[\r\n]+'))) {
    if (line.startsWith('m=')) parts.add([]);
    if (line.isNotEmpty) parts.last.add(line);
  }
  return [
    ...parts.first,
    for (final (place, part) in parts.skip(1).indexed)
      ..._onlyAllowed(
        part,
        newerIn.contains(place) ? newer ?? ShareFormat.playedHere : const {},
      ),
  ].map((line) => '$line\r\n').join();
}

Iterable<String> _onlyAllowed(List<String> part, Set<ShareFormat> newer) {
  final heading = part.first.split(' ');
  final kind = switch (heading.first) {
    'm=audio' => 'audio',
    'm=video' => 'video',
    _ => null,
  };
  // Such as the part for data. The media library refuses kinds that it doesn't know.
  if (kind == null) return part;
  if (heading.length < 4) throw FormatException('Not a codec list', part.first);

  final names = <String, Set<String>>{};
  final resends = <String, Set<String>>{};
  for (final line in part) {
    if (_name.firstMatch(line) case final name?) {
      (names[name[1]!] ??= {}).add(name[2]!);
    }
    if (_resends.firstMatch(line) case final resent?) {
      (resends[resent[1]!] ??= {}).add(resent[2]!);
    }
  }
  bool isAllowed(String number) => switch (names[number]?.toList()) {
    [final name] => isAllowedCodec(
      '$kind/${name.split('/').first}',
      newer: newer,
    ),
    _ => false,
  };
  bool isResending(String number) => switch ((
    names[number]?.toList(),
    resends[number]?.toList(),
  )) {
    ([final name], [final resent]) =>
      kind == 'video' && name.toLowerCase() == 'rtx/90000' && isAllowed(resent),
    _ => false,
  };

  final numbers = heading.skip(3);
  final kept = {
    for (final number in numbers)
      if (isAllowed(number) || isResending(number)) number,
  };
  // A part can't be empty, nor be left out. The media library declines one in which it
  // knows no codec.
  final listed = kept.isEmpty ? {'96'} : kept;
  return [
    [...heading.take(3), ...listed].join(' '),
    if (kept.isEmpty) 'a=rtpmap:96 none/90000',
    for (final line in part.skip(1))
      if (_aboutCodec.firstMatch(line) case final about?) ...[
        if (about[2] == '*' || kept.contains(about[2]))
          if (about[1] != 'rtpmap' || _name.hasMatch(line)) line,
      ] else
        line,
  ];
}

final _name = RegExp(r'^a=rtpmap:([1-9]\d{0,2}) ([\w.-]+/\d+(?:/\d+)?)$');
final _resends = RegExp(
  r'^a=fmtp:([1-9]\d{0,2}) (?:.*;)?\s*apt=(\d+)\s*(?:;|$)',
);

/// Every line that the media library could take for one about a codec.
final _aboutCodec = RegExp(
  r'^a=(rtpmap|fmtp|rtcp-fb|packetization)\b:?\s*(\S*)',
  caseSensitive: false,
);
