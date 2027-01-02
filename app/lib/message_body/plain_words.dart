import '../api/models.dart';
import '../screens/mentions.dart';
import '../times/read_moments.dart';
import 'spoilers.dart';

/// [text] of a message for where only plain words can stand, such as a notification: with the
/// names behind its mentions, its times, and "[Spoiler]" in place of what its author hid.
/// Without [triesLater], times are in UTC and spoilers stay as they are typed.
String plainWords(
  String text,
  String? Function(String id)? nameOf, {
  required bool triesLater,
}) {
  // First, because bars in a name would end a spoiler early.
  final shown = triesLater ? withoutSpoilers(text) : text;
  return readMoments(
    nameOf == null ? shown : readMentions(shown, nameOf),
    isLocal: triesLater,
  );
}

/// The name of [file] for where nobody can open it. A hidden picture's name can tell what is
/// on it.
String plainName(SharedFile file, {required bool triesLater}) =>
    triesLater && file.spoiler != null ? hiddenSpoiler : file.name;
