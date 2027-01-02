import 'package:flutter/widgets.dart' show StringCharacters;

import '../ai/models.dart';
import '../state/session.dart';

const _longest = 200;

// Control characters, and the ones that change the direction of text around them.
// Someone could use those to make a notification look like a different one.
final _unsafe = RegExp(
  '[\\u0000-\\u001f\\u007f-\\u009f\\u061c\\u200e\\u200f\\u2028-\\u202e\\u2066-\\u2069]+',
);
final _spaces = RegExp(r'\s+');

/// Text from other people, made safe and short enough for a notification.
String noticeText(String text) {
  final line = text.replaceAll(_unsafe, ' ').replaceAll(_spaces, ' ').trim();
  final characters = line.characters;
  if (characters.length <= _longest) return line;
  return '${characters.take(_longest - 1)}…';
}

String noticeTitle(ArrivedMessage arrival) {
  final author = arrival.message.kind == MessageKind.aiAnswer
      ? 'The AI answered'
      : noticeText(arrival.message.authorName);
  final channel = noticeText(arrival.channel.name);
  final server = noticeText(arrival.serverName);
  final place = arrival.message.threadRootId == null
      ? '#$channel'
      : 'thread in #$channel';
  return '$author · $place · $server';
}

/// What says that someone went live while others can see the screen, or on a locked phone.
const someoneIsLive = 'Someone you follow is live';

/// The same for a planned stream that the person asked about.
const someoneStreams = 'Someone is live';

String liveTitle(ArrivedMessage stream) =>
    '${noticeText(stream.message.authorName)} is live';

String livePlace(ArrivedMessage stream) =>
    'In ${noticeText(stream.channel.name)}';

/// The title of the stream, if it has one, and where it is.
String liveText(ArrivedMessage stream) {
  final title = noticeText(stream.message.body);
  final place = livePlace(stream);
  return title.isEmpty ? place : '$title. $place';
}
