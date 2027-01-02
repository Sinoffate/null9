import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../big_screen/big_screen.dart';
import '../big_screen/big_shell.dart';
import '../big_screen/pads.dart';
import '../big_screen/tv_sign_in.dart';
import '../files/file_settings.dart';
import '../guests/guest_layer.dart';
import '../interfaces/app_interface.dart';
import '../interfaces/page_look.dart';
import '../interfaces/scene_fonts.dart';
import '../interfaces/scene_theme.dart';
import '../invites/invite_links.dart';
import '../invites/invite_question.dart';
import '../live_alerts/live_follows.dart';
import '../notifications/app_notifications.dart';
import '../own_login/paused_cover.dart';
import '../picture_words/outgoing_words.dart';
import '../picture_words/words_scope.dart';
import '../profiles/person_picture.dart';
import '../sound_packs/sound_packs.dart';
import '../sounds/sound_player.dart';
import '../state/app_model.dart';
import '../state/session.dart';
import '../state/settings.dart';
import '../stream_windows/stream_windows.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/day_changer.dart';
import '../theme/palette.dart';
import '../theme/reading.dart';
import '../theme/sign_shapes.dart';
import '../ui/tv.dart';
import '../ui/window_frame.dart';
import '../updates/update_checks.dart';
import '../updates/update_question.dart';
import '../voice_widgets/voice_widgets.dart';
import 'home_screen.dart';
import 'parts.dart';
import 'title_bar.dart';
import 'welcome_screen.dart';

/// The whole app.
class Null9 extends StatefulWidget {
  const Null9({
    super.key,
    required this.app,
    required this.settings,
    required this.updates,
    required this.notifications,
    this.links,
    this.streamWindows,
    this.pads,
    this.asksForBigScreen = false,
    this.voiceWidgets,
    this.frame,
    this.words,
  });

  final AppModel app;
  final Settings settings;
  final UpdateChecks updates;
  final AppNotifications notifications;

  /// Null opens no links.
  final InviteLinks? links;

  /// Null keeps every stream inside the app.
  final StreamWindows? streamWindows;

  /// The gamepads of this computer. Null where there is no way to read them.
  final Pads? pads;

  /// Whether to ask if this device should start in big screen mode.
  final bool asksForBigScreen;

  /// The channels on the home screen of a phone. Null on a computer.
  final VoiceWidgets? voiceWidgets;

  /// Null leaves the frame of the window to the system.
  final WindowFrame? frame;

  /// Null reads no words in pictures.
  final WordsReader? words;

  @override
  State<Null9> createState() => _Null9State();
}

class _Null9State extends State<Null9> {
  late final _bigScreen = BigScreen(widget.settings, pads: widget.pads)
    ..asksToStart = widget.asksForBigScreen;
  late final _dayChanger = DayChanger(widget.settings);

  @override
  void initState() {
    super.initState();
    _dayChanger.start();
    _session = widget.app.session;
    widget.app.addListener(_onApp);
  }

  Session? _session;

  void _onApp() {
    if (_session == widget.app.session) return;
    _session = widget.app.session;
    _bigScreen.forget();
  }

  @override
  void dispose() {
    widget.app.removeListener(_onApp);
    _dayChanger.dispose();
    _bigScreen.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.settings,
    builder: (context, _) => FileSettings(
      settings: widget.settings,
      child: WordsScope(reader: widget.words, child: _app(context)),
    ),
  );

  /// Builds everything below [context] again. What never changes, such as a title in an
  /// interface, would else keep the letters that it was made with.
  static void _buildAllAgain(BuildContext context) {
    void again(Element element) {
      element
        ..markNeedsBuild()
        ..visitChildren(again);
    }

    (context as Element).visitChildren(again);
  }

