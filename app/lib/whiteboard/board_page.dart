import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../files/file_picker.dart';
import '../files/image_check.dart';
import '../files/outgoing_file.dart';
import '../files/photo_details.dart';
import '../files/shared_picture.dart';
import '../permissions/parts.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import 'board_connection.dart';
import 'board_view.dart';

/// The open whiteboard of a voice channel, connected to the server for as long as it shows.
class BoardPage extends StatefulWidget {
  const BoardPage({
    super.key,
    required this.session,
    required this.boardId,
    required this.channelId,
    required this.onClosed,
    this.picker = const SystemFilePicker(),
  });

  final Session session;
  final String boardId;
  final String channelId;

  /// It was closed, or this person can't see it any more.
  final VoidCallback onClosed;
  final FilePicker picker;

  @override
  State<BoardPage> createState() => _BoardPageState();
}

class _BoardPageState extends State<BoardPage> {
  /// The server takes no larger picture under a board.
  static const _mostBytes = 10 * 1024 * 1024;

  /// Twice what a board takes on most screens, so that it stays sharp when enlarged.
  static const _mostSide = 3840;
  static const _wrongPicture =
      'That is not a PNG, JPEG or WebP picture of up to 10 MB.';

  late final BoardConnection _connection;
  Session get _session => widget.session;

  ui.Image? _background;

  /// The file that [_background] shows, or will show.
  String? _backgroundId;
  bool _isBackgroundMissing = false;

  String? _problem;
  BoardRefusal? _refusal;
  Timer? _refusalEnds;
  bool _isUploading = false;

  @override
  void initState() {
    super.initState();
    _connection = BoardConnection(
      me: _session.account.id,
      connect: () => _session.connectBoard!(widget.boardId),
      onClosed: widget.onClosed,
      // The live connection of the session learns that too, and ends the session.
      onSignedOut: widget.onClosed,
      onRefused: _onRefused,
      mayDraw: false,
    );
    _connection.details.addListener(_onDetails);
    _session.addListener(_checkRights);
    _checkRights();
    _connection.start();
  }

  @override
  void dispose() {
    _session.removeListener(_checkRights);
    _refusalEnds?.cancel();
    _connection.dispose();
    _background?.dispose();
    super.dispose();
  }

  Channel? get _channel => _session.loadedChannel(widget.channelId);

  /// The server checks all of this again.
  void _checkRights() {
    final channel = _channel;
    // It is gone for a moment while the server's channels load again.
    if (channel == null) return;
    final mayDraw = channel.may('send_messages') && channel.may('connect');
    final hasOpened =
        _connection.details.value?.openedBy == _session.account.id;
    _connection.board
      ..mayDraw = mayDraw
      ..mayClear = (mayDraw && hasOpened) || channel.may('manage_messages');
  }

  void _onDetails() {
    _checkRights();
    final file = _connection.details.value?.background;
    if (file != _backgroundId) unawaited(_loadBackground(file));
    setState(() {});
  }

  Future<void> _loadBackground(String? file) async {
    _backgroundId = file;
    setState(() => _isBackgroundMissing = false);
    ui.Image? picture;
    if (file != null) {
      try {
        final bytes = await _session.api.readFile(file, limit: _mostBytes);
        final codec = await openPicture(bytes, maxSide: _mostSide);
        picture = (await codec.getNextFrame()).image;
        codec.dispose();
      } on Exception {
        if (!mounted || _backgroundId != file) return;
        // Whatever was there before is not what the others see.
        return _show(null, isMissing: true);
      }
    }
    if (!mounted || _backgroundId != file) return picture?.dispose();
    _show(picture);
  }

  void _show(ui.Image? picture, {bool isMissing = false}) {
    final before = _background;
    setState(() {
      _background = picture;
      _isBackgroundMissing = isMissing;
    });
    // The board may still draw it in this frame.
    WidgetsBinding.instance.addPostFrameCallback((_) => before?.dispose());
  }

