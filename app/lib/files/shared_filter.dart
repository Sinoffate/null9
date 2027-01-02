import 'package:flutter/foundation.dart';

import '../api/models.dart';

final _picture = RegExp(r'\.(jpe?g|png|gif|webp)$', caseSensitive: false);
final _voice = RegExp(r'^voice-message-\d{1,2}m[0-5]\ds\.ogg$');
final _address = RegExp('https?://', caseSensitive: false);

/// What a file calls itself, as the server tells the kinds apart.
SharedKind kindOf(SharedFile file) => _picture.hasMatch(file.name)
    ? SharedKind.pictures
    : _voice.hasMatch(file.name)
    ? SharedKind.voiceMessages
    : SharedKind.files;

/// What someone looks for among the files and links of a channel.
@immutable
class SharedFilter {
  const SharedFilter({this.kind, this.authorId, this.name = ''});

  final SharedKind? kind;
  final String? authorId;
  final String name;

  bool get isEmpty => kind == null && authorId == null && name.isEmpty;

  bool _fits(String text) => text.toLowerCase().contains(name.toLowerCase());

  /// Whether a link fits [name], by its words or its address.
  bool fitsLink(String text, Uri address) =>
      name.isEmpty || _fits(text) || _fits('$address');

  /// What passes in a message that came by itself, by the same rules as on the server. Null if
  /// nothing does.
  SharedEntry? entryOf(Message message) {
    if (message.isDeleted) return null;
    if (authorId != null && message.authorId != authorId) return null;
    final fileIds = {
      for (final file in message.files)
        if (!file.isCleared &&
            (kind == null || kindOf(file) == kind) &&
            _fits(file.name))
          file.id,
    };
    final hasLinks =
        (kind == null || kind == SharedKind.links) &&
        !message.isStream &&
        _address.hasMatch(message.body);
    return fileIds.isEmpty && !hasLinks
        ? null
        : SharedEntry(message, fileIds: fileIds, hasLinks: hasLinks);
  }
}
