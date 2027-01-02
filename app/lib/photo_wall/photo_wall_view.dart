import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../screens/parts.dart';
import '../files/file_list.dart';
import '../profiles/person_picture.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'models.dart';
import 'photo_wall.dart';
import 'wall_tile.dart';

/// The pictures that people put on the wall of the server on screen, by month.
class PhotoWallView extends StatefulWidget {
  const PhotoWallView({super.key, required this.session, required this.onOpen});

  final Session session;

  /// Opens a picture. [isYearAgo] is for the one above the others.
  final void Function(WallPicture picture, {required bool isYearAgo}) onOpen;

  @override
  State<PhotoWallView> createState() => _PhotoWallViewState();
}

class _PhotoWallViewState extends State<PhotoWallView> {
  static const _gap = 10.0;

  final _scroll = ScrollController();
  bool _isBusy = false;
  String? _problem;

  Session get _session => widget.session;
  PhotoWall get _wall => _session.photoWall;
  late final Listenable _news = Listenable.merge([_session, _wall]);

  @override
  void initState() {
    super.initState();
    _news.addListener(_onNews);
    _scroll.addListener(_look);
    _loadIfOld();
  }

  @override
  void dispose() {
    _news.removeListener(_onNews);
    _scroll.dispose();
    super.dispose();
  }

  void _onNews() {
    _loadIfOld();
    setState(() {});
  }

  /// After a problem, the person decides when to try again.
  void _loadIfOld() {
    final serverId = _session.serverId;
    if (serverId != null &&
        _wall.isStale(serverId) &&
        _wall.problemOf(serverId) == null) {
      unawaited(_wall.load(serverId));
    }
  }

  void _loadAgain() {
    unawaited(_wall.load(_session.serverId!));
    setState(() {});
  }

  /// Loads older pictures once the end is near.
  void _look() {
    if (!mounted || _isBusy || _problem != null || !_scroll.hasClients) return;
    final serverId = _session.serverId;
    if (serverId == null || !_wall.hasMore(serverId)) return;
    if (_scroll.position.extentAfter < 800) unawaited(_loadOlder(serverId));
  }

