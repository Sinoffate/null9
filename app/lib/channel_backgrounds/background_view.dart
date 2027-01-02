import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../files/file_settings.dart';
import '../interfaces/scene_theme.dart';
import '../screens/menu_parts.dart';
import '../state/session.dart';
import '../state/settings.dart';
import '../theme/backdrop.dart';
import '../theme/palette.dart';
import '../theme/theme_picture.dart';
import 'background.dart';

/// So that going back to a channel does not load its picture again. Each is at most 1 MB.
final _loaded = Expando<Map<String, ThemePicture>>();
const _mostLoaded = 8;

/// A picture that is here already, or null.
ThemePicture? loadedBackground(Null9Api api, String id) => _loaded[api]?[id];

/// Null if it isn't one that the app would have made itself. The server is not trusted to
/// have checked. Throws an [ApiException].
Future<ThemePicture?> loadBackground(Null9Api api, String id) async {
  final picture = await _check(await api.readBackground(id));
  if (picture == null) return null;
  final all = _loaded[api] ??= {};
  if (all.length >= _mostLoaded) all.remove(all.keys.first);
  return all[id] = picture;
}

/// Apart from the rest, so that the other thread gets nothing but the bytes.
Future<ThemePicture?> _check(Uint8List png) =>
    Isolate.run(() => ThemePicture.check(png));

/// Whether this person sees backgrounds at all on this device.
bool showsBackgrounds(Settings settings) =>
    settings.triesLater && settings.showsBackgrounds;

/// Hides the background of [channel] on this device, or shows it again. Null if it has none
/// that this person could see.
MenuAction? hideBackgroundAction(
  BuildContext context,
  Settings settings,
  Channel channel,
) {
  if (channel.background == null || !showsBackgrounds(settings)) return null;
  final messenger = ScaffoldMessenger.of(context);
  void hide({required bool isHidden}) =>
      settings.hideBackgroundOf(channel.id, isHidden: isHidden);
  if (settings.hidesBackgroundOf(channel.id)) {
    return MenuAction(
      Icons.visibility_outlined,
      'Show the background here',
      spoken: 'Show the background of ${channel.name}',
      () => hide(isHidden: false),
    );
  }
  return MenuAction(
    Icons.visibility_off_outlined,
    'Hide the background here',
    spoken: 'Hide the background of ${channel.name}',
    () {
      hide(isHidden: true);
      messenger
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            content: Text(
              'You no longer see the background of ${channel.name}.',
            ),
            action: SnackBarAction(
              label: 'Undo',
              onPressed: () => hide(isHidden: false),
            ),
          ),
        );
    },
  );
}

/// Puts the background of [channel] behind it, in place of the backdrop of the person's
/// theme.
class ChannelBackgroundView extends StatefulWidget {
  const ChannelBackgroundView({
    super.key,
    required this.session,
    required this.settings,
    required this.channel,
    required this.builder,
  });

  final Session session;
  final Settings settings;
  final Channel channel;

  /// Gets a line that offers to load a picture, for above the messages. It is empty while
  /// there is nothing to offer, but always there, so that what is below keeps its state.
  final Widget Function(BuildContext context, Widget offer) builder;

  @override
  State<ChannelBackgroundView> createState() => _ChannelBackgroundViewState();
}

class _ChannelBackgroundViewState extends State<ChannelBackgroundView> {
  Null9Api get _api => widget.session.api;

  /// The picture that was last asked for, so that one that fails waits for the next time.
  String? _askedFor;
  bool _isLoading = false;

  /// The picture on screen, which stays even if many others were loaded since.
  ({String id, ThemePicture picture})? _shown;

  /// The last palette and what it was made from, because a new one makes every button fade.
  ((Palette, ChannelBackground, ThemePicture?), Palette)? _made;

  /// What to show here. Null for the person's own backdrop.
  ChannelBackground? get _background {
    final ChannelBackgroundView(:settings, :channel) = widget;
    return channel.kind == ChannelKind.text &&
            showsBackgrounds(settings) &&
            !settings.hidesBackgroundOf(channel.id) &&
            !MediaQuery.highContrastOf(context)
        ? channel.background
        : null;
  }

  @override
  void didUpdateWidget(ChannelBackgroundView old) {
    super.didUpdateWidget(old);
    if (widget.channel.id != old.channel.id) _askedFor = null;
  }

  Future<void> _load(String id) async {
    _askedFor = id;
    _isLoading = true;
    try {
      await loadBackground(_api, id);
    } on ApiException {
      // The own backdrop is there, and the channel asks again when it is opened again.
    }
    if (mounted && _askedFor == id) setState(() => _isLoading = false);
  }

  Palette _paletteFor(
    Palette own,
    ChannelBackground background,
    ThemePicture? picture,
  ) {
    final from = (own, background, picture);
    if (_made case (final before, final palette)? when before == from) {
      return palette;
    }
    final palette = own.behind(scene: background.scene, picture: picture);
    _made = (from, palette);
    return palette;
  }

  Widget _offer(String id) => Padding(
    padding: context.palette.notice,
    child: Container(
      padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
      decoration: BoxDecoration(
        color: context.palette.panel,
        borderRadius: context.palette.corners,
      ),
      child: Row(
        spacing: 12,
        children: [
          Icon(Icons.image_outlined, color: context.palette.muted),
          const Expanded(
            child: Text(
              'This channel has a background picture. You load pictures only '
              'when you ask.',
              style: TextStyle(fontSize: 15),
            ),
          ),
          OutlinedButton(
            onPressed: _isLoading
                ? null
                : () => setState(() => unawaited(_load(id))),
            child: Text(_isLoading ? 'Loading' : 'Load it'),
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.settings,
    builder: (context, _) {
      final background = _background;
      final id = background?.pictureId;
      final picture = id == null
          ? null
          : loadedBackground(_api, id) ??
                (_shown?.id == id ? _shown?.picture : null);
      _shown = id == null || picture == null
          ? null
          : (id: id, picture: picture);
      final waits = id != null && picture == null;
      final loadsAlone = FileSettings.loadsPictures(context);
      if (waits && loadsAlone && _askedFor != id) unawaited(_load(id));
      final palette = background == null || waits
          ? null
          : _paletteFor(context.palette, background, picture);
      // One shape of the tree with and without one, so that what someone types stays.
      return Theme(
        data: palette == null
            ? Theme.of(context)
            : SceneTheme.themeIn(context, palette),
        child: Stack(
          fit: StackFit.expand,
          children: [
            palette == null
                ? const SizedBox.expand()
                : RepaintBoundary(
                    child: ColoredBox(
                      color: palette.main,
                      child: BackdropArt(palette),
                    ),
                  ),
            Builder(
              builder: (context) => widget.builder(
                context,
                waits && !loadsAlone ? _offer(id) : const SizedBox.shrink(),
              ),
            ),
          ],
        ),
      );
    },
  );
}
