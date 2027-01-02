import 'package:flutter/foundation.dart';

import '../api/models.dart';

/// What a server tells people who open it.
@immutable
class Welcome {
  const Welcome({this.message});

  Welcome.fromJson(Json json)
    : message = switch (json['message']) {
        final Json message => DailyMessage.fromJson(message),
        _ => null,
      };

  final DailyMessage? message;
}

/// The message of the day of a server.
@immutable
class DailyMessage {
  const DailyMessage({
    required this.id,
    required this.heading,
    this.text = '',
    required this.authorName,
    required this.createdAt,
    this.endsAt,
    this.isNew = true,
  });

  DailyMessage.fromJson(Json json)
    : id = json['id'] as String,
      heading = json['heading'] as String,
      text = json['text'] as String,
      authorName = json['author_name'] as String,
      createdAt = DateTime.parse(json['created_at'] as String).toLocal(),
      endsAt = switch (json['ends_at']) {
        final String end => DateTime.parse(end).toLocal(),
        _ => null,
      },
      isNew = json['is_new'] as bool;

  final String id;
  final String heading;

  /// May be empty.
  final String text;
  final String authorName;
  final DateTime createdAt;

  /// Null if it stays until someone takes it down.
  final DateTime? endsAt;

  /// Whether this person has not seen it yet, on any device.
  final bool isNew;

  bool get hasEnded => endsAt?.isAfter(DateTime.now()) == false;
}
