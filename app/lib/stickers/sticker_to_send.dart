import '../api/models.dart';
import '../files/file_source.dart';
import '../files/outgoing_file.dart';
import '../profiles/picture_format.dart';
import '../state/session.dart';

/// A sticker for a message in a channel. The server has its content already.
OutgoingFile stickerToShare(Session session, ServerSticker sticker) =>
    OutgoingFile(
      name: '${sticker.name}.png',
      size: sticker.size,
      sticker: (id: sticker.id, serverId: null),
      open: () => Stream.fromFuture(session.stickers.pictures.load(sticker.id)),
    );

/// A sticker for a private message, where it is sealed like any other file. The server could
/// know it by its size, so it goes with one of a few sizes.
OutgoingFile stickerToSeal(
  Session session,
  String serverId,
  StickerList list,
  ServerSticker sticker,
) => OutgoingFile(
  name: '${sticker.name}.png',
  size: sticker.size,
  sticker: (id: sticker.id, serverId: serverId),
  open: () => Stream.fromFuture(
    session.stickers.forPrivate(list, sticker).then(padSticker),
  ),
);

/// The sticker of a private message, for another one.
OutgoingFile stickerFromPrivate(FileSource from, SharedFile file) =>
    OutgoingFile(
      name: file.name,
      size: file.size,
      sticker: file.sticker,
      open: () =>
          Stream.fromFuture(from.readFile(file.id, limit: 2 * maxStickerBytes)),
    );

/// What a private message says about its file, so that the app on the other side knows that it
/// is a sticker. Older apps show a picture.
String? typeOfSticker(StickerOrigin? sticker) => switch (sticker) {
  (:final id, :final serverId?) => 'image/png; sticker=$serverId/$id',
  _ => null,
};

/// The opposite of [typeOfSticker]. Null for any other file.
StickerOrigin? stickerOfType(String type) =>
    switch (_stickerType.firstMatch(type)) {
      final found? => (id: found.group(2)!, serverId: found.group(1)),
      null => null,
    };

final _stickerType = () {
  const id = '([0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})';
  return RegExp('^image/png; sticker=$id/$id\$');
}();
