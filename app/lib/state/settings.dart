import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../theme/half_of_day.dart';
import '../theme/look.dart';
import '../theme/reading.dart';
import '../theme/theme_file.dart';
import '../theme/theme_picture.dart';

/// Where [Settings] are kept between two starts of the app.
abstract interface class SettingsStore {
  /// Null if nothing was saved, or it can't be read.
  Future<String?> load();

  /// Answers whether it worked.
  Future<bool> save(String text);

  /// The picture of a theme that was kept under [id], or null.
  Future<Uint8List?> loadPicture(String id);

  /// Keeps one under [id], which is safe as the name of a file. Answers whether it worked.
  Future<bool> savePicture(String id, Uint8List picture);

  /// Removes the pictures with any other id.
  Future<void> dropPicturesExcept(Set<String> ids);
}

/// Keeps the settings in a file of the app's own.
class FileSettingsStore implements SettingsStore {
  FileSettingsStore([this._folder = getApplicationSupportDirectory]);

  final Future<Directory> Function() _folder;

  Future<File> _file() async => File('${(await _folder()).path}/settings.json');

  @override
  Future<String?> load() async {
    try {
      final file = await _file();
      return await file.exists() ? await file.readAsString() : null;
    } on Exception {
      return null;
    }
  }

  @override
  Future<bool> save(String text) async => _write(_file(), utf8.encode(text));

  static Future<bool> _write(Future<File> place, List<int> bytes) async {
    try {
      final file = await place;
      await file.parent.create(recursive: true);
      // Losing power halfway must not damage what was there before.
      final fresh = File('${file.path}.new');
      await fresh.writeAsBytes(bytes, flush: true);
      await fresh.rename(file.path);
      return true;
    } on Exception {
      return false;
    }
  }

  Future<Directory> _pictures() async =>
      Directory('${(await _folder()).path}/theme-pictures');

  Future<File> _picture(String id) async =>
      File('${(await _pictures()).path}/$id.png');

  @override
  Future<Uint8List?> loadPicture(String id) async {
    try {
      return await (await _picture(id)).readAsBytes();
    } on Exception {
      return null;
    }
  }

  @override
  Future<bool> savePicture(String id, Uint8List picture) =>
      _write(_picture(id), picture);

  @override
  Future<void> dropPicturesExcept(Set<String> ids) async {
    try {
      final folder = await _pictures();
      if (!await folder.exists()) return;
      await for (final file in folder.list()) {
        final name = file.uri.pathSegments.last;
        if (!ids.any((id) => name == '$id.png')) await file.delete();
      }
    } on Exception {
      // They only take up space, and the next start tries again.
    }
  }
}

/// When profile pictures move.
enum PictureMotion {
  always,

  /// While someone points at them, and in an open profile.
  pointedAt,
  never,
}

/// Shared settings of one account, as text by name. See `SettingsSync`.
typedef Synced = ({String account, Map<String, String> values});

/// The thumb that reaches the buttons of a call on a phone.
enum CallThumb { left, right }

/// What a person chose on this device, whoever is signed in.
///
/// Nothing secret belongs here: the file is not encrypted.
class Settings extends ChangeNotifier {
  Settings(this._store);

  final SettingsStore _store;
  Look _look = Look.standard;
  List<Look> _themes = const [];
  final Map<String, Object> _choices = {};
  Map<String, Object> _forNow = const {};

  /// Whether the last change could not be kept.
  bool hasFailed = false;

  /// How the app looks, unless the person has a theme for the day and one for the night.
  /// What is on screen is [shownLook].
  Look get look => _look;
  set look(Look look) {
    if (look == _look) return;
    _look = look;
    _changed();
  }

  final Map<HalfOfDay, Look> _dayThemes = {};
  HalfOfDay _half = HalfOfDay.day;

  static const _day = 'look.day';
  static const _daySystem = 'look.day.with_system';
  static const _dayFrom = 'look.day.from';
  static const _nightFrom = 'look.night.from';

