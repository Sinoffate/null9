import 'package:flutter/foundation.dart';

import '../api/models.dart';

/// Why something is on the page "Catch up".
enum CatchUpKind {
  mention,

  /// In a thread that the person started.
  reply,

  /// In another thread that they follow.
  thread,
  poll;

  bool get isThread => this == reply || this == thread;
}

@immutable
class CatchUpEntry {
  const CatchUpEntry({
    required this.kind,
    required this.message,
    this.more = 0,
    this.seenSeq = 0,
  });

  /// Null for a kind that only a newer app knows.
  static CatchUpEntry? read(Json json) {
    final kind = CatchUpKind.values.asNameMap()[json['kind']];
    if (kind == null) return null;
    return CatchUpEntry(
      kind: kind,
      message: Message.fromJson(json['message'] as Json),
      more: json['more'] as int,
      seenSeq: json['seen_seq'] as int,
    );
  }

  final CatchUpKind kind;

  /// The newest one, when this stands for several replies.
  final Message message;

  /// How many older replies in the same thread this stands for. Stops at 99.
  final int more;

  /// For replies: up to where the person ticked off the thread before.
  final int seenSeq;

  /// Stays the same when a thread gets another reply.
  String get key =>
      kind.isThread ? 'thread ${message.threadRootId}' : message.id;
}

/// Up to where someone ticked off everything on a server.
typedef CatchUpMark = ({
  /// The newest event when this was read.
  int seq,

  /// Where the mark stood then.
  int seenSeq,
});

/// Where a mark goes. With [insteadOf] it goes back, if it still stands there.
typedef SeenTo = ({int seq, int? insteadOf});

@immutable
class CatchUpPage {
  const CatchUpPage(
    this.entries, {
    this.hasMore = false,
    this.servers = const {},
  });

  CatchUpPage.fromJson(Json json)
    : entries = [
        for (final one in json['entries'] as List<Object?>)
          ?CatchUpEntry.read(one! as Json),
      ],
      hasMore = json['has_more'] as bool,
      servers = {
        for (final MapEntry(key: id, value: mark)
            in (json['servers'] as Json).entries)
          id: (
            seq: (mark as Json)['seq'] as int,
            seenSeq: mark['seen_seq'] as int,
          ),
      };

  /// The newest first.
  final List<CatchUpEntry> entries;
  final bool hasMore;
  final Map<String, CatchUpMark> servers;
}
