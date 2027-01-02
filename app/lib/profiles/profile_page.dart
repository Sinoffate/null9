import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../celebrations/own_days.dart';
import '../files/file_picker.dart';
import '../files/image_check.dart';
import '../permissions/ranks.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/look.dart';
import '../theme/palette.dart';
import '../theme/person_looks.dart';
import 'banner.dart';
import 'make_banner.dart';
import 'person_name.dart';
import 'person_picture.dart';
import 'picture_frame.dart';
import 'profile_editor.dart';

/// Where people choose the color of their name, the frame around their picture and their
/// banner. Nothing of it goes out before they save.
class ProfilePage extends StatefulWidget {
  const ProfilePage({
    super.key,
    required this.session,
    this.picker = const SystemFilePicker(),
  });

  final Session session;
  final FilePicker picker;

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  Session get _session => widget.session;

  /// What the person picked since the last save. Null where they changed nothing.
  ({String? word})? _pickedEffect, _pickedFrame;

  /// Without a picture, it takes the banner away.
  ({Uint8List? png})? _pickedBanner;

  /// What is going on, so that nothing else starts meanwhile.
  String? _busy;
  String? _bannerProblem;
  String? _problem;
  bool _isSaved = false;

  final _scroll = ScrollController();
  final _previewKey = GlobalKey();
  bool _isAtPreview = false;

  String? get _effect => switch (_pickedEffect) {
    null => _session.account.nameEffect,
    (:final word) => word,
  };
  String? get _frame => switch (_pickedFrame) {
    null => _session.account.frame,
    (:final word) => word,
  };

  bool get _hasNewLook =>
      _effect != _session.account.nameEffect ||
      _frame != _session.account.frame;
  bool get _hasNewBanner => switch (_pickedBanner) {
    null => false,
    (:final png) => png != null || _session.account.banner != null,
  };
  bool get _isChanged => _hasNewLook || _hasNewBanner;