  /// Whether the person has a theme for the day and one for the night. Turning it off brings
  /// [look] back, and both are kept for the next time.
  bool get followsDay => triesLater && (choice<bool>(_day) ?? false);
  set followsDay(bool follows) {
    if (follows && _dayThemes.isEmpty) {
      final fits = _look.isLight ? HalfOfDay.day : HalfOfDay.night;
      _dayThemes[fits] = _look;
      _dayThemes[fits.other] = _standInFor(fits.other, _look);
    }
    setChoice(_day, follows ? true : null);
  }

  /// The theme for one half, whether or not it is on screen.
  Look themeFor(HalfOfDay half) => _dayThemes[half] ?? _standInFor(half, _look);

  void setThemeFor(HalfOfDay half, Look theme) {
    if (_dayThemes[half] == theme) return;
    _dayThemes[half] = theme;
    _changed();
  }

  /// A ready-made theme with the layout of [layout], so that nothing jumps.
  static Look _standInFor(HalfOfDay half, Look layout) =>
      _withLayoutOf(layout, half == HalfOfDay.day ? Look.light : Look.standard);

  static Look _withLayoutOf(Look layout, Look look) => look.copyWith(
    side: layout.side,
    spacing: layout.spacing,
    textSize: layout.textSize,
  );

  /// Whether the theme changes with the system, and not at [dayFrom] and [nightFrom]. The
  /// times also count if the system does not say whether it is light or dark.
  bool get dayFollowsSystem => choice<bool>(_daySystem) ?? true;
  set dayFollowsSystem(bool follows) =>
      setChoice(_daySystem, follows ? null : false);

  bool _systemSays = true;

  /// Whether the system says if it is light or dark. `DayChanger` finds that out. It is not
  /// saved.
  bool get systemSaysLightOrDark => _systemSays;
  set systemSaysLightOrDark(bool says) {
    if (says == _systemSays) return;
    _systemSays = says;
    notifyListeners();
  }

  /// Whether the theme changes at [dayFrom] and [nightFrom].
  bool get dayUsesTimes => !dayFollowsSystem || !_systemSays;

  (int, int) get _dayTimes {
    final day = choice<int>(_dayFrom) ?? 8 * 60;
    final night = choice<int>(_nightFrom) ?? 20 * 60;
    final areTimes = _isTime(day) && _isTime(night) && day != night;
    return areTimes ? (day, night) : (8 * 60, 20 * 60);
  }

  static bool _isTime(int minutes) => minutes >= 0 && minutes < 24 * 60;

  /// When the day starts, in minutes after midnight on the clock of this device.
  int get dayFrom => _dayTimes.$1;

  /// When the night starts, counted like [dayFrom].
  int get nightFrom => _dayTimes.$2;

  /// Answers whether these can be used. Two times that are the same change nothing.
  bool setDayTimes({required int day, required int night}) {
    if (!_isTime(day) || !_isTime(night) || day == night) return false;
    _choices[_dayFrom] = day;
    _choices[_nightFrom] = night;
    _changed();
    return true;
  }

  /// Which theme is on screen while the person has two. `DayChanger` sets it, because it can
  /// come later than the time does. It is not saved.
  HalfOfDay get half => _half;
  set half(HalfOfDay half) {
    if (half == _half) return;
    _half = half;
    notifyListeners();
  }

  /// The same for an interface that has a day and a night of its own. Null while it is up to
  /// the person, who then needs a button for it.
  HalfOfDay? get followedHalf => followsDay ? _half : null;

  /// How the app looks now. The layout is that of the day at night too, so that nothing
  /// jumps when it changes.
  Look get shownLook => followsDay ? lookFor(_half) : _look;

  /// How the app looks in one half, with the layout of the day.
  Look lookFor(HalfOfDay half) =>
      _withLayoutOf(themeFor(HalfOfDay.day), themeFor(half));

  /// The theme in use now, with a layout of its own.
  Look get themeOfNow => followsDay ? themeFor(_half) : _look;

  static const _interface = 'look.interface';

