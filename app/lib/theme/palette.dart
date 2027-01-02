import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../seasons/season.dart';
import 'lettering.dart';
import 'look.dart';
import 'people_look.dart';
import 'person_looks.dart';
import 'raised_border.dart';
import 'theme_picture.dart';

/// Every colour and size that the screens use, worked out from a [Look].
///
/// Whatever the look asks for, text, warnings and call controls stay readable.
@immutable
class Palette extends ThemeExtension<Palette> {
  const Palette._({
    required this.look,
    required this.showsRoleColours,
    required this.showsChannelLooks,
    required this.hasLines,
    required this.lettering,
    required this.main,
    required this.panel,
    required this.code,
    required this.line,
    required this.text,
    required this.muted,
    required this.warning,
    required this.danger,
    required this.list,
    required this.bar,
    required this.selection,
    required this.listText,
    required this.listMuted,
    required this.listAccent,
    required this.listDanger,
    required this.accent,
    required this.onAccent,
    required this.art,
    required this.artAccent,
    required this.pictureStrength,
    required this.seasons,
    required this.hasSeasons,
    this._font,
    this._usual,
  });

  factory Palette.of(
    Look look, {
    bool showsRoleColours = true,
    bool showsChannelLooks = true,
    bool hasLines = false,
    Lettering? lettering,
    double sceneStrength = 1,
    Color? bar,
    Color? listAccent,
    Color listDanger = leaveColour,
    bool hasSeasons = false,
  }) {
    final main = look.background;
    final text = _readable(look.text, [main]);
    final panel = _shade(main, text, 0.07);
    final code = _shade(main, text, 0.04);
    final hasScene = look.scene != Scene.none;
    final strength = look.picture == null ? 0.0 : _strengthOn(main, text);
    // A picture can hold any color, and all that it makes lie between these two.
    final art = hasScene
        ? _mix(main, _artOn(main, look.sceneColour, text), sceneStrength)
        : _mix(main, _white, strength);
    final artAccent = hasScene
        ? _mix(main, _artOn(main, look.accent, text), sceneStrength)
        : _mix(main, _black, strength);
    final backs = [main, panel, art, artAccent];
    final list = look.list;
    final listText = _readable(_ink(list), [list]);
    final selection = _shade(list, listText, 0.16);
    bar ??= _darker(list, listText);
    final muted = _readable(_mix(text, main, 0.28), backs);
    final warning = _readable(look.accent, backs);
    final danger = _readable(leaveColour, backs);
    final fronts = [text, muted, warning, danger];
    return Palette._(
      look: look,
      showsRoleColours: showsRoleColours,
      showsChannelLooks: showsChannelLooks,
      hasLines: hasLines,
      lettering: lettering,
      main: main,
      panel: panel,
      code: code,
      line: _mix(main, text, 0.2),
      text: text,
      muted: muted,
      warning: warning,
      danger: danger,
      list: list,
      bar: bar,
      selection: selection,
      listText: listText,
      listMuted: _readable(_mix(listText, list, 0.25), [list, bar, selection]),
      listAccent: _readable(listAccent ?? look.accent, [list, bar]),
      listDanger: _readable(listDanger, [list, bar, selection]),
      accent: look.accent,
      onAccent: _readable(_ink(look.accent), [look.accent]),
      art: art,
      artAccent: artAccent,
      pictureStrength: strength,
      seasons: {
        for (final season in Season.values)
          season: [
            for (final colour
                in season.colours.isEmpty ? [text] : season.colours)
              _faintOn(
                main,
                colour,
                fronts,
                // Over a picture, something so faint would look like a dark hole in it.
                most: look.hasBackdrop ? 30 : 16,
              ),
          ],
      },
      hasSeasons: hasSeasons,
    );
  }

