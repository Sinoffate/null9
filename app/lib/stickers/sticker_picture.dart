import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../files/file_settings.dart';
import '../files/shared_picture.dart';
import '../state/session.dart';
import '../theme/palette.dart';

/// A sticker that a server keeps, once it has proved to be a safe one.
class StickerPicture extends SharedPicture {
  StickerPicture(this._session, String stickerId, {required super.maxSide})
    : super(_session.api, stickerId);

  final Session _session;

  @override
  Future<Uint8List> read() => _session.stickers.pictures.load(fileId);
}

/// A sticker of a list, or its name until it is there and for people whose pictures don't load
/// by themselves. Whoever shows it says what it is.
class StickerImage extends StatelessWidget {
  const StickerImage(
    this.session,
    this.sticker, {
    super.key,
    required this.side,
    this.loads,
  });

  final Session session;
  final ServerSticker sticker;

  /// The most that it has on either side.
  final double side;

  /// Null to go by the settings.
  final bool? loads;

  @override
  Widget build(BuildContext context) {
    final name = Center(
      child: Text(
        sticker.name,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 13, color: context.palette.muted),
      ),
    );
    return SizedBox.square(
      dimension: side,
      child: loads ?? FileSettings.loadsPictures(context)
          ? Image(
              image: StickerPicture(
                session,
                sticker.id,
                maxSide: (side * MediaQuery.devicePixelRatioOf(context))
                    .round(),
              ),
              fit: BoxFit.contain,
              excludeFromSemantics: true,
              frameBuilder: (_, image, frame, _) =>
                  frame == null ? name : image,
              errorBuilder: (_, _, _) => name,
            )
          : name,
    );
  }
}
