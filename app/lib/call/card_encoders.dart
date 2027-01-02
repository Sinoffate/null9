import 'dart:io';

import 'call_service.dart';
import 'share_part.dart';
import 'share_support.dart';

/// The number of [source], or null for what has none, such as a stream from OBS.
PartSource? placeOf(ShareSource source) => switch (int.tryParse(source.id)) {
  final id? => (id: id, isWindow: source.kind == ShareKind.window),
  null => null,
};

/// The encoders of this computer's graphics card, which only the share part can use.
class CardEncoders {
  CardEncoders(
    this._support,
    this._sharePart, {
    this._formats = sendableFormats,
  });

  final ShareSupport _support;
  final String? _sharePart;

  /// The newer formats that the app can send.
  final Set<ShareFormat> _formats;
  Future<CardFormats>? _found;

  /// Tries which ones work now.
  Future<CardFormats> find() => _found = _find();

  Future<CardFormats> _find() async {
    if (!_support.encodesOnCard) return const {};
    try {
      final part = await SharePart.start(_sharePart!);
      final found = await part.encoders();
      return {
        for (final MapEntry(key: encoder, value: made) in found.entries)
          encoder: made.intersection(_formats),
      };
    } on ProcessException {
      return const {};
    }
  }

  /// What the share part has to capture, or null if the kit has to share [source].
  Future<PartSource?> sourceFor(
    ShareSource source,
    EncoderChoice encoder,
  ) async {
    if (encoder.encoder == ShareEncoder.processor) return null;
    final place = placeOf(source);
    if (place == null || (await (_found ?? find())).isEmpty) return null;
    return place;
  }
}