  /// The same with [font] in place of every other but that of code, or with the usual fonts
  /// for null. Made once, because a new theme makes every button fade.
  Palette withFont(String? font) {
    if (font == _font) return this;
    final usual = _usual ?? this;
    if (font == null) return usual;
    if (_withFont[usual] case final made? when made._font == font) return made;
    return _withFont[usual] = Palette._(
      look: look,
      showsRoleColours: showsRoleColours,
      showsChannelLooks: showsChannelLooks,
      hasLines: hasLines,
      lettering: lettering,
      main: main,
      panel: panel,
      code: code,
      line: line,
      text: text,
      muted: muted,
      warning: warning,
      danger: danger,
      list: list,
      bar: bar,
      selection: selection,
      listText: listText,
      listMuted: listMuted,
      listAccent: listAccent,
      listDanger: listDanger,
      accent: accent,
      onAccent: onAccent,
      art: art,
      artAccent: artAccent,
      pictureStrength: pictureStrength,
      seasons: seasons,
      hasSeasons: hasSeasons,
      font: font,
      usual: usual,
    );
  }

  /// The same with a [scene] or a [picture] of a channel in place of the backdrop of the
  /// theme. All that stands on it is worked out again, so that it can be read.
  Palette behind({Scene scene = Scene.none, ThemePicture? picture}) =>
      Palette.of(
        look.copyWith(
          scene: scene,
          picture: picture,
          // A theme without a scene never chose a colour for one.
          sceneColour: look.scene == Scene.none ? _vivid(list) : null,
        ),
        showsRoleColours: showsRoleColours,
        showsChannelLooks: showsChannelLooks,
        hasLines: hasLines,
        hasSeasons: hasSeasons,
        lettering: lettering,
        bar: bar,
        listAccent: listAccent,
        listDanger: listDanger,
      ).withFont(_font);

  static final _withFont = Expando<Palette>();

  /// The one that this was made from, if it has a [_font].
  final Palette? _usual;

  /// In place of the usual fonts.
  final String? _font;

  /// The one fill that no theme can change.
  static const leaveColour = Color(0xFFFF927C);

  final Look look;
  final bool showsRoleColours;

  /// Whether channels have the emoji and icon colour that someone chose for them.
  final bool showsChannelLooks;

  /// Whether everything is lines of text, all letters of the same width, as in the command
  /// line interface.
  final bool hasLines;

  /// The fonts of headings and buttons, if they are not [font].
  final Lettering? lettering;

  /// For the heading of a page, a part of one or a window. Without a [colour], it has that of
  /// the text around it.
  TextStyle heading(double size, {Color? colour}) => _letters(
    lettering?.title ?? const TextStyle(fontWeight: FontWeight.bold),
    size,
    colour,
  );

  /// [style] with another size and colour. A copy could not go without the colour.
  TextStyle _letters(TextStyle style, double size, Color? colour) => TextStyle(
    fontFamily: _font ?? style.fontFamily,
    fontFamilyFallback: style.fontFamilyFallback,
    fontWeight: style.fontWeight,
    fontVariations: _font == null ? style.fontVariations : null,
    height: style.height,
    fontSize: size,
    color: colour,
  );

  /// The font of everything but code.
  String get font => _font ?? (hasLines ? codeFont : textFont);

  /// For buttons that keep the letters of the app where everything else is [codeFont].
  String get buttonFont => _font ?? textFont;

  final Color main, panel, code, line, text, muted, warning, danger;
  final Color list, bar, selection, listText, listMuted, listAccent, listDanger;
  final Color accent, onAccent;

  /// The strongest colours that a scene is drawn with. Text can be read on both, and on
  /// everything between them and [main].
  final Color art, artAccent;

  /// How much of the theme's own picture shows over [main], from 0 to 1.
  final double pictureStrength;

  /// What each season is drawn with. Text, warnings and quiet text can be read on all of
  /// these, whatever is behind them, as long as they are drawn solid.
  final Map<Season, List<Color>> seasons;

  /// Whether the person turned on any season. Names in the colour of a role then have to be
  /// readable on those too.
  final bool hasSeasons;

  /// A name in the colour of a role, on the background or a panel. Null for the usual
  /// colour.
  Color? roleOnMain(Color? colour) => _role(colour, [
    main,
    panel,
    art,
    artAccent,
    if (hasSeasons)
      for (final colours in seasons.values) ...colours,
  ]);

