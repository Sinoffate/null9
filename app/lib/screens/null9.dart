import 'package:material_ui/material_ui.dart';

import '../big_screen/big_screen.dart';
import '../big_screen/big_shell.dart';
import '../big_screen/pads.dart';
import '../files/file_settings.dart';
import '../interfaces/app_interface.dart';
import '../interfaces/page_look.dart';
import '../interfaces/scene_theme.dart';
import '../invites/invite_links.dart';
import '../invites/invite_question.dart';
import '../notifications/app_notifications.dart';
import '../profiles/person_picture.dart';
import '../state/app_model.dart';
import '../state/settings.dart';
import '../stream_windows/stream_windows.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import '../updates/update_checks.dart';
import '../updates/update_question.dart';
import 'home_screen.dart';
import 'parts.dart';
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

  @override
  State<Null9> createState() => _Null9State();
}

class _Null9State extends State<Null9> {
  late final _bigScreen = BigScreen(widget.settings, pads: widget.pads)
    ..asksToStart = widget.asksForBigScreen;

  @override
  void dispose() {
    _bigScreen.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.settings,
    builder: (_, _) => FileSettings(settings: widget.settings, child: _app()),
  );

  Widget _app() {
    final Null9(
      :app,
      :settings,
      :updates,
      :notifications,
      :links,
      :streamWindows,
    ) = widget;
    // Pages, menus and windows look like the chosen interface.
    chosenInterface(settings)?.loadFonts();
    final palette = appPalette(settings);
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
        child: StreamerScope(
          mode: app.streamerMode,
          child: ListenableBuilder(
            listenable: app,
            child: switch (streamWindows) {
              final windows? => StreamWindowsLayer(
                windows: windows,
                child: child!,
              ),
              null => child!,
            },
            builder: (_, child) => ProfileScope(
              session: app.session,
              motion: settings.pictureMotion,
              child: BigShell(screen: _bigScreen, child: child!),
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
              child: WelcomeScreen(app: app, links: links),
            );
          }
          final home = HomeScreen(
            key: ObjectKey(session),
            app: app,
            session: session,
            settings: settings,
            updates: updates,
            notifications: notifications,
          );
          return UpdateQuestion(
            checks: updates,
            child: links == null
                ? home
                : InviteQuestion(
                    key: ObjectKey(session),
                    links: links,
                    session: session,
                    child: home,
                  ),
          );
        },
      ),
    );
  }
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