  /// The id of the interface that the person chose. Null for the normal view, and possibly
  /// one that this version does not have. No theme holds it, because people share those.
  String? get interface => choice<String>(_interface);
  set interface(String? id) => setChoice(_interface, id);

  static const _roleColours = 'look.role_colors';

  /// Whether names have the colour of the person's role.
  bool get showsRoleColours => choice<bool>(_roleColours) ?? true;
  set showsRoleColours(bool shows) =>
      setChoice(_roleColours, shows ? null : false);

  static const _motion = 'pictures.motion';

  /// When profile pictures move, outside an open profile.
  PictureMotion get pictureMotion =>
      PictureMotion.values.asNameMap()[choice<String>(_motion)] ??
      PictureMotion.pointedAt;
  set pictureMotion(PictureMotion motion) => setChoice(
    _motion,
    motion == PictureMotion.pointedAt ? null : motion.name,
  );

  static const _looks = 'look.name_effects';

  /// Whether names and pictures have the effects and frames that people chose for
  /// themselves.
  bool get showsLooks => choice<bool>(_looks) ?? true;
  set showsLooks(bool shows) => setChoice(_looks, shows ? null : false);

  static const _banners = 'look.banners';

  /// Whether profiles have the banners that people chose.
  bool get showsBanners => choice<bool>(_banners) ?? true;
  set showsBanners(bool shows) => setChoice(_banners, shows ? null : false);

  static const _channelLooks = 'look.channel_looks';

  /// Whether channels have the emoji and colour that someone chose for them.
  bool get showsChannelLooks => choice<bool>(_channelLooks) ?? true;
  set showsChannelLooks(bool shows) =>
      setChoice(_channelLooks, shows ? null : false);

  static const _linkPreviews = 'links.previews';

  /// Whether links have previews. When this is off, this device looks at no page either.
  bool get showsLinkPreviews => choice<bool>(_linkPreviews) ?? true;
  set showsLinkPreviews(bool shows) =>
      setChoice(_linkPreviews, shows ? null : false);

  static const _backgrounds = 'backgrounds.shown';
  static const _hiddenBackground = 'backgrounds.hidden.';

  /// Whether channels have the background that someone chose for everyone. Nobody is told.
  bool get showsBackgrounds => choice<bool>(_backgrounds) ?? true;
  set showsBackgrounds(bool shows) =>
      setChoice(_backgrounds, shows ? null : false);

  /// Whether the person hid the background of one channel.
  bool hidesBackgroundOf(String channelId) =>
      choice<bool>('$_hiddenBackground$channelId') ?? false;
  void hideBackgroundOf(String channelId, {required bool isHidden}) =>
      setChoice('$_hiddenBackground$channelId', isHidden ? true : null);

  /// How many channels that is, on all servers.
  int get hiddenBackgrounds => choicesWith(_hiddenBackground).length;
  void showHiddenBackgrounds() => dropChoices(_hiddenBackground);

  /// Whether this is a test version. Set at the start. Until then, and in a stable version,
  /// nothing can turn on [triesNext] or [triesLater].
  bool isTestVersion = false;

  /// Whether this is a TV, or a box for one. Set at the start.
  bool isTv = false;

  static const _next = 'next.tried';

  /// Whether the app shows what is being built for 0.5.0. Everything that a person could
  /// notice of it has to ask this, and the answer can change at any time. It hides things and
  /// protects nothing. It goes away once 0.4.0 is out.
  ///
  /// A choice made in a test version does not count in a stable one.
  bool get triesNext => isTestVersion && (choice<bool>(_next) ?? false);
  set triesNext(bool tries) => setChoice(_next, tries ? true : null);

  static const _later = 'later.tried';

  /// The same as [triesNext], for what is being built for after 0.5.0. Each works whether the
  /// other is on or off. It goes away once 0.5.0 is out.
  bool get triesLater => isTestVersion && (choice<bool>(_later) ?? false);
  set triesLater(bool tries) => setChoice(_later, tries ? true : null);

  static const _tour = 'tour';

  /// Whether the first tour still waits for a server to show.
  bool get isTourDue => choice<String>(_tour) == 'due';