  /// Null without one.
  ImageProvider? get _banner {
    if (_pickedBanner case (:final png)) {
      return png == null ? null : MemoryImage(png);
    }
    final id = _session.account.banner;
    return id == null ? null : BannerImage(_session.banners, id);
  }

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    final isThere = _scroll.position.extentAfter < 80;
    if (isThere != _isAtPreview) setState(() => _isAtPreview = isThere);
  }

  void _change(VoidCallback change) => setState(() {
    change();
    _problem = null;
    _isSaved = false;
  });

  void _undo() => _change(() {
    _pickedEffect = _pickedFrame = null;
    _pickedBanner = null;
    _bannerProblem = null;
  });

  Future<void> _save() async {
    setState(() {
      _busy = 'Saving…';
      _problem = null;
      _isSaved = false;
    });
    String? problem;
    try {
      // Only what changed, because the server takes only so many changes at once.
      if (_hasNewLook) {
        final (effect, frame) = (_effect, _frame);
        await _session.changeProfile(
          (api) => api.setLook(nameEffect: effect, frame: frame),
        );
      }
      _pickedEffect = _pickedFrame = null;
      if (_hasNewBanner) {
        final png = _pickedBanner!.png;
        await _session.changeProfile(
          (api) => png == null ? api.removeBanner() : api.setBanner(png),
        );
      }
      _pickedBanner = null;
    } on ApiException catch (error) {
      problem = error.problem == ApiProblem.tooFast
          ? 'You changed this often. You can save again in a minute.'
          : error.message;
    }
    if (!mounted) return;
    setState(() {
      _busy = null;
      _problem = problem;
      _isSaved = problem == null;
    });
  }

  Future<void> _pickBanner() async {
    _change(() {
      _busy = 'Getting the picture ready…';
      _bannerProblem = null;
    });
    String? problem;
    ui.Image? image;
    try {
      final file = (await widget.picker.pick()).firstOrNull;
      if (file != null) {
        if (file.size > maxImageBytes) throw BannerProblem.tooLarge;
        final bytes = BytesBuilder(copy: false);
        await file.read(maxImageBytes).forEach(bytes.add);
        image = await openForBanner(bytes.takeBytes());
        if (!mounted) return;
        final behind = context.palette.main;
        final at = await showDialog<double>(
          context: context,
          builder: (_) => _ChoosePart(image!),
        );
        if (at != null) {
          final png = await makeBanner(image, at: at, behind: behind);
          _pickedBanner = (png: png);
        }
      }
    } on BannerProblem catch (error) {
      problem = error.message;
    } on FileSystemException {
      problem = 'That file could not be read, or it is too large.';
    } finally {
      image?.dispose();
    }
    if (!mounted) return;
    setState(() {
      _busy = null;
      _bannerProblem = problem;
    });
  }

  void _editRest() => unawaited(
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Name, picture and text'),
        content: SizedBox(width: 440, child: ProfileEditor(session: _session)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    ),
  );

  void _showPreview() {
    if (_previewKey.currentContext case final preview?) {
      unawaited(
        Scrollable.ensureVisible(
          preview,
          alignment: 1,
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 250),
        ),
      );
    }
  }

  Widget _heading(String text, [String? below]) => Padding(
    padding: const EdgeInsets.only(top: 24, bottom: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 2,
      children: [
        PageHeading(text, size: 18),
        if (below != null)
          Text(
            below,
            style: TextStyle(fontSize: 15, color: context.palette.muted),
          ),
      ],
    ),
  );

  Widget _me() {
    final account = _session.account;
    final hidesDetails = StreamerScope.hidesDetails(context);
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 16,
      runSpacing: 12,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 16,
          children: [
            PersonPicture(
              id: account.id,
              name: account.displayName,
              size: 64,
              showsFrame: false,
            ),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    account.displayName,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  if (!hidesDetails)
                    Text(
                      '@${account.username}',
                      style: TextStyle(
                        fontSize: 15,
                        color: context.palette.muted,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
        OutlinedButton.icon(
          onPressed: _editRest,
          icon: const Icon(Icons.edit_outlined),
          label: const Text('Change name, picture or text'),
        ),
      ],
    );
  }

  /// A choice of [T], which starts with none.
  Widget _choices<T extends Enum>(
    String label,
    List<T> all, {
    required String? picked,
    required String Function(T) title,
    required Widget Function(T?) show,
    required void Function(String? word) onPicked,
  }) => Semantics(
    container: true,
    explicitChildNodes: true,
    label: label,
    child: LayoutBuilder(
      builder: (context, box) {
        const gap = 8.0;
        final columns = box.maxWidth >= 480 ? 5 : 3;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final one in [null, ...all])
              _Choice(
                title: one == null ? 'None' : title(one),
                // Rounded down, or the last one could go to the next line.
                width: ((box.maxWidth - gap * (columns - 1)) / columns)
                    .floorToDouble(),
                isPicked: picked == one?.name,
                onPicked: _busy != null ? null : () => onPicked(one?.name),
                child: show(one),
              ),
          ],
        );
      },
    ),
  );

  Widget _framed(PictureFrame? frame, double size) {
    final account = _session.account;
    final picture = PersonPicture(
      id: account.id,
      name: account.displayName,
      size: frame == null ? size : size * FramedPicture.inside,
      showsFrame: false,
    );
    return frame == null
        ? picture
        : FramedPicture(frame: frame, size: size, child: picture);
  }

  Widget _name(NameEffect? effect, double size) => EffectText(
    _session.account.displayName,
    effect: effect,
    style: TextStyle(
      fontSize: size,
      fontWeight: FontWeight.bold,
      color: context.palette.text,
    ),
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
  );

  List<Widget> _bannerPart() {
    final banner = _banner;
    final isBusy = _busy != null;
    final off = _session.serversWithoutMyBanner;
    final palette = context.palette;
    return [
      _heading(
        'Banner',
        'A picture at the top of your profile, three times as wide as high.',
      ),
      Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 12,
        children: [
          SizedBox(
            width: 240,
            child: ClipRRect(
              borderRadius: palette.corners,
              child: banner == null
                  ? AspectRatio(
                      aspectRatio: bannerShape,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          border: Border.all(color: palette.muted),
                          borderRadius: palette.corners,
                        ),
                        child: Icon(Icons.image_outlined, color: palette.muted),
                      ),
                    )
                  : ProfileBanner(banner),
            ),
          ),
          OutlinedButton.icon(
            onPressed: isBusy ? null : () => unawaited(_pickBanner()),
            icon: const Icon(Icons.image_outlined),
            label: Text(
              banner == null ? 'Choose a picture' : 'Choose another picture',
            ),
          ),
          if (banner != null)
            TextButton(
              onPressed: isBusy
                  ? null
                  : () => _change(() {
                      _pickedBanner = (png: null);
                      _bannerProblem = null;
                    }),
              child: const Text('Remove it'),
            ),
        ],
      ),
      if (_bannerProblem case final problem?)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Note(title: "Null9 can't use that picture.", text: problem),
        ),
      for (final server in off)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Note(
            icon: Icons.visibility_off_outlined,
            title: 'Your banner is off on ${server.name}.',
            text:
                'A moderator turned it off there, and a new one stays off too. It '
                'still shows on your other servers.',
          ),
        ),
    ];
  }

  Widget _preview() {
    final account = _session.account;
    final palette = context.palette;
    final effect = NameEffect.named(_effect);
    final frame = PictureFrame.named(_frame);
    final muted = TextStyle(fontSize: 15, color: palette.muted);
    final picture = _framed(frame, BannerHeader.pictureSize);
    final words = [
      _name(effect, 20),
      if (!StreamerScope.hidesDetails(context))
        Text('@${account.username}', style: muted),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 14,
      children: [
        Text('How others see you', style: muted),
        Container(
          clipBehavior: Clip.antiAlias,
          foregroundDecoration: BoxDecoration(
            border: Border.all(color: palette.line),
            borderRadius: palette.corners,
          ),
          decoration: BoxDecoration(
            color: palette.panel,
            borderRadius: palette.corners,
          ),
          padding: EdgeInsets.only(
            top: _banner == null ? BannerHeader.inset : 0,
            bottom: BannerHeader.inset,
          ),
          child: switch (_banner) {
            final banner? => BannerHeader(
              banner: ProfileBanner(banner),
              picture: picture,
              words: words,
            ),
            null => Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: BannerHeader.inset,
              ),
              child: Row(
                spacing: 16,
                children: [
                  picture,
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 2,
                      children: words,
                    ),
                  ),
                ],
              ),
            ),
          },
        ),
        Row(
          spacing: 10,
          children: [
            for (final (look, where) in const [
              (Look.standard, 'On dark'),
              (Look.light, 'On light'),
            ])
              Expanded(
                child: Theme(
                  data: Palette.of(look).theme,
                  child: Builder(
                    builder: (context) =>
                        _sample(context, effect, frame, where),
                  ),
                ),
              ),
          ],
        ),
        Text(_aboutRoles(), style: muted),
      ],
    );
  }

  Widget _sample(
    BuildContext context,
    NameEffect? effect,
    PictureFrame? frame,
    String where,
  ) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: palette.main,
        border: Border.all(color: palette.line),
        borderRadius: palette.corners,
      ),
      child: Row(
        spacing: 12,
        children: [
          _framed(frame, 40),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                EffectText(
                  _session.account.displayName,
                  effect: effect,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: palette.text,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  where,
                  style: TextStyle(fontSize: 14, color: palette.muted),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _aboutRoles() {
    final role = _session.colourRoleOf(_session.account.id);
    final server = _session.server;
    return role == null || server == null
        ? 'Where a role gives your name a color, people see that color. Your effect '
              'shows where no role has one.'
        : 'Your role "${role.name}" has a color on ${server.name}, so people there '
              'see that one. Your effect shows on servers where your role has '
              'none.';
  }

  Widget _state() => Semantics(
    liveRegion: true,
    child: Text(
      _busy ??
          (_isSaved && !_isChanged ? 'Saved' : 'Others see it once you save.'),
      style: TextStyle(fontSize: 14, color: context.palette.muted),
    ),
  );

  Widget _saveButton() => FilledButton(
    onPressed: _busy == null && _isChanged ? () => unawaited(_save()) : null,
    child: const Text('Save'),
  );

  VoidCallback? get _onUndo => _busy == null && _isChanged ? _undo : null;

  List<Widget> _editor() => [
    _me(),
    const SizedBox(height: 16),
    Divider(height: 1, color: context.palette.line),
    _heading(
      'Color of your name',
      'It stays still, and Null9 makes it stronger where it would be hard to '
          'read.',
    ),
    _choices(
      'Color of your name',
      NameEffect.values,
      picked: _effect,
      title: (effect) => effect.title,
      show: (effect) => _name(effect, 18),
      onPicked: (word) => _change(() => _pickedEffect = (word: word)),
    ),
    _heading(
      'Frame around your picture',
      'It shows wherever your picture is large enough.',
    ),
    _choices(
      'Frame around your picture',
      PictureFrame.values,
      picked: _frame,
      title: (frame) => frame.title,
      show: (frame) => _framed(frame, 44),
      onPicked: (word) => _change(() => _pickedFrame = (word: word)),
    ),
    ..._bannerPart(),
  ];

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _session,
    builder: (context, _) {
      final palette = context.palette;
      if (!_session.account.hasLooks) {
        return ListView(
          padding: palette.page(top: 12),
          children: [
            _me(),
            const SizedBox(height: 20),
            const Note(
              icon: Icons.info_outline,
              text:
                  'This server is too old for name effects, frames and banners. Its '
                  'owner can update it.',
            ),
          ],
        );
      }
      final problem = _problem == null ? null : Problem(_problem!);
      return LayoutBuilder(
        builder: (context, box) => box.maxWidth >= 860
            ? _wide(palette, problem)
            : _narrow(palette, problem),
      );
    },
  );

  Widget _wide(Palette palette, Widget? problem) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Expanded(
        child: ListView(
          padding: palette.page(top: 12),
          children: [
            ..._editor(),
            const SizedBox(height: 24),
            if (problem != null) ...[problem, const SizedBox(height: 12)],
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 16,
              runSpacing: 8,
              children: [
                _saveButton(),
                TextButton(
                  onPressed: _onUndo,
                  child: const Text('Undo changes'),
                ),
                _state(),
              ],
            ),
            DaysToCelebrate(session: _session, isNarrow: false),
          ],
        ),
      ),
      SizedBox(
        width: 340 + palette.inset,
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(0, 12, palette.inset, 28),
          child: _preview(),
        ),
      ),
    ],
  );

  Widget _narrow(Palette palette, Widget? problem) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Expanded(
        // All of it is there at once, so that the button below finds the preview.
        child: SingleChildScrollView(
          controller: _scroll,
          padding: palette.page(top: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ..._editor(),
              DaysToCelebrate(session: _session, isNarrow: true),
              const SizedBox(height: 24),
              KeyedSubtree(key: _previewKey, child: _preview()),
            ],
          ),
        ),
      ),
      DecoratedBox(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: palette.line)),
        ),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: palette.inset,
            vertical: 12,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              ?problem,
              if (_busy != null || _isSaved && !_isChanged) _state(),
              Row(
                spacing: 10,
                children: [
                  Expanded(
                    child: _isAtPreview
                        ? OutlinedButton(
                            onPressed: _onUndo,
                            child: const Text('Undo changes'),
                          )
                        : OutlinedButton(
                            // Its words fit on one line of a small phone.
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                            ),
                            onPressed: _showPreview,
                            child: const Text('See how it looks'),
                          ),
                  ),
                  Expanded(child: _saveButton()),
                ],
              ),
            ],
          ),
        ),
      ),
    ],
  );
}

