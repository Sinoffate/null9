import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../big_screen/big_start.dart';
import '../api/models.dart';
import '../channel_backgrounds/background.dart';
import '../files/file_picker.dart';
import '../interfaces/app_interface.dart';
import '../interfaces/interface_picker.dart';
import '../interfaces/page_look.dart';
import '../interfaces/scene_theme.dart';
import '../permissions/parts.dart' show Muted;
import '../seasons/season.dart';
import '../seasons/season_choices.dart';
import '../state/session.dart';
import '../state/settings.dart';
import '../theme/backdrop.dart';
import '../theme/half_of_day.dart';
import '../theme/look.dart';
import '../theme/make_theme_picture.dart';
import '../theme/palette.dart';
import '../theme/reading.dart';
import '../theme/sign_shapes.dart';
import '../theme/pick_theme_picture.dart';
import '../theme/theme_file.dart';
import '../theme_sharing/server_themes.dart';
import '../theme_sharing/share_theme_dialog.dart';
import 'colour_dialog.dart';
import 'day_themes.dart';
import 'easier_reading.dart';
import 'look_preview.dart';
import 'segments.dart';
import 'parts.dart';
import 'theme_files.dart';
import 'thumb_choice.dart';

/// Where people make the app their own. Every change shows at once.
class LookPage extends StatefulWidget {
  const LookPage({
    super.key,
    required this.settings,
    this.session,
    this.files = const SystemThemeFiles(),
    this.picker = const SystemFilePicker(),
  });

  final Settings settings;

  /// Null where there is nobody to share a theme with.
  final Session? session;
  final ThemeFiles files;

  /// For a picture behind the messages.
  final FilePicker picker;

  @override
  State<LookPage> createState() => _LookPageState();
}

class _LookPageState extends State<LookPage> {
  Settings get _settings => widget.settings;

  /// The half whose theme this page changes, while the person has two.
  HalfOfDay _edited = HalfOfDay.day;

  /// The theme that this page changes.
  Look get _look =>
      _settings.followsDay ? _settings.themeFor(_edited) : _settings.look;

  /// The theme that says where things are, which is that of the day while there are two.
  Look get _layoutLook =>
      _settings.followsDay ? _settings.themeFor(HalfOfDay.day) : _settings.look;

  /// The colours of the theme that this page changes. The app itself can have those of an
  /// interface, or of the other half of the day.
  Palette get _own => _settings.followsDay
      ? halfPalette(_settings, _edited)
      : ownPalette(_settings);

  String? _problem;

  /// Why there is no new picture behind the messages.
  String? _pictureProblem;
  bool _isGettingPicture = false;

  static const _changedName = 'My theme';

  void _pick(Look look) {
    setState(() => _problem = null);
    if (_settings.followsDay) {
      _settings.setThemeFor(_edited, look);
    } else {
      _settings.look = look;
    }
  }

  void _change(Look look) => _pick(look.copyWith(name: _changedName));

  void _changeLayout(Look look) => _settings.followsDay
      ? _settings.setThemeFor(HalfOfDay.day, look.copyWith(name: _changedName))
      : _change(look);

  /// Whether [theme] is the one that this page changes. With two, that does not depend on
  /// the layout, because turning them on can give a ready-made one another.
  bool _isPicked(Look theme) =>
      theme == _look ||
      _settings.followsDay &&
          theme ==
              _look.copyWith(
                side: theme.side,
                spacing: theme.spacing,
                textSize: theme.textSize,
              );