  /// The same, on the channel list.
  Color? roleOnList(Color? colour) => _role(colour, [list, selection]);

  /// [colour], or one close to it that can be read on the background and on panels.
  Color onMain(Color colour) => _readable(colour, [main, panel]);

  /// The same, on the channel list and the bars.
  Color onList(Color colour) => _readable(colour, [list, selection, bar]);

  /// The colours of a name with [effect], from its first letter to its last. There are one
  /// or two, corrected like the colour of a role. Between two that can be read on something,
  /// every other can be read too.
  List<Color> effectOnMain(NameEffect effect) =>
      _effect(effect, [main, panel, art, artAccent]);

  /// The same, on the channel list.
  List<Color> effectOnList(NameEffect effect) =>
      _effect(effect, [list, selection]);

  static List<Color> _effect(NameEffect effect, List<Color> backs) => [
    for (final colour in _isDark(backs.first) ? effect.onDark : effect.onLight)
      _readable(colour, backs),
  ];

  /// The colour of [frame] around a picture.
  Color frameColour(PictureFrame frame) =>
      _readable(_isDark(main) ? frame.onDark : frame.onLight, [main, panel]);

  /// Whether [frame] could be mistaken for a line of [colour].
  bool isFrameLike(PictureFrame frame, Color colour) {
    final own = frameColour(frame);
    final (r, g, b) = (own.r - colour.r, own.g - colour.g, own.b - colour.b);
    // Of 3, which is from black to white.
    return r * r + g * g + b * b < 0.08;
  }

  static bool _isDark(Color back) => _ink(back) == _white;

  Color? _role(Color? colour, List<Color> backs) =>
      colour == null || !showsRoleColours ? null : _readable(colour, backs);

  /// The icon of a channel in the list, which may have a [colour] of its own.
  Color channelIcon(Color? colour) => colour == null || !showsChannelLooks
      ? listMuted
      : _readable(colour, [list, selection]);

  /// Black or white, whichever is easier to see on [back].
  static Color inkOn(Color back) => _ink(back);

  /// A sign in [colour] that can be seen on [back].
  static Color signOn(Color back, Color colour) => _readable(colour, [back]);

  Color get leave => leaveColour;
  Color get onLeave => const Color(0xFF2B0B04);

  Brightness get brightness => ThemeData.estimateBrightnessForColor(main);

  bool get _roomy => look.spacing == Spacing.roomy;
  double _space(double roomy, double compact) => _roomy ? roomy : compact;

  /// At least this high, and higher with large text.
  double get rowHeight => _space(36, 30);

  /// Above a message with a picture and a name, and above one that follows it.
  double get gap => _space(22, 13);
  double get smallGap => _space(8, 3);

  /// Inside the field for a new message.
  double get composerPadding => _space(16, 11);

  /// Between a name and what the person wrote.
  double get nameGap => _space(6, 2);

  /// The picture beside a message.
  double get picture => _space(38, 34);

  /// Beside what is in the middle of the window, and in a thread beside it.
  double get inset => _space(28, 20);
  EdgeInsets page({double top = 4}) =>
      EdgeInsets.fromLTRB(inset, top, inset, 28);

  /// Around a message that stands above what is open.
  EdgeInsets get notice => EdgeInsets.fromLTRB(inset, 12, inset, 0);
  double get threadInset => _space(20, 16);
  double get headerHeight => _space(64, 44);
  double get titleSize => _space(24, 18);

  /// Above the servers' tabs.
  double get barTop => _space(8, 4);
  double get tabHeight => _space(44, 40);
  double get listWidth => _space(300, 264);

  /// Above a heading in a list.
  double get headingTop => _space(18, 10);

  /// Whether each person in a list of people gets one line instead of two.
  bool get hasShortRows => !_roomy;
  Radius get _corner => switch (look.corners) {
    Corners.round => const Radius.circular(10),
    Corners.square => const Radius.circular(2),
    Corners.raised => Radius.zero,
  };
  BorderRadius get corners => BorderRadius.all(_corner);

