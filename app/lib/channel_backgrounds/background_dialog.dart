import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../files/file_picker.dart';
import '../message_body/message_body.dart';
import '../permissions/parts.dart';
import '../permissions/ranks.dart';
import '../screens/message_tile.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/backdrop.dart';
import '../theme/look.dart';
import '../theme/make_theme_picture.dart';
import '../theme/palette.dart';
import '../theme/pick_theme_picture.dart';
import '../theme/theme_picture.dart';
import 'background.dart';
import 'background_view.dart';

/// Lets someone who manages [channel] choose what stands behind its messages.
Future<void> showBackgroundDialog(
  BuildContext context,
  Session session,
  Channel channel, {
  FilePicker picker = const SystemFilePicker(),
}) => showDialog<void>(
  context: context,
  builder: (_) =>
      _BackgroundDialog(session: session, channel: channel, picker: picker),
);

/// A drawing or a picture in the colours of this person. Both null for nothing.
typedef _Art = ({Scene scene, ThemePicture? picture});

/// With neither, a channel shows the person's own backdrop.
Palette _paletteFor(Palette own, _Art art) =>
    art == (scene: Scene.none, picture: null)
    ? own
    : own.behind(scene: art.scene, picture: art.picture);

/// [art] over the background of the theme, as large as there is room.
class _ArtBox extends StatelessWidget {
  const _ArtBox(this.art, {this.isTiny = false});

  final _Art art;

  /// Whether it shows a whole page made smaller. Drawings have lines and dots of a fixed size,
  /// so there would be only a few of them otherwise.
  final bool isTiny;

  @override
  Widget build(BuildContext context) {
    final palette = _paletteFor(context.palette, art);
    final drawn = BackdropArt(palette, isSmall: true);
    return ClipRRect(
      borderRadius: palette.corners,
      child: ColoredBox(
        color: palette.main,
        // A window asks everything in it for its size, and the art can't answer that.
        child: Stack(
          children: [
            Positioned.fill(
              child: isTiny
                  ? FittedBox(
                      fit: BoxFit.cover,
                      child: SizedBox(width: 560, height: 340, child: drawn),
                    )
                  : drawn,
            ),
          ],
        ),
      ),
    );
  }
}

/// A small one of what a channel has now.
class BackgroundThumb extends StatelessWidget {
  const BackgroundThumb({
    super.key,
    required this.session,
    required this.background,
  });

  final Session session;
  final ChannelBackground? background;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 84,
    height: 52,
    child: _ArtBox((
      scene: background?.scene ?? Scene.none,
      // Only if it is here already, or this would load what the person didn't ask for.
      picture: switch (background?.pictureId) {
        null => null,
        final id => loadedBackground(session.api, id),
      },
    ), isTiny: true),
  );
}

class _BackgroundDialog extends StatefulWidget {
  const _BackgroundDialog({
    required this.session,
    required this.channel,
    required this.picker,
  });

  final Session session;

  /// As it was when the window opened.
  final Channel channel;
  final FilePicker picker;

  @override
  State<_BackgroundDialog> createState() => _BackgroundDialogState();
}

class _BackgroundDialogState extends State<_BackgroundDialog> {
  Session get _session => widget.session;

  /// What the channel had when this person last saw it here.
  late ChannelBackground? _before = widget.channel.background;

  /// What is chosen. Null for what the channel has.
  _Art? _art;
  bool _isGettingPicture = false;
  bool _isSaving = false;
  String? _problem;

  /// What the channel has, as far as it is here.
  _Art get _now => (
    scene: _before?.scene ?? Scene.none,
    picture: switch (_before?.pictureId) {
      null => null,
      final id => loadedBackground(_session.api, id),
    },
  );

  /// Whether the channel has a picture, and none was chosen in its place.
  bool get _keepsPicture => _art == null && _before?.pictureId != null;

  void _pick(Scene scene) => setState(() {
    _problem = null;
    final isSame = scene == (_before?.scene ?? Scene.none) && !_hasPicture;
    _art = isSame ? null : (scene: scene, picture: null);
  });

  bool get _hasPicture => _before?.pictureId != null;

  Future<void> _pickPicture() async {
    setState(() {
      _problem = null;
      _isGettingPicture = true;
    });
    final behind = context.palette.main;
    ThemePicture? picture;
    String? problem;
    try {
      picture = await pickThemePicture(widget.picker, behind: behind);
    } on ThemePictureProblem catch (error) {
      problem = error.message;
    }
    if (!mounted) return;
    setState(() {
      if (picture != null) _art = (scene: Scene.none, picture: picture);
      _problem = problem;
      _isGettingPicture = false;
    });
  }