  void _say(String text, {SnackBarAction? action}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(text), action: action));
  }

  Future<void> _save() async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _NameDialog(_look.name),
    );
    if (name == null || !mounted) return;
    final theme = _look.copyWith(name: name);
    _settings.saveTheme(theme);
    _pick(theme);
  }

  void _delete(Look theme) {
    // Also while there is one theme for all day, so that "Undo" puts back everything.
    final halves = [
      for (final half in HalfOfDay.values)
        if (_settings.themeFor(half) == theme) half,
    ];
    _settings.deleteTheme(theme);
    final instead = [
      if (_settings.followsDay)
        for (final half in halves)
          'the ${half.name} uses ${_settings.themeFor(half).name}',
    ].join(' and ');
    _say(
      instead.isEmpty
          ? '${theme.name} is deleted.'
          : '${theme.name} is deleted, so $instead.',
      action: SnackBarAction(
        label: 'Undo',
        onPressed: () {
          _settings.saveTheme(theme);
          for (final half in halves) {
            _settings.setThemeFor(half, theme);
          }
        },
      ),
    );
  }

  Future<void> _attempt(Future<void> Function() action) async {
    setState(() => _problem = null);
    try {
      await action();
    } on ThemeFileException catch (error) {
      if (mounted) setState(() => _problem = error.message);
    }
  }

  Future<void> _import(Future<List<int>?> Function() get) => _attempt(() async {
    final bytes = await get();
    if (bytes == null || !mounted) return;
    final read = await readTheme(bytes);
    if (!mounted) return;
    final theme = _settings.keepTheme(read);
    _pick(theme);
    _say('${theme.name} is imported.');
  });

  Future<void> _export() => _attempt(() async {
    final isSaved = await widget.files.save(
      themeFileName(_look),
      writeTheme(_look),
    );
    if (isSaved) _say('The theme is saved as a file.');
  });

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: writeTheme(_look)));
    _say('The theme is copied.');
  }

  void _post(Session session, List<Channel> channels) => unawaited(
    showDialog<void>(
      context: context,
      builder: (_) =>
          ShareThemeDialog(session: session, theme: _look, channels: channels),
    ),
  );

  Widget _postButton(Session session) => ListenableBuilder(
    listenable: session,
    builder: (context, _) {
      final channels = channelsForThemes(session);
      return OutlinedButton(
        onPressed: channels.isEmpty ? null : () => _post(session, channels),
        child: const Text('Post in a channel'),
      );
    },
  );

  /// The themes that others shared, for the server on screen.
  Widget _serverThemes(Session session) => ListenableBuilder(
    listenable: session,
    builder: (context, _) {
      final server = session.server;
      if (server == null) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            onPressed: () => unawaited(
              showServerThemes(
                context,
                session: session,
                settings: _settings,
                server: server,
              ),
            ),
            icon: const Icon(Icons.groups_outlined),
            label: Text('Themes on ${server.name}'),
          ),
        ),
      );
    },
  );

  Future<void> _editColour(
    String label,
    Color colour,
    Look Function(Color) change,
  ) async {
    final before = _look;
    final isKept = await showDialog<bool>(
      context: context,
      builder: (_) => ColourDialog(
        label: label,
        colour: colour,
        onChanged: (picked) => _change(change(picked)),
      ),
    );
    if (isKept != true && mounted) _pick(before);
  }

  Widget _heading(String text) => Semantics(
    header: true,
    child: Padding(
      padding: const EdgeInsets.only(top: 28, bottom: 12),
      child: Text(text, style: context.palette.heading(18)),
    ),
  );

  Widget _themes() => Wrap(
    spacing: 10,
    runSpacing: 10,
    children: [
      for (final theme in Look.readyMade)
        _ThemeCard(
          theme: theme,
          isPicked: _isPicked(theme),
          onTap: () => _pick(theme),
        ),
      for (final theme in _settings.themes)
        _ThemeCard(
          theme: theme,
          isPicked: _isPicked(theme),
          onTap: () => _pick(theme),
          onDelete: () => _delete(theme),
        ),
    ],
  );

  Widget _colours() {
    final look = _look;
    final palette = context.palette;
    final own = _own;
    Widget row(String label, Color colour, Look Function(Color) change) =>
        _ColourRow(
          label: label,
          colour: colour,
          onTap: () => _editColour(label, colour, change),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 4,
      children: [
        row('Channel list', look.list, (c) => _look.copyWith(list: c)),
        row(
          'Background',
          look.background,
          (c) => _look.copyWith(background: c),
        ),
        row('Text', look.text, (c) => _look.copyWith(text: c)),
        row(
          'Talking and mentions',
          look.accent,
          (c) => _look.copyWith(accent: c),
        ),
        if (look.scene != Scene.none)
          row(
            'Backdrop color',
            look.sceneColour,
            (c) => _look.copyWith(sceneColour: c),
          ),
        const SizedBox(height: 4),
        if (own.text != look.text)
          const Note(
            text:
                'The text is hard to read on this background, so the app uses '
                'a clearer shade of its color.',
          )
        else
          Text(
            own.warning == look.accent
                ? 'Every color is easy to read on this background.'
                : 'The text is easy to read. Warnings use a clearer shade of '
                      'the color for talking.',
            style: TextStyle(fontSize: 15, color: palette.muted),
          ),
      ],
    );
  }

  Future<void> _pickPicture() async {
    setState(() {
      _pictureProblem = null;
      _isGettingPicture = true;
    });
    String? problem;
    try {
      final picture = await pickThemePicture(
        widget.picker,
        behind: _look.background,
      );
      if (picture != null && mounted) _change(_look.copyWith(picture: picture));
    } on ThemePictureProblem catch (error) {
      problem = error.message;
    }
    if (!mounted) return;
    setState(() {
      _pictureProblem = problem;
      _isGettingPicture = false;
    });
  }

  Widget _backdrop() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 12,
    children: [
      // Null stands for a picture.
      DropdownButtonFormField<Scene?>(
        // Follows the theme when another one is picked.
        key: ValueKey((_look.scene, _look.picture)),
        initialValue: _look.picture == null ? _look.scene : null,
        // Or a long name does not fit beside the arrow with large text.
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'Behind the messages'),
        items: [
          for (final MapEntry(key: scene, value: name) in sceneNames.entries)
            DropdownMenuItem(value: scene, child: Text(name)),
          if (_look.picture != null)
            const DropdownMenuItem(child: Text('A picture')),
        ],
        onChanged: (scene) {
          if (scene != null) _change(_look.copyWith(scene: scene));
        },
      ),
      Align(
        alignment: Alignment.centerLeft,
        child: OutlinedButton.icon(
          onPressed: _isGettingPicture ? null : () => unawaited(_pickPicture()),
          icon: const Icon(Icons.image_outlined),
          label: Text(
            _isGettingPicture
                ? 'Getting the picture ready'
                : _look.picture == null
                ? 'Use your own picture'
                : 'Use another picture',
          ),
        ),
      ),
      if (_pictureProblem case final problem?) Problem(problem),
      Text(
        _look.picture == null
            ? 'It stands still, and it is never strong enough to make text hard '
                  'to read.'
            : 'It goes along when you share the theme, without the place, time '
                  'and camera. The app makes it weak enough to read text on it.',
        style: TextStyle(fontSize: 15, color: context.palette.muted),
      ),
    ],
  );

  Widget _layout() {
    final look = _look;
    final layout = _layoutLook;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        _Choice(
          label: 'Channel list',
          value: layout.side,
          choices: const {ListSide.left: 'Left', ListSide.right: 'Right'},
          onChanged: (side) => _changeLayout(_layoutLook.copyWith(side: side)),
        ),
        _Choice(
          label: 'Spacing',
          value: layout.spacing,
          choices: const {Spacing.roomy: 'Roomy', Spacing.compact: 'Compact'},
          onChanged: (spacing) =>
              _changeLayout(_layoutLook.copyWith(spacing: spacing)),
        ),
        _Choice(
          label: 'Corners',
          value: look.corners,
          choices: const {
            Corners.round: 'Round',
            Corners.square: 'Square',
            Corners.raised: 'Raised',
          },
          onChanged: (corners) => _change(_look.copyWith(corners: corners)),
        ),
        _Choice(
          label: 'Text size',
          value: layout.textSize,
          choices: const {
            TextSize.small: 'Small',
            TextSize.medium: 'Medium',
            TextSize.large: 'Large',
          },
          onChanged: (size) =>
              _changeLayout(_layoutLook.copyWith(textSize: size)),
        ),
        if (_settings.followsDay)
          Text(
            'The side of the list, the spacing and the text size are the same by '
            'day and by night.',
            style: TextStyle(fontSize: 14, color: context.palette.muted),
          ),
        // These are not part of a theme, which people share with others.
        _Choice(
          label: 'Moving profile pictures',
          value: _settings.pictureMotion,
          choices: {
            PictureMotion.always: 'Always',
            // A phone has no pointer, so there they move only in a profile.
            PictureMotion.pointedAt:
                Theme.of(context).platform == TargetPlatform.android
                ? 'In a profile'
                : 'Pointed at',
            PictureMotion.never: 'Never',
          },
          onChanged: (motion) => _settings.pictureMotion = motion,
        ),
        Text(
          MediaQuery.disableAnimationsOf(context)
              ? 'Your system asks apps to move less, so they stay still.'
              : _settings.triesNext
              ? 'They also move in an open profile, unless you choose Never. That also '
                    'holds emoji and GIFs still until you play one.'
              : 'They also move in an open profile, unless you choose Never.',
          style: TextStyle(fontSize: 14, color: context.palette.muted),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Show role colors'),
          subtitle: const Text("People's names have the color of their role."),
          value: _settings.showsRoleColours,
          onChanged: (isOn) => _settings.showsRoleColours = isOn,
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Show emoji and colors of channels'),
          subtitle: const Text(
            'Whoever manages a channel can choose them. Off shows every channel the '
            'same.',
          ),
          value: _settings.showsChannelLooks,
          onChanged: (isOn) => _settings.showsChannelLooks = isOn,
        ),
        if (_settings.triesNext)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Show previews of links'),
            subtitle: const Text(
              'When you send a link, this device looks at the page and adds its title, a '
              'few words and a picture. The site then sees your internet address, as if '
              'you had opened it. It learns nothing about people who only read the '
              'message. Off also stops this device from looking.',
            ),
            value: _settings.showsLinkPreviews,
            onChanged: (isOn) => _settings.showsLinkPreviews = isOn,
          ),
      ],
    );
  }

  /// None of these is part of a theme either, and nobody is told.
  Widget _fromOthers() {
    final wantsContrast = MediaQuery.highContrastOf(context);
    final hidden = _settings.hiddenBackgrounds;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Name effects and frames'),
          subtitle: Text(
            wantsContrast
                ? 'Your system asks for more contrast, so names have plain '
                      'colors.'
                : 'Role colors stay. They have a switch of their own.',
          ),
          value: !wantsContrast && _settings.showsLooks,
          onChanged: wantsContrast
              ? null
              : (isOn) => _settings.showsLooks = isOn,
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Banners'),
          subtitle: const Text('The wide pictures at the top of profiles.'),
          value: _settings.showsBanners,
          onChanged: (isOn) => _settings.showsBanners = isOn,
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Backgrounds of channels'),
          subtitle: Text(
            wantsContrast
                ? 'Your system asks for more contrast, so none show.'
                : 'Whoever manages a channel can choose one for everyone.',
          ),
          value: _settings.showsBackgrounds && !wantsContrast,
          onChanged: wantsContrast
              ? null
              : (isOn) => _settings.showsBackgrounds = isOn,
        ),
        if (hidden > 0 && _settings.showsBackgrounds && !wantsContrast)
          Wrap(
            spacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Muted(
                hidden == 1
                    ? 'You hid the one of 1 channel.'
                    : 'You hid those of $hidden channels.',
              ),
              TextButton(
                onPressed: _settings.showHiddenBackgrounds,
                child: const Text('Show them again'),
              ),
            ],
          ),
      ],
    );
  }

  Widget _buttons() => Wrap(
    spacing: 10,
    runSpacing: 10,
    children: [
      FilledButton(onPressed: _save, child: const Text('Save theme')),
      if (widget.session case final session?) _postButton(session),
      if (widget.files.canSave)
        OutlinedButton(
          onPressed: _export,
          child: const Text('Share as a file'),
        ),
      // A picture would make that a million letters.
      if (_look.picture == null)
        OutlinedButton(onPressed: _copy, child: const Text('Copy as text')),
      OutlinedButton(
        onPressed: () => _import(widget.files.open),
        child: const Text('Import a file'),
      ),
      OutlinedButton(
        onPressed: () => _import(themeFromClipboard),
        child: const Text('Paste a theme'),
      ),
    ],
  );

  /// First, so that someone who reads the page with effort finds it without scrolling.
  Widget? _easierReading() =>
      _settings.triesLater ? EasierReading(settings: _settings) : null;

  /// What the person tries in the preview.
  Season? _tried;
  Timer? _trying;

  void _try(Season season) {
    _trying?.cancel();
    _trying = Timer(const Duration(seconds: 10), () {
      setState(() => _tried = null);
    });
    setState(() => _tried = season);
  }

  @override
  void dispose() {
    _trying?.cancel();
    super.dispose();
  }

  List<Widget> _editor({required bool hasPreviewBeside}) => [
    if (offeredInterfaces(_settings).isNotEmpty) ...[
      _heading('Interface'),
      InterfacePicker(settings: _settings),
      if (offeredInterfaces(_settings).any((one) => one.isBigScreen))
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Start in big screen mode'),
          subtitle: const Text(
            'On this device, whenever Null9 opens. Otherwise it opens in the normal view '
            'again.',
          ),
          value: _settings.startsInBigScreen,
          onChanged: (starts) => _settings.startsInBigScreen = starts,
        ),
      _heading('Theme'),
      if (chosenInterface(_settings) case final chosen?
          when chosen.hasOwnColours)
        Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Note(
            text: switch (chosen.dayAndNight) {
              final has? when _settings.followsDay =>
                '${chosen.name} has colors of its own. It has $has, and changes '
                    'at the same times. You see your themes in the normal view.',
              _ =>
                '${chosen.name} has colors of its own. You see your theme in the '
                    'normal view.',
            },
          ),
        ),
    ],
    if (_settings.triesLater)
      DayThemes(
        settings: _settings,
        edited: _edited,
        onEdit: (half) => setState(() => _edited = half),
      ),
    if (_settings.followsDay) _heading('Choose for the ${_edited.name}'),
    if (widget.session case final session?) _serverThemes(session),
    _themes(),
    _heading('Colors'),
    _colours(),
    _heading('Backdrop'),
    _backdrop(),
    if (_settings.triesLater) ...[
      _heading('Seasons'),
      SeasonChooser(settings: _settings, onTry: hasPreviewBeside ? _try : null),
    ],
    _heading('Layout'),
    _layout(),
    if (_settings.triesLater) ...[
      _heading('What others may show you'),
      _fromOthers(),
    ],
    const SizedBox(height: 28),
    _buttons(),
    if (_problem case final problem?)
      Padding(
        padding: const EdgeInsets.only(top: 16),
        child: Problem('$problem Nothing was changed.'),
      ),
    if (_settings.triesLater &&
        Theme.of(context).platform == TargetPlatform.android) ...[
      _heading('Arrange the app'),
      ThumbChoice(settings: _settings),
    ],
    if (_settings.hasFailed)
      const Padding(
        padding: EdgeInsets.only(top: 16),
        child: Note(
          text:
              'Your choices could not be saved on this device, so they last '
              'until you close the app.',
        ),
      ),
  ];

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _settings,
    builder: (context, _) => LayoutBuilder(
      builder: (context, box) {
        final inset = context.palette.page();
        Widget preview = SceneTheme(
          palette: _own,
          child: LookPreview(season: _tried),
        );
        if (_settings.followsDay) {
          preview = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              Text(
                'How the ${_edited.name} looks',
                style: TextStyle(fontSize: 14, color: context.palette.muted),
              ),
              Expanded(child: preview),
            ],
          );
        }
        if (box.maxWidth < 860) {
          return ListView(
            padding: inset,
            children: [
              ?_easierReading(),
              SizedBox(height: 260, child: preview),
              const SizedBox(height: 20),
              ..._editor(hasPreviewBeside: false),
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: 470,
              child: ListView(
                padding: inset,
                children: [
                  ?_easierReading(),
                  ..._editor(hasPreviewBeside: true),
                ],
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(0, 4, 28, 28),
                child: preview,
              ),
            ),
          ],
        );
      },
    ),
  );
}