  double get textScale => switch (look.textSize) {
    TextSize.small => 0.875,
    TextSize.medium => 1,
    TextSize.large => 1.1875,
  };

  ThemeData get theme {
    final hasLettering = lettering != null;
    final scheme =
        ColorScheme.fromSeed(
          seedColor: accent,
          brightness: brightness,
        ).copyWith(
          primary: accent,
          onPrimary: onAccent,
          surface: main,
          onSurface: text,
          onSurfaceVariant: muted,
          outline: muted,
          outlineVariant: line,
          error: danger,
          // Otherwise these are a tint of their own, such as green for black and white.
          secondaryContainer: hasLettering ? _mix(panel, accent, 0.18) : null,
          onSecondaryContainer: hasLettering ? text : null,
        );
    final isRaised = look.corners == Corners.raised;
    final shape = isRaised
        ? const RaisedBorder()
        : RoundedRectangleBorder(borderRadius: corners);
    final border = OutlineInputBorder(
      borderRadius: corners,
      borderSide: BorderSide(color: muted),
    );
    const even = TextStyle(letterSpacing: 0);
    TextStyle label(double size, FontWeight weight) => _letters(
      lettering?.label ?? TextStyle(fontFamily: font, fontWeight: weight),
      size,
      null,
    ).merge(even);
    final buttonText = label(16, FontWeight.bold);
    final isTouch = defaultTargetPlatform == TargetPlatform.android;
    return ThemeData(
      colorScheme: scheme,
      fontFamily: font,
      fontFamilyFallback: _font == null ? null : const [textFont],
      textTheme: TextTheme(
        bodyLarge: even,
        bodyMedium: even,
        bodySmall: even,
        labelLarge: even,
        titleLarge: hasLettering ? heading(22, colour: text) : null,
        // Also what is chosen in a list that folds out.
        titleMedium: hasLettering ? label(17, FontWeight.bold) : even,
        titleSmall: hasLettering ? label(15, FontWeight.bold) : null,
      ),
      scaffoldBackgroundColor: main,
      dividerColor: line,
      dialogTheme: DialogThemeData(
        backgroundColor: panel,
        shape: shape,
        titleTextStyle: hasLettering ? heading(24, colour: text) : null,
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: panel,
        surfaceTintColor: Colors.transparent,
        elevation: _menuElevation,
        shape: isRaised ? shape : shape.copyWith(side: BorderSide(color: line)),
        menuPadding: _menuPadding,
      ),
      menuTheme: MenuThemeData(
        style: MenuStyle(
          backgroundColor: WidgetStatePropertyAll(panel),
          surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
          elevation: const WidgetStatePropertyAll(_menuElevation),
          shape: WidgetStatePropertyAll(shape),
          side: isRaised
              ? null
              : WidgetStatePropertyAll(BorderSide(color: line)),
          padding: const WidgetStatePropertyAll(_menuPadding),
          visualDensity: VisualDensity.standard,
        ),
        submenuIcon: WidgetStatePropertyAll(
          Icon(Icons.chevron_right, size: 18, color: muted),
        ),
      ),
      menuButtonTheme: MenuButtonThemeData(
        style: MenuItemButton.styleFrom(
          foregroundColor: text,
          iconColor: muted,
          iconSize: isTouch ? 20 : 18,
          textStyle: label(15, FontWeight.normal),
          minimumSize: Size(200, isTouch ? 48 : 34),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          // Inside the corners of the menu.
          shape: RoundedRectangleBorder(borderRadius: corners * 0.6),
          visualDensity: VisualDensity.standard,
        ),
      ),
      inputDecorationTheme: InputDecorationThemeData(
        filled: true,
        fillColor: panel,
        border: border,
        enabledBorder: border,
        hintStyle: TextStyle(color: muted),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: shape,
          minimumSize: const Size(48, 48),
          textStyle: buttonText,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: text,
          // No fill: some stand on the channel list, in its text colour.
          side: isRaised ? BorderSide.none : BorderSide(color: muted),
          shape: shape,
          minimumSize: const Size(48, 48),
          textStyle: buttonText,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: text,
          shape: shape,
          textStyle: hasLettering ? label(15, FontWeight.normal) : null,
        ),
      ),
      extensions: [
        this,
        if (lettering?.people case final people?)
          _font == null
              ? people
              : PeopleLook(name: people.name.copyWith(fontFamily: _font)),
      ],
    );
  }

  static const _menuElevation = 8.0;
  static const _menuPadding = EdgeInsets.all(6);

  static const textFont = 'Atkinson Hyperlegible Next';
  static const codeFont = 'Atkinson Hyperlegible Mono';

  @override
  Palette copyWith() => this;

  @override
  Palette lerp(Palette? other, double t) =>
      t < 0.5 || other == null ? this : other;
}

