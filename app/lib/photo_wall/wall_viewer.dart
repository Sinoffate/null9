import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../files/file_list.dart';
import '../files/file_saver.dart';
import '../files/shared_picture.dart';
import '../permissions/ranks.dart';
import '../profiles/person_picture.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'models.dart';
import 'wall_actions.dart';
import 'wall_tile.dart';

/// One picture of the wall, in the place of the channel, so that it never covers the buttons of
/// a call. The arrow keys or a swipe go to the next one.
class WallViewer extends StatefulWidget {
  const WallViewer({
    super.key,
    required this.session,
    required this.serverId,
    required this.picture,
    this.isAlone = false,
    this.isPhone = false,
    required this.onClose,
    required this.onShowMessage,
    this.saver = const SystemFileSaver(),
  });

  final Session session;
  final String serverId;

  /// The one to begin with.
  final WallPicture picture;

  /// Whether it is the one from a year ago, which may be far from the others that are loaded.
  final bool isAlone;
  final bool isPhone;
  final VoidCallback onClose;
  final void Function(Message message) onShowMessage;
  final FileSaver saver;

  @override
  State<WallViewer> createState() => _WallViewerState();
}

class _WallViewerState extends State<WallViewer> {
  late WallPicture _shown = widget.picture;
  final _zoom = TransformationController();
  bool _isZoomed = false;
  bool _isBusy = false;

  /// Whether it closes, or this person took it off themselves.
  bool _isDone = false;

  Session get _session => widget.session;
  late final Listenable _news = Listenable.merge([
    _session,
    _session.photoWall,
  ]);

  @override
  void initState() {
    super.initState();
    _zoom.addListener(_onZoom);
    _news.addListener(_onNews);
  }

  @override
  void dispose() {
    _news.removeListener(_onNews);
    _zoom.dispose();
    super.dispose();
  }

  void _onZoom() {
    final isZoomed = _zoom.value.getMaxScaleOnAxis() > 1.01;
    if (isZoomed != _isZoomed) setState(() => _isZoomed = isZoomed);
  }

  /// Those that the keys go through.
  List<WallPicture> get _all {
    final wall = _session.photoWall;
    return [
      for (final one
          in widget.isAlone
              ? [?wall.yearAgo(widget.serverId)]
              : wall.of(widget.serverId) ?? const <WallPicture>[])
        if (_session.loadedChannel(one.message.channelId) != null) one,
    ];
  }

  int _placeIn(List<WallPicture> all) =>
      all.indexWhere((one) => one.file.id == _shown.file.id);