  void _onRefused(BoardRefusal refusal) {
    _refusalEnds?.cancel();
    _refusalEnds = Timer(
      const Duration(seconds: 4),
      () => setState(() => _refusal = null),
    );
    setState(() => _refusal = refusal);
  }

  /// Does something on the server. What it changes comes back over the connection.
  Future<void> _do(Future<void> Function() work) async {
    setState(() => _problem = null);
    try {
      await work();
    } on ApiException catch (error) {
      if (mounted) setState(() => _problem = error.message);
    } on IOException {
      if (mounted) setState(() => _problem = 'That file could not be read.');
    }
  }

  Future<void> _pickBackground() => _do(() async {
    final picked = (await widget.picker.pick()).firstOrNull;
    if (picked == null || !mounted) return;
    setState(() => _isUploading = true);
    try {
      final picture = await _prepare(picked);
      if (!mounted) return;
      if (picture == null) return setState(() => _problem = _wrongPicture);
      final api = _session.api;
      final id = await api.announceFile(
        widget.channelId,
        // Its real name may say when or where it was taken.
        name: 'picture.${readImageFacts(picture)!.format.name}',
        size: picture.length,
      );
      await api.uploadFile(id, picture.length, Stream.value(picture));
      await api.setBoardBackground(widget.boardId, id);
    } finally {
      if (mounted) setState(() => _isUploading = false);
    }
  });

  /// Without place, time and camera. Null for what can't lie under a board.
  static Future<Uint8List?> _prepare(PickedFile picked) async {
    if (picked.size > _mostBytes) return null;
    final all = BytesBuilder(copy: false);
    await picked.read(_mostBytes).forEach(all.add);
    final bytes = all.takeBytes();
    final facts = readImageFacts(bytes);
    return facts == null ||
            facts.format == ImageFormat.gif ||
            !isSafeToDecode(facts)
        ? null
        : removePhotoDetails(bytes);
  }

  @override
  Widget build(BuildContext context) {
    final details = _connection.details.value;
    final api = _session.api;
    final id = widget.boardId;
    return BoardView(
      controller: _connection.board,
      name: details?.name ?? _session.boardOf(widget.channelId)?.name ?? '',
      channel: _channel?.name ?? '',
      nameOf: (author) => _session.nameIn(widget.channelId, author),
      background: _background,
      hasGrid: details?.hasGrid ?? false,
      isKept: details?.isKept ?? false,
      onKeep: () => unawaited(_do(() => api.keepBoard(id))),
      onRename: (name) => unawaited(_do(() => api.changeBoard(id, name: name))),
      onShowGrid: (shows) =>
          unawaited(_do(() => api.changeBoard(id, hasGrid: shows))),
      onPickBackground: _isUploading
          ? null
          : () => unawaited(_pickBackground()),
      onRemoveBackground: details?.background == null
          ? null
          : () => unawaited(_do(() => api.setBoardBackground(id, null))),
      onClose: () => unawaited(_do(() => api.closeBoard(id))),
      notes: [
        if (_isUploading) const Muted('The picture is on its way…'),
        if (_refusal case final refusal?) Note(text: _wordsOf(refusal)),
        if (_problem case final problem?) Note(text: problem, isError: true),
        if (_isBackgroundMissing)
          Note(
            text: 'The picture could not be loaded',
            action: TextButton(
              onPressed: () => unawaited(_loadBackground(_backgroundId)),
              child: const Text('Try again'),
            ),
          ),
      ],
    );
  }

  static String _wordsOf(BoardRefusal refusal) => switch (refusal) {
    BoardRefusal.tooMuch => 'Slow down for a moment',
    BoardRefusal.full => 'This board is full. Erase something to draw more.',
    BoardRefusal.notAllowed => 'You may not do that on this board.',
    BoardRefusal.gone => 'That is not on the board any more.',
    BoardRefusal.invalid =>
      'The server did not take that. It may need a newer version of Null9.',
  };
}
