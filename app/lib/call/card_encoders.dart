import 'dart:io';

import 'call_service.dart';
import 'separate_share.dart';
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

  /// Captures all of [source] for the person until [show] is done. It is a share that never
  /// connects, so nothing of it can go out. False if that does not work.
  Future<bool> lookAt(
    ShareSource source,
    Future<void> Function(ScreenLook look) show,
  ) async {
    final screen = await sourceFor(source, const EncoderChoice());
    if (screen == null || screen.isWindow) return false;
    final SharePart part;
    try {
      part = await SharePart.start(_sharePart!);
    } on ProcessException {
      return false;
    }
    var hasShown = false;
    await SeparateShare(
      name: 'look',
      part: part,
      askForPlace: () async => null,
      onChanged: () {},
    ).start(
      const PartLimits(frameRate: 5, height: null, kbps: 1000),
      source: screen,
      encoder: const EncoderChoice(),
      pickPart: (look) async {
        hasShown = true;
        await show(look);
        return null;
      },
    );
    return hasShown;
  }

  /// What the share part has to capture, or null if the kit has to share [source]. With
  /// [mustCheck], the share part has to do it for a whole screen, whatever encodes.
  Future<PartSource?> sourceFor(
    ShareSource source,
    EncoderChoice encoder, {
    bool mustCheck = false,
  }) async {
    final place = placeOf(source);
    if (place != null && mustCheck && !place.isWindow && _support.checksApps) {
      return place;
    }
    if (encoder.encoder == ShareEncoder.processor) return null;
    if (place == null || (await (_found ?? find())).isEmpty) return null;
    return place;
  }
}