class _ThemeCard extends StatelessWidget {
  const _ThemeCard({
    required this.theme,
    required this.isPicked,
    required this.onTap,
    this.onDelete,
  });

  final Look theme;
  final bool isPicked;
  final VoidCallback onTap;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final own = Palette.of(theme);
    final around = context.palette;
    Widget swatch(Color colour, double width) => Container(
      width: width,
      height: 14,
      decoration: BoxDecoration(
        color: colour,
        border: Border.all(color: own.text),
        borderRadius: BorderRadius.circular(4),
      ),
    );
    final isRoomy = ReadingScope.isRoomy(context);
    return SizedBox(
      width: isRoomy ? 200 : 130,
      child: Stack(
        children: [
          Semantics(
            button: true,
            selected: isPicked,
            label: '${theme.name}, theme',
            excludeSemantics: true,
            onTap: onTap,
            child: Material(
              color: own.main,
              shape: RoundedRectangleBorder(
                borderRadius: around.corners,
                side: BorderSide(
                  width: 2,
                  color: isPicked ? around.warning : around.line,
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: onTap,
                child: _OnBackdrop(
                  palette: own,
                  child: Container(
                    width: double.infinity,
                    constraints: const BoxConstraints(minHeight: 76),
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 12,
                      children: [
                        Padding(
                          padding: EdgeInsets.only(
                            right: onDelete == null ? 0 : 28,
                          ),
                          child: Text(
                            theme.name,
                            maxLines: isRoomy ? null : 2,
                            overflow: isRoomy ? null : TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 15, color: own.text),
                          ),
                        ),
                        Row(
                          spacing: 5,
                          children: [
                            swatch(theme.list, 30),
                            swatch(theme.accent, 14),
                            if (isPicked && SignShapes.hasSecondIn(context))
                              Icon(Icons.check, size: 18, color: own.text),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (onDelete case final onDelete?)
            Positioned(
              top: 0,
              right: 0,
              child: IconButton(
                tooltip: 'Delete ${theme.name}',
                color: own.text,
                iconSize: 18,
                onPressed: onDelete,
                icon: const Icon(Icons.delete_outline),
              ),
            ),
        ],
      ),
    );
  }
}

/// Its [child] over the backdrop of a theme, and as large as the [child].
class _OnBackdrop extends StatelessWidget {
  const _OnBackdrop({required this.palette, required this.child});

  final Palette palette;
  final Widget child;

  @override
  Widget build(BuildContext context) => palette.look.hasBackdrop
      ? Stack(
          children: [
            Positioned.fill(child: BackdropArt(palette, isSmall: true)),
            child,
          ],
        )
      : child;
}

class _ColourRow extends StatelessWidget {
  const _ColourRow({
    required this.label,
    required this.colour,
    required this.onTap,
  });

  final String label;
  final Color colour;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    // Beside it, a word with more space would be broken in two on a phone.
    final isRoomy = ReadingScope.isRoomy(context);
    final code = Text(
      writeColour(colour),
      style: TextStyle(
        fontFamily: Palette.codeFont,
        fontSize: 15,
        color: palette.muted,
      ),
    );
    return Semantics(
      button: true,
      label: '$label color, ${writeColour(colour)}',
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        borderRadius: palette.corners,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(
            spacing: 12,
            children: [
              Container(
                width: 52,
                height: 32,
                decoration: BoxDecoration(
                  color: colour,
                  border: Border.all(color: palette.muted),
                  borderRadius: palette.corners,
                ),
              ),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: const TextStyle(fontSize: 16)),
                    if (isRoomy) code,
                  ],
                ),
              ),
              if (!isRoomy) code,
            ],
          ),
        ),
      ),
    );
  }
}

