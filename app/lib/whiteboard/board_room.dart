import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../files/file_picker.dart';
import '../state/session.dart';
import 'board_connection.dart';
import 'board_controller.dart';
import 'board_picture.dart';

/// An open whiteboard of a voice channel, connected to the server until [dispose]. Everything
/// that shows the board on this device shares one, so that "Undo" goes on in all of them.
class BoardRoom extends ChangeNotifier {
  BoardRoom({
    required this.session,
    required this.boardId,
    required this.channelId,
    required this.onClosed,
  }) {
    _connection = BoardConnection(
      me: session.account.id,
      connect: () => session.connectBoard!(boardId),
      onClosed: onClosed,
      // The live connection of the session learns that too, and ends the session.
      onSignedOut: onClosed,
      onRefused: _onRefused,
      mayDraw: false,
    );
    _connection.details.addListener(_onDetails);
    session.addListener(_checkRights);
    _checkRights();
    _connection.start();
  }

  final Session session;
  final String boardId;
  final String channelId;

  /// It was closed, or this person can't see it any more.
  final VoidCallback onClosed;

  /// Twice what a board takes on most screens, so that it stays sharp when enlarged.
  static const _mostSide = 3840;

  late final BoardConnection _connection;
  bool _isDisposed = false;

  BoardController get board => _connection.board;

  /// Null until the server has sent the board for the first time.
  BoardDetails? get details => _connection.details.value;

  String get name => details?.name ?? session.boardOf(channelId)?.name ?? '';

  Channel? get channel => session.loadedChannel(channelId);

  String nameOf(String author) => session.nameIn(channelId, author);

  ui.Image? _background;
  ui.Image? get background => _background;

  /// The file that [background] shows, or will show.
  String? _backgroundId;

  bool _isBackgroundMissing = false;
  bool get isBackgroundMissing => _isBackgroundMissing;

  /// Why the last thing that this person wanted did not work.
  String? _problem;
  String? get problem => _problem;

  /// What the server did not take a moment ago.
  BoardRefusal? _refusal;
  BoardRefusal? get refusal => _refusal;
  Timer? _refusalEnds;

  bool _isUploading = false;
  bool get isUploading => _isUploading;

  @override
  void dispose() {
    _isDisposed = true;
    session.removeListener(_checkRights);
    _refusalEnds?.cancel();
    _connection.dispose();
    _drop(_background);
    super.dispose();
  }

  void _changed(VoidCallback change) {
    if (_isDisposed) return;
    change();
    notifyListeners();
  }

  /// The server checks all of this again.
  void _checkRights() {
    final channel = this.channel;
    // It is gone for a moment while the server's channels load again.
    if (channel == null) return;
    final mayDraw = channel.may('send_messages') && channel.may('connect');
    final hasOpened = details?.openedBy == session.account.id;
    board
      ..mayDraw = mayDraw
      ..mayClear = (mayDraw && hasOpened) || channel.may('manage_messages');
  }

  void _onDetails() {
    _checkRights();
    final file = details?.background;
    if (file != _backgroundId) unawaited(_loadBackground(file));
    notifyListeners();
  }

  Future<void> _loadBackground(String? file) async {
    _backgroundId = file;
    _changed(() => _isBackgroundMissing = false);
    ui.Image? picture;
    if (file != null) {
      try {
        picture = await loadBoardPicture(session.api, file, maxSide: _mostSide);
      } on Exception {
        if (_isDisposed || _backgroundId != file) return;
        // Whatever was there before is not what the others see.
        return _show(null, isMissing: true);
      }
    }
    if (_isDisposed || _backgroundId != file) return picture?.dispose();
    _show(picture);
  }

  void _show(ui.Image? picture, {bool isMissing = false}) {
    _drop(_background);
    _changed(() {
      _background = picture;
      _isBackgroundMissing = isMissing;
    });
  }

  /// The board may still draw it in this frame.
  static void _drop(ui.Image? picture) {
    if (picture == null) return;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) => picture.dispose())
      ..ensureVisualUpdate();
  }

  void _onRefused(BoardRefusal refusal) {
    _refusalEnds?.cancel();
    _refusalEnds = Timer(
      const Duration(seconds: 4),
      () => _changed(() => _refusal = null),
    );
    _changed(() => _refusal = refusal);
  }

  /// Does something on the server. What it changes comes back over the connection.
  Future<void> _do(Future<void> Function() work) async {
    _changed(() => _problem = null);
    try {
      await work();
    } on ApiException catch (error) {
      _changed(() => _problem = error.message);
    } on IOException {
      _changed(() => _problem = 'That file could not be read.');
    }
  }

  Future<void> keep() => _do(() => session.api.keepBoard(boardId));

  Future<void> rename(String name) =>
      _do(() => session.api.changeBoard(boardId, name: name));

  Future<void> showGrid({required bool shows}) =>
      _do(() => session.api.changeBoard(boardId, hasGrid: shows));

  Future<void> close() => _do(() => session.api.closeBoard(boardId));

  Future<void> removeBackground() =>
      _do(() => session.api.setBoardBackground(boardId, null));

  void loadBackgroundAgain() => unawaited(_loadBackground(_backgroundId));

  Future<void> pickBackground(FilePicker picker) => _do(() async {
    final picked = (await picker.pick()).firstOrNull;
    if (picked == null || _isDisposed) return;
    _changed(() => _isUploading = true);
    try {
      final picture = await boardPictureOf(picked);
      if (_isDisposed) return;
      if (picture == null) {
        return _changed(() => _problem = wrongBoardPicture);
      }
      if (details case final board?) {
        await uploadBoardPicture(session.api, board, picture);
      }
    } finally {
      _changed(() => _isUploading = false);
    }
  });
}