  /// Someone signed in, with an account that they just made if they are [isNew]. Whoever had
  /// one before knows their way around.
  void metPerson({required bool isNew}) {
    if (choice<String>(_tour) == null) {
      setChoice(_tour, isNew ? 'due' : 'seen');
    }
  }

  void tourSeen() => setChoice(_tour, 'seen');

  static const _space = 'reading.space';
  static const _font = 'reading.font';
  static const _wholeApp = 'reading.whole_app';

  /// The space and the font that make text easier to read for this person. Only messages have
  /// them at first. No theme holds it, because people share those.
  Reading get reading => triesLater
      ? Reading(
          space:
              TextSpace.values.asNameMap()[choice<String>(_space)] ??
              TextSpace.normal,
          hasFont: choice<bool>(_font) ?? false,
          isWholeApp: choice<bool>(_wholeApp) ?? false,
        )
      : Reading.normal;
  set reading(Reading reading) {
    final Reading(:space, :hasFont, :isWholeApp) = reading;
    setChoice(_space, space == TextSpace.normal ? null : space.name);
    setChoice(_font, hasFont ? true : null);
    setChoice(_wholeApp, isWholeApp ? true : null);
  }

  static const _thumb = 'call.thumb';

  /// For which thumb the buttons of a call stand on this phone. Null for the usual place. It
  /// depends on the size of the phone, so the person's other devices don't get it.
  CallThumb? get callThumb =>
      triesLater ? CallThumb.values.asNameMap()[choice<String>(_thumb)] : null;
  set callThumb(CallThumb? thumb) => setChoice(_thumb, thumb?.name);

  static const _typing = 'typing.shared';

  /// Whether others see when this person is typing.
  bool get sharesTyping => choice<bool>(_typing) ?? true;
  set sharesTyping(bool shares) => setChoice(_typing, shares ? null : false);

  static const _idle = 'idle.shared';

  /// Whether others see that this person is away once nobody uses this device.
  bool get sharesIdle => choice<bool>(_idle) ?? false;
  set sharesIdle(bool shares) => setChoice(_idle, shares ? true : null);

  static const _shared = 'settings.shared';

  /// Whether this device has the same settings as the person's others, as far as they are
  /// among the `SharedSettings`.
  bool get sharesSettings => choice<bool>(_shared) ?? true;
  set sharesSettings(bool shares) {
    // When it is turned on again, what the others have counts, and not what was changed here.
    if (!shares) _synced = null;
    setChoice(_shared, shares ? null : false);
  }

  Synced? _synced;

  /// The shared settings as an account had them on its server when this device last heard.
  Synced? get synced => _synced;
  set synced(Synced? synced) {
    _synced = synced;
    _saveSoon();
  }

  /// [look] as the person's other devices get it. Its picture stays on this device, and only
  /// the id goes along, so that a device that has the picture still shows it.
  Map<String, Object> toShared(Look look) => {
    'theme': _withoutPicture(look),
    'picture': ?(look.picture?.id ?? _unread[look]),
  };

  /// The opposite of [toShared]. Null for anything that this version would not have written.
  Future<Look?> fromShared(Object json) => switch (json) {
    // One with a picture inside would take long to read.
    {'theme': {'null9_theme': 1 || 2} && final theme} => _theme(
      theme,
      json['picture'],
    ),
    _ => Future.value(),
  };

  /// The themes that the person saved, oldest first.
  List<Look> get themes => _themes;

  /// Keeps [theme], in place of the one with the same name.
  void saveTheme(Look theme) {
    _themes = [
      for (final old in _themes)
        if (old.name != theme.name) old,
      theme,
    ];
    _changed();
  }

  /// Keeps a [theme] from someone else, under another name if one that is already here
  /// has the same. Answers with the theme as it is kept.
  Look keepTheme(Look theme) {
    final known = [...Look.readyMade, ..._themes];
    final name = theme.name;
    for (var n = 2; !known.contains(theme); n++) {
      if (known.every((other) => other.name != theme.name)) {
        saveTheme(theme);
        break;
      }
      theme = theme.copyWith(
        name: '${String.fromCharCodes(name.runes.take(34)).trimRight()} ($n)',
      );
    }
    return theme;
  }