class _Choice<T extends Object> extends StatelessWidget {
  const _Choice({
    required this.label,
    required this.value,
    required this.choices,
    required this.onChanged,
  });

  final String label;
  final T value;
  final Map<T, String> choices;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: label,
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        children: [
          ExcludeSemantics(
            child: Text(label, style: const TextStyle(fontSize: 16)),
          ),
          Segments(
            value: value,
            choices: choices,
            onChanged: onChanged,
            stacks: ReadingScope.isRoomy(context),
          ),
        ],
      ),
    );
  }
}

class _NameDialog extends StatefulWidget {
  const _NameDialog(this.name);

  final String name;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _name = TextEditingController(text: widget.name);
  String? _problem;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _save() {
    final name = _name.text.trim();
    final problem =
        themeNameProblem(name) ??
        (Look.readyMade.any((theme) => theme.name == name)
            ? 'A ready-made theme has that name. Choose another.'
            : null);
    if (problem == null) return Navigator.pop(context, name);
    setState(() => _problem = problem);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Save theme'),
    scrollable: true,
    content: SizedBox(
      width: 360,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          LabelledField(
            label: 'Name',
            controller: _name,
            autofocus: true,
            onSubmitted: _save,
          ),
          if (_problem case final problem?) Problem(problem),
          Text(
            'A theme of yours with the same name is replaced.',
            style: TextStyle(color: context.palette.muted),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _save, child: const Text('Save')),
    ],
  );
}