  void _onNews() {
    if (_isDone) return;
    final all = _all;
    final at = _placeIn(all);
    if (at >= 0) return setState(() => _shown = all[at]);
    _isDone = true;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('This picture is no longer on the wall.')),
    );
    widget.onClose();
  }

  bool get _hasNext =>
      _placeIn(_all) < _all.length - 1 ||
      !widget.isAlone && _session.photoWall.hasMore(widget.serverId);

  Future<void> _go(int step) async {
    final messenger = ScaffoldMessenger.of(context);
    final to = _placeIn(_all) + step;
    if (to < 0 || to >= _all.length && !_hasNext) return;
    try {
      while (to >= _all.length && _hasNext) {
        await _session.photoWall.loadOlder(widget.serverId);
        if (!mounted) return;
      }
    } on ApiException catch (error) {
      messenger.showSnackBar(SnackBar(content: Text(error.message)));
      return;
    }
    if (to >= _all.length) return;
    _zoom.value = Matrix4.identity();
    setState(() => _shown = _all[to]);
  }

  Future<void> _takeOff({required bool showsMe}) async {
    setState(() => _isBusy = true);
    _isDone = true;
    final isOff = await takeOffWall(
      ScaffoldMessenger.of(context),
      _session,
      _shown.message,
      [_shown.file],
      showsMe: showsMe,
    );
    if (!mounted) return;
    if (isOff) return widget.onClose();
    _isDone = false;
    setState(() => _isBusy = false);
  }

  String get _placeAndTime {
    final time = _shown.message.createdAt;
    final day = DateUtils.isSameDay(time, DateTime.now()) ? 'today ' : '';
    return 'In ${channelOf(_session, _shown)}, '
        '$day${momentInWords(context, time)}';
  }

  String get _putBy {
    final mark = _shown.mark;
    final name = mark.putBy == _session.account.id ? 'You' : mark.putByName;
    return '$name put it on the wall';
  }

  Widget _title() {
    final palette = context.palette;
    final message = _shown.message;
    final isMine = message.authorId == _session.account.id;
    final detail = widget.isPhone ? _placeAndTime : '$_placeAndTime. $_putBy';
    return Row(
      spacing: 12,
      children: [
        if (!widget.isPhone)
          PersonPicture(
            id: message.authorId,
            name: message.authorName,
            size: 34,
            opensProfile: true,
          ),
        Expanded(
          child: Semantics(
            // A screen reader says where it is after each step.
            liveRegion: true,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isMine ? 'You' : message.authorName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: palette.roleOnMain(
                      _session.colourRoleOf(message.authorId)?.color,
                    ),
                  ),
                ),
                Text(
                  detail,
                  style: TextStyle(fontSize: 14, color: palette.muted),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  List<Widget> _buttons() {
    final mayTake = mayTakeOff(_session, _shown);
    return [
      OutlinedButton.icon(
        onPressed: () => widget.onShowMessage(_shown.message),
        icon: const Icon(Icons.chat_bubble_outline, size: 18),
        label: const Text('Show message'),
      ),
      OutlinedButton(
        onPressed: _isBusy
            ? null
            : () => unawaited(_takeOff(showsMe: !mayTake)),
        child: Text(mayTake ? 'Take off the wall' : 'It shows me. Take it off'),
      ),
    ];
  }

  Widget _picture() {
    final file = _shown.file;
    if (!mayBePicture(file)) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 16,
          children: [
            FileFacts(file),
            SaveFileButton(
              _session.api,
              file,
              saver: widget.saver,
              text: 'Download',
            ),
          ],
        ),
      );
    }
    return GestureDetector(
      onHorizontalDragEnd: _isZoomed
          ? null
          : (drag) {
              final speed = drag.primaryVelocity ?? 0;
              if (speed.abs() > 200) unawaited(_go(speed < 0 ? 1 : -1));
            },
      child: InteractiveViewer(
        transformationController: _zoom,
        panEnabled: _isZoomed,
        maxScale: 8,
        child: Center(
          child: Image(
            key: ValueKey(file.id),
            image: SharedPicture(_session.api, file.id, maxSide: 4096),
            semanticLabel: 'Picture ${file.name}',
            errorBuilder: (_, error, _) => Text(
              error is ApiException
                  ? 'It was not loaded. ${error.message}'
                  : 'This picture can’t be shown.',
            ),
          ),
        ),
      ),
    );
  }

  Widget _step(int step) {
    final isBack = step < 0;
    final mayGo = isBack ? _placeIn(_all) > 0 : _hasNext;
    return IconButton.filledTonal(
      tooltip: isBack ? 'Previous picture' : 'Next picture',
      onPressed: mayGo ? () => unawaited(_go(step)) : null,
      icon: Icon(isBack ? Icons.chevron_left : Icons.chevron_right),
    );
  }

  Widget _header() {
    final palette = context.palette;
    if (widget.isPhone) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
        child: Row(
          children: [
            IconButton(
              tooltip: 'Back',
              onPressed: widget.onClose,
              icon: const Icon(Icons.arrow_back),
            ),
            Expanded(child: _title()),
            if (mayBePicture(_shown.file))
              SaveFileButton(_session.api, _shown.file, saver: widget.saver),
          ],
        ),
      );
    }
    return Padding(
      padding: EdgeInsets.fromLTRB(palette.inset, 8, 12, 8),
      child: LayoutBuilder(
        builder: (context, box) {
          final buttons = Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: _buttons(),
          );
          final isNarrow =
              box.maxWidth < MediaQuery.textScalerOf(context).scale(720);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              Row(
                spacing: 12,
                children: [
                  Expanded(child: _title()),
                  if (!isNarrow) buttons,
                  if (mayBePicture(_shown.file))
                    SaveFileButton(
                      _session.api,
                      _shown.file,
                      saver: widget.saver,
                    ),
                  IconButton(
                    tooltip: 'Close picture',
                    onPressed: widget.onClose,
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              if (isNarrow) buttons,
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
            unawaited(_go(-1)),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
            unawaited(_go(1)),
        const SingleActivator(LogicalKeyboardKey.escape): widget.onClose,
      },
      child: Focus(
        autofocus: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _header(),
            Expanded(
              child: widget.isPhone
                  ? _picture()
                  : Padding(
                      padding: EdgeInsets.fromLTRB(
                        palette.inset,
                        0,
                        palette.inset,
                        20,
                      ),
                      child: Row(
                        spacing: 16,
                        children: [
                          _step(-1),
                          Expanded(child: _picture()),
                          _step(1),
                        ],
                      ),
                    ),
            ),
            if (widget.isPhone)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 8,
                  children: [
                    Text(
                      [
                        '$_putBy.',
                        if (_all.length > 1) 'Swipe for the next one.',
                      ].join(' '),
                      style: TextStyle(fontSize: 14, color: palette.muted),
                    ),
                    ..._buttons(),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
