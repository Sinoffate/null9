import 'package:material_ui/material_ui.dart';

import '../files/file_settings.dart';
import '../notifications/app_notifications.dart';
import '../profiles/person_picture.dart';
import '../state/app_model.dart';
import '../state/settings.dart';
import '../stream_windows/stream_windows.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import '../ui/tv.dart';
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
    this.streamWindows,
    this.isTv = false,
  });

  final AppModel app;
  final Settings settings;
  final UpdateChecks updates;
  final AppNotifications notifications;

  /// Null keeps every stream inside the app.
  final StreamWindows? streamWindows;

  /// Whether people use it with the remote of a TV.
  final bool isTv;

  @override
  State<Null9> createState() => _Null9State();
}

class _Null9State extends State<Null9> {
  /// What the colours were made from, and the colours. New ones draw the whole app again, so
  /// other settings, such as a volume, must not make any.
  (Object, Palette, ThemeData)? _colours;

  (Palette, ThemeData) _coloursOf(Settings settings) {
    final from = (
      settings.look,
      settings.showsRoleColours,
      settings.showsChannelLooks,
    );
    if (_colours case (final old, final palette, final theme)
        when old == from) {
      return (palette, theme);
    }
    final palette = Palette.of(
      settings.look,
      showsRoleColours: settings.showsRoleColours,
      showsChannelLooks: settings.showsChannelLooks,
    );
    final theme = palette.theme;
    _colours = (from, palette, theme);
    return (palette, theme);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.settings,
    builder: (_, _) => FileSettings(settings: widget.settings, child: _app()),
  );

  Widget _app() {
    final Null9(:app, :settings, :updates, :notifications, :streamWindows) =
        widget;
    final (palette, theme) = _coloursOf(settings);
    return MaterialApp(
      title: 'Null9',
      debugShowCheckedModeBanner: false,
      theme: theme,
      // Colors follow the sliders in the settings at once.
      themeAnimationStyle: AnimationStyle.noAnimation,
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
              child: widget.isTv ? RemoteKeys(child: child!) : child!,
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
          return UpdateQuestion(
            checks: updates,
            child: session == null
                ? WelcomeScreen(app: app)
                : HomeScreen(
                    key: ObjectKey(session),
                    app: app,
                    session: session,
                    settings: settings,
                    updates: updates,
                    notifications: notifications,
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
