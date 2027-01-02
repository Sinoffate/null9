import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../call/call_service.dart';
import '../state/session.dart';
import '../state/settings.dart';
import '../stream_windows/stream_windows.dart';
import 'board_controller.dart';
import 'board_room.dart';
import 'board_window.dart';
import 'pen_choice.dart';

/// The whiteboard of the call that this device is in, and where it stands.
class CallBoard extends ChangeNotifier {
  CallBoard(this._session, this._settings) {
    _session.addListener(_look);
    _session.calls.state.addListener(_look);
    _session.calls.cameras.addListener(_look);
    _settings.addListener(_look);
    _look();
  }

  final Session _session;
  final Settings _settings;
  bool _isDisposed = false;

  /// Null while no board is open in the call.
  BoardRoom? get room => _room;
  BoardRoom? _room;

  /// One that was closed a moment ago, which the list of open boards may still have.
  String? _closedId;

  /// Whether the board is the large thing on the page of the call, and not a small tile.
  bool get isLarge => _isLarge;
  bool _isLarge = false;

  /// Whether this person asked for a board that the server has not told of yet.
  bool _isAwaited = false;

  /// What this person draws with, to tell when they choose something else.
  PenChoice? _pen;

  OtherWindow? _window;
  StreamWindows? _windows;
  bool get hasWindow => _windows != null;

  /// Makes the board the large thing, as soon as there is one.
  void enlarge() {
    _isLarge = true;
    _isAwaited = _room == null;
    _closedId = null;
    _look();
    notifyListeners();
  }

  /// Something else is the large thing now. The board stays open.
  void shrink() {
    if (!_isLarge) return;
    _isLarge = false;
    notifyListeners();
  }

  void _look() {
    final state = _session.calls.state.value;
    final isIn = switch (state.phase) {
      CallPhase.inCall || CallPhase.reconnecting => true,
      CallPhase.idle || CallPhase.joining => false,
    };
    final channelId = isIn && _settings.triesLater && !_session.isGuest
        ? _session.callChannel?.id
        : null;
    if (!isIn) _isAwaited = false;
    // A new connection has not told yet what is open. The board goes on until then.
    final isUnknown =
        channelId != null &&
        channelId == _room?.channelId &&
        !_session.knowsBoardsOf(channelId);
    if (isUnknown) return _growAlone();
    final open = channelId == null || _session.connectBoard == null
        ? null
        : _session.boardOf(channelId);
    if (open?.id != _closedId) _closedId = null;
    final boardId = _closedId == null ? open?.id : null;
    if (boardId == _room?.boardId) return _growAlone();
    _leave();
    if (boardId != null) {
      final room = _room = BoardRoom(
        session: _session,
        boardId: boardId,
        channelId: channelId!,
        onClosed: () => _onClosed(boardId),
      );
      _isLarge = _isAwaited || state.shares.isEmpty;
      _isAwaited = false;
      final pen = penOf(_settings);
      room.board
        ..colour = pen.colour
        ..width = pen.width
        ..addListener(_keepPen);
      _pen = pen;
    }
    notifyListeners();
  }

  /// Nothing else could be large any more, such as after the last camera was turned off.
  /// Someone who starts to share doesn't take the board away from those who draw.
  void _growAlone() {
    final isAlone =
        _session.calls.state.value.shares.isEmpty &&
        _session.shownCamerasOfCall.isEmpty;
    if (_room == null || _isLarge || !isAlone) return;
    _isLarge = true;
    notifyListeners();
  }

  void _onClosed(String boardId) {
    _closedId = boardId;
    _leave();
    notifyListeners();
  }

  void _leave() {
    closeWindow();
    final room = _room;
    if (room == null) return;
    _room = null;
    _isLarge = false;
    room.board.removeListener(_keepPen);
    // What shows it lets go of it first.
    scheduleMicrotask(room.dispose);
  }

  void _keepPen() {
    final BoardController(:colour, :width) = _room!.board;
    final pen = (colour: colour, width: width);
    if (pen == _pen) return;
    _pen = pen;
    keepPen(_settings, pen);
  }

  /// Shows the board in a window of its own, which the system lists as [title]. With [isFullScreen] it closes when the person
  /// leaves full screen. Throws if the system can't open one.
  Future<void> openWindow(
    StreamWindows windows, {
    required String title,
    bool isFullScreen = false,
  }) async {
    final room = _room;
    if (room == null || hasWindow) return;
    _windows = windows;
    notifyListeners();
    try {
      final window = await windows.openOther(
        title: title,
        isFullScreen: isFullScreen,
        builder: (_) =>
            BoardWindow(room: room, onLeave: isFullScreen ? closeWindow : null),
        onClosing: closeWindow,
      );
      // The board or the call may have ended meanwhile.
      if (_room != room || !hasWindow) return windows.closeOther(window);
      _window = window;
    } catch (_) {
      _windows = null;
      if (!_isDisposed) notifyListeners();
      rethrow;
    }
  }

  void closeWindow() {
    final windows = _windows;
    if (windows == null) return;
    _windows = null;
    if (_window case final window?) windows.closeOther(window);
    _window = null;
    if (!_isDisposed) notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    _session.removeListener(_look);
    _session.calls.state.removeListener(_look);
    _session.calls.cameras.removeListener(_look);
    _settings.removeListener(_look);
    _leave();
    super.dispose();
  }
}