class _Choice extends StatelessWidget {
  const _Choice({
    required this.title,
    required this.width,
    required this.isPicked,
    required this.onPicked,
    required this.child,
  });

  final String title;
  final double width;
  final bool isPicked;
  final VoidCallback? onPicked;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      button: true,
      selected: isPicked,
      inMutuallyExclusiveGroup: true,
      enabled: onPicked != null,
      label: title,
      excludeSemantics: true,
      onTap: onPicked,
      child: SizedBox(
        width: width,
        child: Material(
          color: palette.panel,
          shape: RoundedRectangleBorder(
            borderRadius: palette.corners,
            side: isPicked
                ? BorderSide(width: 2, color: palette.warning)
                : BorderSide.none,
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPicked,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: 10,
                    horizontal: 8,
                  ),
                  child: Column(
                    spacing: 6,
                    children: [
                      child,
                      Text(
                        title,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: isPicked ? FontWeight.bold : null,
                          color: isPicked ? palette.text : palette.muted,
                        ),
                      ),
                    ],
                  ),
                ),
                // Not only the color says which one it is.
                if (isPicked)
                  Positioned(
                    top: 6,
                    right: 6,
                    child: Icon(Icons.check, size: 16, color: palette.warning),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Asks which part of a picture becomes the banner. Gives a place from 0 to 1, along the
/// side that is too long.
class _ChoosePart extends StatefulWidget {
  const _ChoosePart(this.image);

  final ui.Image image;

  @override
  State<_ChoosePart> createState() => _ChoosePartState();
}

class _ChoosePartState extends State<_ChoosePart> {
  /// The dialog is still there for a moment after the page lets go of its own.
  late final _image = widget.image.clone();
  late final _size = Size(_image.width.toDouble(), _image.height.toDouble());
  late final _first = bannerPart(_size, 0);
  double _at = 0.5;

  /// How far the part can go, in pixels of the picture.
  double get _wayX => _size.width - _first.width;
  double get _wayY => _size.height - _first.height;
  bool get _canMove => max(_wayX, _wayY) >= 1;
  bool get _isTall => _wayY > _wayX;

  static const _step = 0.1;

  @override
  void dispose() {
    _image.dispose();
    super.dispose();
  }

  void _move(double by) => setState(() => _at = (_at + by).clamp(0.0, 1.0));

  void _drag(DragUpdateDetails details, double scale) {
    final (moved, way) = _isTall
        ? (details.delta.dy, _wayY)
        : (details.delta.dx, _wayX);
    _move(moved / (way * scale));
  }

  @override
  Widget build(BuildContext context) {
    const longest = 420.0, highest = 320.0;
    final scale = min(longest / _size.width, highest / _size.height);
    return CallbackShortcuts(
      bindings: {
        if (_canMove) ...{
          for (final key
              in _isTall
                  ? [LogicalKeyboardKey.arrowUp]
                  : [LogicalKeyboardKey.arrowLeft])
            SingleActivator(key): () => _move(-_step),
          for (final key
              in _isTall
                  ? [LogicalKeyboardKey.arrowDown]
                  : [LogicalKeyboardKey.arrowRight])
            SingleActivator(key): () => _move(_step),
        },
      },
      child: AlertDialog(
        title: const Text('Which part of it?'),
        scrollable: true,
        content: Column(
          spacing: 12,
          children: [
            Focus(
              autofocus: true,
              child: Semantics(
                image: true,
                label:
                    'Your picture. The part ${(_at * 100).round()} percent '
                    '${_isTall ? 'down' : 'to the right'} shows.',
                child: GestureDetector(
                  onPanUpdate: _canMove
                      ? (details) => _drag(details, scale)
                      : null,
                  // It gets smaller on a phone, without losing its shape.
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: CustomPaint(
                      size: _size * scale,
                      painter: _PartPainter(
                        _image,
                        bannerPart(_size, _at),
                        context.palette.accent,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (_canMove)
              Row(
                spacing: 8,
                children: [
                  for (final (text, icon, by) in [
                    if (_isTall) ...[
                      ('Up', Icons.keyboard_arrow_up, -_step),
                      ('Down', Icons.keyboard_arrow_down, _step),
                    ] else ...[
                      ('Left', Icons.keyboard_arrow_left, -_step),
                      ('Right', Icons.keyboard_arrow_right, _step),
                    ],
                  ])
                    OutlinedButton.icon(
                      onPressed: () => _move(by),
                      icon: Icon(icon),
                      label: Text(text),
                    ),
                ],
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, _at),
            child: const Text('Use it'),
          ),
        ],
      ),
    );
  }
}

class _PartPainter extends CustomPainter {
  const _PartPainter(this.image, this.part, this.colour);

  final ui.Image image;

  /// In pixels of the picture.
  final Rect part;
  final Color colour;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.width / image.width;
    final all = Offset.zero & size;
    final shown = Rect.fromLTRB(
      part.left * scale,
      part.top * scale,
      part.right * scale,
      part.bottom * scale,
    );
    canvas
      ..drawImageRect(
        image,
        Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
        all,
        Paint()..filterQuality = FilterQuality.medium,
      )
      ..drawPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(all)
          ..addRect(shown),
        Paint()..color = const Color(0xB3000000),
      )
      ..drawRect(
        shown.deflate(1),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = colour,
      );
  }

  @override
  bool shouldRepaint(_PartPainter old) =>
      old.image != image || old.part != part || old.colour != colour;
}
