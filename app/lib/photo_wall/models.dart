import 'package:flutter/foundation.dart';

import '../api/models.dart';

/// What a message says about one of its files and the photo wall of the server.
@immutable
class WallMark {
  const WallMark({
    required this.fileId,
    this.isUp = true,
    this.isForGood = false,
    this.putBy,
    this.putByName,
  });

  WallMark.fromJson(Json json)
    : fileId = json['file_id'] as String,
      isUp = !(json['stays_off'] as bool),
      isForGood = json['for_good'] as bool,
      putBy = json['put_by'] as String?,
      putByName = json['put_by_name'] as String?;

  final String fileId;

  /// If false, it is not on the wall, and only the person who posted it can put it there.
  final bool isUp;

  /// Whether someone in it took it off, so that not even they can put it back.
  final bool isForGood;

  /// Who put it up. Null if it is not up.
  final String? putBy;
  final String? putByName;

  @override
  bool operator ==(Object other) =>
      other is WallMark &&
      other.fileId == fileId &&
      other.isUp == isUp &&
      other.isForGood == isForGood &&
      other.putBy == putBy &&
      other.putByName == putByName;

  @override
  int get hashCode => Object.hash(fileId, isUp, isForGood, putBy, putByName);
}

const _pictures = {'png', 'jpg', 'jpeg', 'gif', 'webp'};
const _clips = {'mp4', 'm4v', 'webm', 'mov', 'mkv', 'avi'};

String _endingOf(SharedFile file) =>
    file.name.contains('.') ? file.name.split('.').last.toLowerCase() : '';

/// Whether the server takes [file] for a video clip. It only goes by the name.
bool isClip(SharedFile file) => _clips.contains(_endingOf(file));

/// Whether the server lets [file] on the wall.
bool fitsOnWall(SharedFile file) =>
    isClip(file) || _pictures.contains(_endingOf(file));

/// A picture or a clip that is on the wall.
@immutable
class WallPicture {
  const WallPicture(this.message, this.file, this.mark);

  final Message message;
  final SharedFile file;
  final WallMark mark;
}

/// The files of [message] that are on the wall, in its order.
List<WallPicture> picturesOnWall(Message message) => [
  for (final file in message.files)
    if (message.wall.where((one) => one.fileId == file.id).firstOrNull
        case final mark? when mark.isUp)
      WallPicture(message, file, mark),
];

/// A picture that this person posted and someone else put on the wall.
@immutable
class PutUpPicture {
  const PutUpPicture({
    required this.serverId,
    required this.channelId,
    required this.messageId,
    required this.file,
    required this.putBy,
    required this.putByName,
  });

  PutUpPicture.fromJson(Json json)
    : serverId = json['server_id'] as String,
      channelId = json['channel_id'] as String,
      messageId = json['message_id'] as String,
      file = SharedFile.fromJson(json['file'] as Json),
      putBy = json['put_by'] as String,
      putByName = json['put_by_name'] as String;

  final String serverId;
  final String channelId;
  final String messageId;
  final SharedFile file;
  final String putBy;
  final String putByName;
}
