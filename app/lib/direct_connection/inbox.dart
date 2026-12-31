import 'dart:async';
import 'dart:typed_data';

/// Holds what arrived until someone reads it, up to a limit. The other device decides how
/// much it sends, and must not be able to fill our memory.
class Inbox {
  /// Whoever listens keeps up with far more than this.
  static const most = 8 * 1024 * 1024;

  /// What holding a piece takes besides its contents. Many small ones cost the most.
  static const _each = 256;

  final _pieces = StreamController<Uint8List>();
  var _unread = 0;

  Stream<Uint8List> get pieces => _pieces.stream.map((piece) {
    _unread -= piece.length + _each;
    return piece;
  });

  /// False if there is no room.
  bool add(Uint8List piece) {
    final size = piece.length + _each;
    if (_unread + size > most) return false;
    _unread += size;
    _pieces.add(piece);
    return true;
  }

  void close() => unawaited(_pieces.close());
}
