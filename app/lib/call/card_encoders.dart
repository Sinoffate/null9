import 'dart:io';

import 'call_service.dart';
import 'share_part.dart';
import 'share_support.dart';

/// The encoders of this computer's graphics card, which only the share part can use.
class CardEncoders {
  CardEncoders(this._support, this._sharePart);

  final ShareSupport _support;
  final String? _sharePart;
  Future<List<ShareEncoder>>? _found;

  /// Tries which ones work now, the best first.
  Future<List<ShareEncoder>> find() => _found = _find();

  Future<List<ShareEncoder>> _find() async {
    if (!_support.encodesOnCard) return const [];
    try {
      final part = await SharePart.start(_sharePart!);
      return await part.encoders();
    } on ProcessException {
      return const [];
    }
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
