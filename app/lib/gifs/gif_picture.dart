import 'dart:typed_data';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../files/outgoing_file.dart';
import '../files/shared_picture.dart';

/// The most bytes in a GIF that a server keeps.
const maxGifBytes = 8 * 1000 * 1000;

/// A GIF that a server keeps. It is as untrusted as a shared file.
class GifPicture extends SharedPicture {
  const GifPicture(this._server, String gifId, {required super.maxSide})
    : super(_server, gifId);

  final Null9Api _server;

  @override
  Future<Uint8List> read() => _server.readGif(fileId);
}

/// A GIF of the server, ready to go with a message.
OutgoingFile gifToSend(Null9Api api, ServerGif gif) => OutgoingFile(
  name: '${gif.name}.gif',
  size: gif.size,
  gifId: gif.id,
  open: () => Stream.fromFuture(api.readGif(gif.id)),
);
