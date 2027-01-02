import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import '../api/null9_api.dart';
import '../files/shared_picture.dart' show FirstFrame, NotAPicture;
import 'picture_format.dart';

/// Loads pictures from the server, a few at a time, and keeps those used last.
class ProfilePictures {
  ProfilePictures(Null9Api api) : this._(api.readPicture, isProfilePicture);

  /// The same for the emoji of servers.
  ProfilePictures.emoji(Null9Api api) : this._(api.readEmoji, isEmojiPicture);

  ProfilePictures._(this._readFrom, this._isSafe);

  final Future<Uint8List> Function(String id) _readFrom;

  /// Runs in another isolate.
  final bool Function(Uint8List bytes) _isSafe;

  /// By picture, the one used last at the end.
  final Map<String, Future<Uint8List>> _known = {};
  final Map<String, int> _sizes = {};
  final List<Completer<void>> _waiting = [];
  int _loading = 0;
  bool _isDisposed = false;

  static const _atOnce = 4;
  static const _maxKept = 32 * 1024 * 1024;
  static const _tries = 6;

  /// A picture that proved to be safe to open. Fails if there is no such picture.
  Future<Uint8List> load(String id) {
    final found = _known.remove(id) ?? _load(id);
    return _known[id] = found;
  }

  Future<Uint8List> _load(String id) async {
    try {
      final bytes = await _read(id);
      if (!await compute(_isSafe, bytes)) throw const NotAPicture();
      _sizes[id] = bytes.length;
      _makeRoom();
      return bytes;
    } on Object {
      // Let the next one who asks start over.
      unawaited(_known.remove(id));
      rethrow;
    }
  }

  Future<Uint8List> _read(String id) async {
    for (var attempt = 1; ; attempt++) {
      if (_loading >= _atOnce) {
        final turn = Completer<void>();
        _waiting.add(turn);
        await turn.future;
      }
      _loading++;
      try {
        if (_isDisposed) throw const NotAPicture();
        return await _readFrom(id);
      } on ApiException catch (error) {
        final mayPass = switch (error.problem) {
          ApiProblem.offline || ApiProblem.tooFast => true,
          _ => false,
        };
        if (!mayPass || attempt == _tries) rethrow;
      } finally {
        _loading--;
        if (_waiting.isNotEmpty) _waiting.removeAt(0).complete();
      }
      await Future<void>.delayed(Duration(seconds: 1 << attempt));
    }
  }

  void _makeRoom() {
    var total = _sizes.values.fold(0, (sum, size) => sum + size);
    for (final id in _known.keys.toList()) {
      if (total <= _maxKept) return;
      if (_sizes.remove(id) case final size?) {
        total -= size;
        unawaited(_known.remove(id));
      }
    }
  }

  void dispose() {
    _isDisposed = true;
    _known.clear();
    _sizes.clear();
  }
}

/// A profile picture or an emoji, as it moves or held still at its first frame.
@immutable
class ProfileImage extends ImageProvider<ProfileImage> {
  const ProfileImage(
    this._pictures,
    this._id, {
    required this.isMoving,
    this.side,
  });

  final ProfilePictures _pictures;
  final String _id;
  final bool isMoving;

  /// How many frames each picture has that was opened, by its id.
  static final _frames = Expando<Map<String, int>>();

  /// How many frames it has, also while it is held still. Known once it was on screen.
  int get frames => _frames[_pictures]?[_id] ?? 1;

  /// As in [openProfilePicture].
  final int? side;

  /// The best [side] for a picture that is [pixels] wide on the screen. There are only a few,
  /// so that lists of about the same size share their pictures.
  static int? sideFor(double pixels) =>
      const [64, 128].where((side) => side >= pixels).firstOrNull;

  @override
  Future<ProfileImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    ProfileImage key,
    ImageDecoderCallback decode,
  ) => MultiFrameImageStreamCompleter(codec: _open(), scale: 1);

  Future<ui.Codec> _open() async {
    try {
      return await openProfilePicture(
        await _pictures.load(_id),
        isMoving: isMoving,
        side: side,
        onFrames: (frames) => (_frames[_pictures] ??= {})[_id] = frames,
      );
    } on Object {
      // Let the next try start over.
      scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(this));
      rethrow;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is ProfileImage &&
      identical(other._pictures, _pictures) &&
      other._id == _id &&
      other.isMoving == isMoving &&
      other.side == side;

  @override
  int get hashCode =>
      Object.hash(identityHashCode(_pictures), _id, isMoving, side);
}

/// Opens a picture that [isProfilePicture] or [isEmojiPicture] has passed.
///
/// A still one becomes [side] pixels wide if it is larger, and takes less memory then.
/// Flutter leaves moving ones as they are.
Future<ui.Codec> openProfilePicture(
  Uint8List bytes, {
  required bool isMoving,
  int? side,
  ValueChanged<int>? onFrames,
}) async {
  final codec = await ui.instantiateImageCodecWithSize(
    await ui.ImmutableBuffer.fromUint8List(bytes),
    getTargetSize: (width, _) =>
        ui.TargetImageSize(width: min(width, side ?? width)),
  );
  onFrames?.call(codec.frameCount);
  return isMoving || codec.frameCount == 1 ? codec : FirstFrame(codec);
}