extension PaletteOfContext on BuildContext {
  Palette get palette => Theme.of(this).extension<Palette>()!;
}

/// How far apart two colours are, from 1 to 21, as WCAG measures it.
double contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return (max(x, y) + 0.05) / (min(x, y) + 0.05);
}

const _black = Color(0xFF000000), _white = Color(0xFFFFFFFF);
const _enough = 4.5;

Color _mix(Color from, Color to, double amount) =>
    Color(Color.lerp(from, to, amount)!.toARGB32());

/// A colour of the same kind as [colour], neither dark nor light.
Color _vivid(Color colour) =>
    HSLColor.fromColor(colour).withLightness(0.5).toColor();

Color _ink(Color back) {
  const dark = Color(0xFF10191B);
  return contrast(_white, back) > contrast(dark, back) ? _white : dark;
}

bool _isReadable(Color front, List<Color> backs) =>
    backs.every((back) => contrast(front, back) >= _enough);

/// Moves [front] towards black or white until it can be read on all [backs].
Color _readable(Color front, List<Color> backs) {
  final end = contrast(_white, backs.first) > contrast(_black, backs.first)
      ? _white
      : _black;
  for (var step = 0; step < 20; step++) {
    final candidate = _mix(front, end, step / 20);
    if (_isReadable(candidate, backs)) return candidate;
  }
  return end;
}

/// Moves [back] towards [front], or away if [front] would be hard to read.
Color _shade(Color back, Color front, double amount) {
  final shaded = _mix(back, front, amount);
  if (_isReadable(front, [shaded])) return shaded;
  return _mix(back, _opposite(front), amount);
}

/// As much of [colour] on [back] as leaves [text] easy to read.
///
/// Goes up in small steps and stops at the first colour that is too close to the text, so
/// that no colour on the way there is closer.
Color _artOn(Color back, Color colour, Color text) {
  const most = 0.42, clear = 7.5;
  var art = back;
  for (var amount = 0.02; amount <= most; amount += 0.02) {
    final next = _mix(back, colour, amount);
    if (contrast(text, next) < clear) break;
    art = next;
  }
  return art;
}

/// Up to [most] percent of [colour] on [back], or less if one of [fronts] would be hard to
/// read on it.
Color _faintOn(
  Color back,
  Color colour,
  List<Color> fronts, {
  required int most,
}) {
  for (var percent = most; percent > 0; percent--) {
    final faint = _mix(back, colour, percent / 100);
    if (fronts.every((front) => contrast(front, faint) >= _enough)) {
      return faint;
    }
  }
  return back;
}

/// How much of any picture on [back] leaves [text] easy to read, even on a white or a
/// black dot.
double _strengthOn(Color back, Color text) {
  const most = 0.6, clear = 6;
  var strength = 0.0;
  for (var amount = 0.02; amount <= most; amount += 0.02) {
    if (contrast(text, _mix(back, _white, amount)) < clear ||
        contrast(text, _mix(back, _black, amount)) < clear) {
      break;
    }
    strength = amount;
  }
  return strength;
}

Color _darker(Color back, Color front) {
  final shaded = _mix(back, _black, 0.3);
  if (_isReadable(front, [shaded])) return shaded;
  return _mix(back, _opposite(front), 0.3);
}

Color _opposite(Color colour) =>
    colour.computeLuminance() > 0.18 ? _black : _white;
