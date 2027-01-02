import 'dart:io';

import 'call_service.dart';
import 'share_part.dart';
import 'share_support.dart';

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
  bool _zooms = false;

  /// Tries which ones work now.
  Future<CardFormats> find() => _found = _find();

  Future<CardFormats> _find() async {
    if (!_support.encodesOnCard) return const {};
    try {
      final part = await SharePart.start(_sharePart!);
      final found = await part.encoders();
      _zooms = part.zooms;
      return {
        for (final MapEntry(key: encoder, value: made) in found.entries)
          encoder: made.intersection(_formats),
      };
    } on ProcessException {
      return const {};
    }
  }

  /// Whether the share part can enlarge what it shares.
  Future<bool> canZoom() async {
    await (_found ?? find());
    return _zooms;
  }

  /// What the share part has to capture, or null if the kit has to share [source].
  Future<PartSource?> sourceFor(
    ShareSource source,
    EncoderChoice encoder,
  ) async {
    if (encoder.encoder == ShareEncoder.processor) return null;
    final id = int.tryParse(source.id);
    if (id == null || (await (_found ?? find())).isEmpty) return null;
    return (id: id, isWindow: source.kind == ShareKind.window);
  }
}