  Future<void> _save(_Art art) async {
    final Session(:api) = _session;
    final id = widget.channel.id;
    // The answer of the server can come after the news of this very change.
    _isSaving = true;
    try {
      await switch (art) {
        (scene: _, :final picture?) => api.setBackgroundPicture(
          id,
          picture.png,
        ),
        (scene: Scene.none, picture: _) => api.removeBackground(id),
        (:final scene, picture: _) => api.setBackgroundScene(id, scene.name),
      };
    } on ApiException {
      _isSaving = false;
      rethrow;
    }
    await _session.reload();
  }

  Widget _card({
    required String name,
    required bool isPicked,
    required VoidCallback? onTap,
    required Widget child,
  }) {
    final palette = context.palette;
    return Semantics(
      button: true,
      selected: isPicked,
      enabled: onTap != null,
      label: name,
      excludeSemantics: true,
      onTap: onTap,
      child: SizedBox(
        width: 116,
        child: Material(
          type: MaterialType.transparency,
          shape: RoundedRectangleBorder(
            borderRadius: palette.corners,
            side: BorderSide(
              width: 2,
              color: isPicked ? palette.warning : palette.line,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 6,
                children: [
                  SizedBox(height: 62, width: double.infinity, child: child),
                  Row(
                    spacing: 4,
                    children: [
                      if (isPicked) const Icon(Icons.check, size: 16),
                      Expanded(
                        child: Text(
                          name,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: isPicked ? FontWeight.bold : null,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _choices(_Art shown) {
    final hasPicture = shown.picture != null || _keepsPicture;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final MapEntry(key: scene, value: name) in sceneNames.entries)
          _card(
            name: name,
            isPicked: !hasPicture && shown.scene == scene,
            onTap: () => _pick(scene),
            child: _ArtBox((scene: scene, picture: null), isTiny: true),
          ),
        _card(
          name: _isGettingPicture ? 'Getting it ready' : 'Own picture',
          isPicked: hasPicture,
          onTap: _isGettingPicture ? null : () => unawaited(_pickPicture()),
          child: shown.picture == null
              ? Icon(Icons.image_outlined, color: context.palette.muted)
              : _ArtBox(shown, isTiny: true),
        ),
      ],
    );
  }

  /// Made-up messages, drawn with the same parts as real ones.
  Widget _preview(_Art shown) {
    final palette = _paletteFor(context.palette, shown);
    final day = DateTime(2026, 1, 1, 18);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 6,
      children: [
        const Muted('How it looks to you'),
        Semantics(
          label: 'Preview of the background',
          image: true,
          excludeSemantics: true,
          child: ExcludeFocus(
            child: IgnorePointer(
              child: Theme(
                data: palette.theme,
                child: Stack(
                  children: [
                    Positioned.fill(child: _ArtBox(shown)),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 60, 14, 14),
                      child: Column(
                        spacing: palette.gap,
                        children: [
                          for (final (minute, name, text) in const [
                            (2, 'Tess', 'We need one more healer.'),
                            (10, 'Mako', 'Same hill as last time?'),
                          ])
                            MessageFrame(
                              authorId: '${name.length}$name',
                              name: name,
                              time: day.add(Duration(minutes: minute)),
                              children: [
                                MessageBody(
                                  text: text,
                                  mentionName: (id) => id,
                                ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (_keepsPicture && shown.picture == null)
          const Muted('Your app has not loaded the picture of this channel.'),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _session,
    builder: (context, _) {
      final name = widget.channel.name;
      final there = _session.channelOf(widget.channel.id)?.background;
      final isOutdated = !_isSaving && there != _before;
      final art = _art;
      final shown = art ?? _now;
      final isWide = MediaQuery.sizeOf(context).width >= 920;
      return ActionDialog(
        session: _session,
        title: 'Background of $name',
        width: isWide ? 800 : 500,
        action: 'Save',
        onAction: art == null || isOutdated || _isGettingPicture
            ? null
            : () => _save(art),
        children: [
          if (isOutdated)
            Note(
              icon: Icons.info_outline,
              text:
                  'Someone chose another background a moment ago.'
                  '${art == null ? '' : ' Yours is not saved.'}',
              isBelow: true,
              action: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (art != null)
                    OutlinedButton(
                      onPressed: () => setState(() => _before = there),
                      child: const Text('Go on with mine'),
                    ),
                  FilledButton(
                    onPressed: () => setState(() {
                      _before = there;
                      _art = null;
                    }),
                    child: const Text('Keep the new one'),
                  ),
                ],
              ),
            ),
          if (isWide)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 20,
              children: [
                SizedBox(width: 4 * 116 + 3 * 8, child: _choices(shown)),
                Expanded(child: _preview(shown)),
              ],
            )
          else ...[
            _preview(shown),
            _choices(shown),
          ],
          if (_problem case final problem?)
            Problem('$problem Nothing was sent.'),
          Muted(
            'Everyone who can see $name sees it, unless they turned backgrounds '
            "off. Drawings take the colors of each person's theme. A picture is "
            'sent without the place, time and camera, and stands still. The '
            "change is in the server's log.",
          ),
        ],
      );
    },
  );
}
