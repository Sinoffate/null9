import '../permissions/names.dart';
import '../picture_words/sent_words.dart';
import 'direct_messages.dart';

/// What a conversation is called: after the other person, by the name of the group, or
/// after the people in it.
String nameOfChat(DirectChat chat) => switch (chat) {
  DirectChat(isGroup: true, :final name) when name.isNotEmpty => name,
  DirectChat(others: []) => 'Only you',
  _ => listed([for (final person in chat.others) person.name]),
};

/// The words in the pictures of [message], which are on this device. They stay with everyone who
/// has the message, so nobody can take them out.
SentWords wordsIn(
  DirectMessage message, {
  required bool isOwn,
  Set<String> found = const {},
}) => (
  read: (fileId) async => message.words[fileId] ?? '',
  remove: null,
  isOwn: isOwn,
  found: found,
);

/// The name of someone in [chat], or who was in it. [elsewhere] knows more people.
String nameIn(
  DirectChat chat,
  String userId,
  String? Function(String) elsewhere,
) =>
    chat.others.where((one) => one.id == userId).firstOrNull?.name ??
    elsewhere(userId) ??
    'Someone';

/// What a line about [news] says. [name] answers "you" for the person themselves.
String newsText(DirectNews news, String Function(String userId) name) {
  String start(String? userId) {
    final words = userId == null ? 'The server' : name(userId);
    return words == 'you' ? 'You' : words;
  }

  final by = start(news.by);
  final about = listed([for (final id in news.about) name(id)]);
  final isBySelf = by == 'You';
  return switch (news.kind) {
    DirectNewsKind.added =>
      '$by added $about. They read what is written from now on.',
    DirectNewsKind.takenOut => '$by took $about out',
    DirectNewsKind.left => '$by left',
    DirectNewsKind.renamed =>
      news.name.isEmpty
          ? '$by took the name of the group away'
          : '$by called the group ${news.name}',
    DirectNewsKind.runsGroup =>
      '${start(news.about.firstOrNull)} can take people out of the group now',
    DirectNewsKind.deviceConfirmed =>
      isBySelf
          ? 'You have a new device. Your other device confirmed it.'
          : '$by has a new device. Their other device confirmed it.',
    DirectNewsKind.startedOver =>
      isBySelf
          ? 'You started over on a new device'
          : '$by started over on a new device. None of their devices confirmed it.',
    DirectNewsKind.deviceEnded =>
      about == 'you'
          ? 'The server ended the sign-in of a device of yours'
          : "The server ended the sign-in of a device of $about's",
    DirectNewsKind.missing =>
      isBySelf
          ? 'A message from your other device may be missing'
          : 'A message from $by may be missing',
    DirectNewsKind.gap => "Some messages can't be read on this device",
    DirectNewsKind.unreadable => "This message can't be opened on this device",
    DirectNewsKind.newerApp => 'This needs a newer version of Null9',
    DirectNewsKind.erased => 'The server erased a message here',
    DirectNewsKind.noOlder => 'Older messages are not here',
  };
}

/// What the app knows about a device, as the list in "Details" says it.
String trustText(DirectTrust trust) => switch (trust) {
  DirectTrust.verified => 'verified',
  DirectTrust.confirmed => 'confirmed by their other device',
  DirectTrust.notCompared => 'code not compared',
  DirectTrust.nobody => 'not confirmed',
  DirectTrust.returned => 'had left, and is here again',
};

String messagesText(int count) =>
    count == 1 ? 'One message' : '$count messages';

/// The most people in a group, the person themselves included.
const mostInGroup = 10;

/// The most characters in the name of a group. A longer one can't be sent.
const longestGroupName = 100;