  /// If [theme] was for the day or the night, a ready-made one takes its place.
  void deleteTheme(Look theme) {
    for (final half in HalfOfDay.values) {
      if (_dayThemes[half] == theme) {
        _dayThemes[half] = _standInFor(half, theme);
      }
    }
    _themes = [
      for (final old in _themes)
        if (old != theme) old,
    ];
    _changed();
  }

  /// A small choice that another part of the app keeps here: a [bool], a [num]
  /// or a [String]. Null if there is none, or it has another type.
  T? choice<T extends Object>(String name) {
    final value = _forNow[name] ?? _choices[name];
    return value is T ? value : null;
  }

  /// The names of all choices that start with [prefix].
  Iterable<String> choicesWith(String prefix) =>
      _choices.keys.where((name) => name.startsWith(prefix));

  /// Choices that count in place of the normal ones until this changes, such as while a
  /// game runs. They are never kept. Anything that the person chooses meanwhile counts at
  /// once, and stays.
  set choicesForNow(Map<String, Object> choices) {
    if (mapEquals(choices, _forNow)) return;
    _forNow = {...choices};
    notifyListeners();
  }

  void setChoice(String name, Object? value) {
    assert(value == null || value is bool || value is num || value is String);
    if (_forNow.containsKey(name)) _forNow = {..._forNow}..remove(name);
    if (value == null) {
      _choices.remove(name);
    } else {
      _choices[name] = value;
    }
    _changed();
  }

  /// Removes the choices whose name starts with [prefix].
  void dropChoices(String prefix) {
    final before = _choices.length + _forNow.length;
    _choices.removeWhere((name, _) => name.startsWith(prefix));
    _forNow = {..._forNow}..removeWhere((name, _) => name.startsWith(prefix));
    if (_choices.length + _forNow.length != before) _changed();
  }

  static const _card = 'pause.picture';

  /// The id of the picture on the pause card, or null without one.
  String? get cardPicture => switch (choice<String>(_card)) {
    final id? when _isId.hasMatch(id) => id,
    _ => null,
  };

  /// That picture, or null if it is gone or has changed.
  Future<Uint8List?> loadCardPicture() async {
    final id = cardPicture;
    final bytes = id == null ? null : await _store.loadPicture(id);
    return bytes != null && '${sha256.convert(bytes)}' == id ? bytes : null;
  }

  /// Keeps another one. An old one goes at the next start. Answers whether it worked.
  Future<bool> setCardPicture(Uint8List? png) async {
    if (png == null) {
      setChoice(_card, null);
      return true;
    }
    final id = '${sha256.convert(png)}';
    if (!await _store.savePicture(id, png)) return false;
    setChoice(_card, id);
    return true;
  }

  /// Takes what it can read. Anything else stays as in a new app.
  Future<void> load() async {
    final Object? saved;
    try {
      saved = jsonDecode(await _store.load() ?? '{}');
    } on FormatException {
      return;
    }
    if (saved is! Map) return;
    // Of the look, and then of each theme.
    final pictures = switch (saved['pictures']) {
      final List<Object?> ids => ids,
      _ => const <Object?>[],
    };
    Object? pictureAt(int n) => pictures.elementAtOrNull(n);
    _look = _withNewSpacing(await _theme(saved['look'], pictureAt(0))) ?? _look;
    if (saved['themes'] case final List<Object?> themes) {
      _themes = [
        for (final (n, theme) in themes.indexed)
          ?await _theme(theme, pictureAt(n + 1)),
      ];
    }
    if (saved['day_themes'] case final Map<String, Object?> dayThemes) {
      for (final half in HalfOfDay.values) {
        final theme = await _theme(
          dayThemes[half.name],
          dayThemes['${half.name}_picture'],
        );
        if (theme != null) _dayThemes[half] = theme;
      }
    }
    // Only at the start, or "Undo" could bring back a theme whose picture is gone.
    await _store.dropPicturesExcept({
      ..._keptPictures,
      ..._unread.values,
      if (saved case {'choices': {_card: final String card}}) card,
    });
    if (saved['choices'] case final Map<String, Object?> choices) {
      for (final MapEntry(:key, :value) in choices.entries) {
        if (value is bool || value is num || value is String) {
          _choices[key] = value!;
        }
      }
    }
    if (saved['synced'] case {
      'account': final String account,
      'values': final Map<String, Object?> values,
    }) {
      _synced = (
        account: account,
        values: {
          for (final MapEntry(:key, :value) in values.entries)
            if (value is String) key: value,
        },
      );
    }
    notifyListeners();
  }