  Widget _app(BuildContext context) {
    final Null9(:app, :settings, :updates, :notifications, :links) = widget;
    final interface = chosenInterface(settings);
    // Pages, menus and windows look like the chosen interface.
    interface?.loadFonts();
    Widget guests(Widget child) =>
        GuestLayer(app: app, settings: settings, links: links, child: child);
    final reading = settings.reading;
    if (reading.hasFont) unawaited(Reading.loadFont());
    if (SceneFont.standIn != reading.appFont) {
      SceneFont.standIn = reading.appFont;
      _buildAllAgain(context);
    }
    final palette = appPalette(settings).withFont(reading.appFont);
    return MaterialApp(
      title: 'Null9',
      debugShowCheckedModeBanner: false,
      // Made once for each palette, because a new one draws the whole app again.
      theme: SceneTheme.themeOf(palette),
      // Colors follow the sliders in the settings at once.
      themeAnimationStyle: AnimationStyle.noAnimation,
      navigatorObservers: [_bigScreen.observer],
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: _Scaled(MediaQuery.textScalerOf(context), palette),
        ),
        child: LiveFollowsScope(
          follows: notifications.follows,
          child: ReadingScope(
            reading: reading,
            child: SignShapes(
              hasSecond: settings.triesLater,
              child: StreamerScope(
                mode: app.streamerMode,
                child: ListenableBuilder(
                  listenable: app,
                  child: _windows(switch (widget.frame) {
                    final frame? => FramedWindow(
                      frame: frame,
                      interface: interface,
                      child: BigShell(screen: _bigScreen, child: child!),
                    ),
                    null => BigShell(screen: _bigScreen, child: child!),
                  }),
                  builder: (_, child) => ProfileScope(
                    session: app.session,
                    motion: settings.pictureMotion,
                    showsLooks: settings.triesLater && settings.showsLooks,
                    showsBanners: settings.triesLater && settings.showsBanners,
                    child: settings.isTv
                        ? RemoteKeys(
                            isQuiet: () => _bigScreen.isShown,
                            child: child!,
                          )
                        : child!,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
      home: ListenableBuilder(
        listenable: app,
        builder: (context, _) {
          final session = app.session;
          if (app.isStarting) {
            return const Scaffold(body: Center(child: Mark()));
          }
          if (session == null) {
            return UpdateQuestion(
              checks: updates,
              child: guests(
                settings.isTv && (interface?.isBigScreen ?? false)
                    ? TvSignIn(app: app, settings: settings)
                    : WelcomeScreen(app: app, links: links),
              ),
            );
          }
          final home = SoundPackScope(
            settings: settings,
            packs: SoundPacks(
              session: session,
              player: SoundPlayer.forThisSystem(),
            ),
            child: PausedCover(
              key: ObjectKey(session),
              app: app,
              session: session,
              child: HomeScreen(
                app: app,
                session: session,
                settings: settings,
                updates: updates,
                notifications: notifications,
                voiceWidgets: widget.voiceWidgets,
              ),
            ),
          );
          return UpdateQuestion(
            checks: updates,
            child: guests(
              links == null
                  ? home
                  : InviteQuestion(
                      key: ObjectKey(session),
                      links: links,
                      session: session,
                      child: home,
                    ),
            ),
          );
        },
      ),
    );
  }

  /// Around the app's own window, those of the streams.
  Widget _windows(Widget child) => switch (widget.streamWindows) {
    final windows? => StreamWindowsLayer(windows: windows, child: child),
    null => child,
  };
}

/// The system's text size, times the one chosen in the app.
class _Scaled extends TextScaler {
  const _Scaled(this._system, this._palette);

  final TextScaler _system;
  final Palette _palette;

  @override
  double scale(double fontSize) => _system.scale(fontSize * _palette.textScale);

  @override
  double get textScaleFactor => scale(14) / 14;

  @override
  bool operator ==(Object other) =>
      other is _Scaled &&
      other._system == _system &&
      other._palette.textScale == _palette.textScale;

  @override
  int get hashCode => Object.hash(_system, _palette.textScale);
}