  Future<void> _loadOlder(String serverId) async {
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      await _wall.loadOlder(serverId);
    } on ApiException catch (error) {
      _problem = error.message;
    }
    if (!mounted) return;
    setState(() => _isBusy = false);
    // What came may not fill the page, or be from a channel that is gone.
    WidgetsBinding.instance.addPostFrameCallback((_) => _look());
  }

  bool _isHere(WallPicture picture) =>
      _session.loadedChannel(picture.message.channelId) != null;

  /// [pictures] by the month that they were sent in, as it was where the person is.
  List<List<WallPicture>> _byMonth(List<WallPicture> pictures) {
    final months = <List<WallPicture>>[];
    for (final picture in pictures) {
      final time = picture.message.createdAt;
      final last = months.lastOrNull?.first.message.createdAt;
      if (last == null || last.year != time.year || last.month != time.month) {
        months.add([]);
      }
      months.last.add(picture);
    }
    return months;
  }

  Widget _yearAgo(WallPicture picture, double width) {
    final palette = context.palette;
    final message = picture.message;
    final isNarrow = width < MediaQuery.textScalerOf(context).scale(560);
    final poster = posterOf(_session, picture);
    final image = SizedBox(
      width: isNarrow ? double.infinity : 260,
      height: 146,
      child: ClipRRect(
        borderRadius: palette.corners,
        child: mayBePicture(picture.file)
            ? CutPicture(api: _session.api, file: picture.file)
            : ColoredBox(
                color: palette.main,
                child: Center(child: FileFacts(picture.file)),
              ),
      ),
    );
    final text = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 6,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          children: [
            Icon(Icons.schedule, size: 16, color: palette.muted),
            Flexible(
              child: Text(
                'A year ago today',
                style: TextStyle(fontSize: 14, color: palette.muted),
              ),
            ),
          ],
        ),
        Text(
          dayInWords(message.createdAt, withYear: true),
          style: palette.heading(18),
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          children: [
            PersonPicture(
              id: message.authorId,
              name: message.authorName,
              size: 22,
            ),
            Flexible(
              child: Text(
                '${poster == 'you' ? 'You' : poster}, '
                'in ${channelOf(_session, picture)}',
                style: TextStyle(fontSize: 15, color: palette.muted),
              ),
            ),
          ],
        ),
      ],
    );
    return Material(
      color: palette.panel,
      borderRadius: palette.corners,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => widget.onOpen(picture, isYearAgo: true),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: isNarrow
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 12,
                  children: [image, text],
                )
              : Row(
                  spacing: 18,
                  children: [
                    image,
                    Expanded(child: text),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _instead({
    required IconData icon,
    required String title,
    required String text,
    Widget? action,
  }) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(
        border: Border.all(color: palette.line),
        borderRadius: palette.corners,
      ),
      child: Column(
        spacing: 12,
        children: [
          Icon(icon, size: 30),
          Text(title, textAlign: TextAlign.center, style: palette.heading(18)),
          Text(
            text,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 15, color: palette.muted),
          ),
          ?action,
        ],
      ),
    );
  }

  /// Only someone who can fill the wall gets to see it empty.
  Widget _empty() => _instead(
    icon: Icons.image_outlined,
    title: 'No pictures here yet',
    text:
        'Open the menu of a message with a picture, and choose "Keep", then '
        '"Put on the wall".',
  );

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final serverId = _session.serverId;
    if (serverId == null) return const SizedBox.shrink();
    final all = _wall.of(serverId);
    final problem = _wall.problemOf(serverId);
    if (all == null) {
      if (problem == null) {
        return const Center(child: Text('Loading the wall…'));
      }
      return ListView(
        padding: palette.page(),
        children: [
          _instead(
            icon: Icons.warning_amber_rounded,
            title: 'The wall could not be loaded',
            text: problem.message,
            action: OutlinedButton(
              onPressed: _loadAgain,
              child: const Text('Try again'),
            ),
          ),
        ],
      );
    }
    final pictures = all.where(_isHere).toList();
    final hasMore = _wall.hasMore(serverId);
    final yearAgo = _wall.yearAgo(serverId);
    // The first page may be too short to scroll.
    WidgetsBinding.instance.addPostFrameCallback((_) => _look());
    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth - palette.inset * 2;
        final columns = ((width + _gap) / (150 + _gap)).floor().clamp(1, 4);
        final tile = (width - _gap * (columns - 1)) / columns;
        final sides = EdgeInsets.symmetric(horizontal: palette.inset);
        Widget one(Widget child, {double top = 0, double bottom = 0}) =>
            SliverPadding(
              padding: sides.copyWith(top: top, bottom: bottom),
              sliver: SliverToBoxAdapter(child: child),
            );
        return CustomScrollView(
          key: PageStorageKey('wall of $serverId'),
          controller: _scroll,
          slivers: [
            if (problem != null)
              one(
                Note(
                  text: problem.message,
                  action: OutlinedButton(
                    onPressed: _loadAgain,
                    child: const Text('Try again'),
                  ),
                ),
                bottom: 16,
              ),
            if (yearAgo != null && _isHere(yearAgo))
              one(_yearAgo(yearAgo, width), top: 4),
            if (pictures.isEmpty && !hasMore) one(_empty(), top: 4),
            for (final month in _byMonth(pictures)) ...[
              one(
                Semantics(
                  header: true,
                  child: Text(
                    MaterialLocalizations.of(context)
                        .formatMonthYear(month.first.message.createdAt),
                    style: palette.heading(15),
                  ),
                ),
                top: 20,
                bottom: 12,
              ),
              SliverPadding(
                padding: sides,
                sliver: SliverGrid.builder(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    crossAxisSpacing: _gap,
                    mainAxisSpacing: _gap,
                    // A clip needs room for its name and its button.
                    mainAxisExtent: max(
                      tile * 0.56,
                      MediaQuery.textScalerOf(context).scale(124),
                    ),
                  ),
                  itemCount: month.length,
                  itemBuilder: (context, index) => WallTile(
                    key: ValueKey(month[index].file.id),
                    session: _session,
                    picture: month[index],
                    onOpen: () => widget.onOpen(month[index], isYearAgo: false),
                  ),
                ),
              ),
            ],
            if (_problem case final text?)
              one(
                Note(
                  text: text,
                  action: OutlinedButton(
                    onPressed: () => unawaited(_loadOlder(serverId)),
                    child: const Text('Try again'),
                  ),
                ),
                top: 16,
              )
            else if (hasMore)
              one(
                const Center(child: Text('Loading older pictures…')),
                top: 16,
              ),
            const SliverToBoxAdapter(child: SizedBox(height: 28)),
          ],
        );
      },
    );
  }
}