  /// Ready-made themes were roomy at first, and choosing a spacing gives a theme another
  /// name. So one that is roomy under its own name never had its spacing chosen.
  static Look? _withNewSpacing(Look? look) {
    if (look == null) return null;
    final compact = look.copyWith(spacing: Spacing.compact);
    return Look.readyMade.contains(compact) ? compact : look;
  }

  /// The ids of pictures that the store has.
  final Set<String> _keptPictures = {};

  /// The ids of pictures that could not be read this time, for example because another
  /// program had the file open. Their themes keep them for the next start.
  final Map<Look, String> _unread = {};

  /// Pictures are files of their own, because the settings are written at every change.
  /// [id] is that of the picture, if the theme has one.
  Future<Look?> _theme(Object? json, Object? id) async {
    final Look theme;
    try {
      theme = themeFromJson(json);
    } on ThemeFileException {
      return null;
    }
    if (id is! String || !_isId.hasMatch(id)) return theme;
    final bytes = await _store.loadPicture(id);
    if (bytes == null) {
      _unread[theme] = id;
      return theme;
    }
    final picture = ThemePicture.kept(id, bytes);
    if (picture == null) return theme;
    _keptPictures.add(id);
    return theme.copyWith(picture: picture);
  }

  static final _isId = RegExp(r'^[0-9a-f]{64}$');

  Future<bool> _savePictures(Iterable<Look> looks) async {
    for (final look in looks) {
      final picture = look.picture;
      if (picture == null || _keptPictures.contains(picture.id)) continue;
      if (!await _store.savePicture(picture.id, picture.png)) return false;
      _keptPictures.add(picture.id);
    }
    return true;
  }

  /// For the settings file, where older versions of the app can still read it.
  static Map<String, Object> _withoutPicture(Look look) => themeToJson(
    look.picture == null ? look : look.copyWith(scene: Scene.none),
  );

  String? _pictureIdOf(Look look) => look.picture?.id ?? _unread[look];

  bool _isSaving = false;
  bool _saveAgain = false;

  void _changed() {
    notifyListeners();
    _saveSoon();
  }

  void _saveSoon() {
    _saveAgain = true;
    if (!_isSaving) unawaited(_save());
  }

  Future<void> _save() async {
    _isSaving = true;
    while (_saveAgain) {
      _saveAgain = false;
      final looks = [_look, ..._themes];
      final dayThemes = {..._dayThemes};
      final text = jsonEncode({
        'look': _withoutPicture(_look),
        'themes': [for (final theme in _themes) _withoutPicture(theme)],
        'choices': _choices,
        if (_synced case (:final account, :final values))
          'synced': {'account': account, 'values': values},
        'pictures': [for (final look in looks) _pictureIdOf(look)],
        if (dayThemes.isNotEmpty)
          'day_themes': {
            for (final MapEntry(key: half, value: look)
                in dayThemes.entries) ...{
              half.name: _withoutPicture(look),
              '${half.name}_picture': _pictureIdOf(look),
            },
          },
      });
      final hasFailed =
          !(await _savePictures([...looks, ...dayThemes.values]) &&
              await _store.save(text));
      if (hasFailed != this.hasFailed) {
        this.hasFailed = hasFailed;
        notifyListeners();
      }
    }
    _isSaving = false;
  }
}
