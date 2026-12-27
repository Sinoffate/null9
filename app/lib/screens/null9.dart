import 'package:material_ui/material_ui.dart';

import '../files/file_settings.dart';
import '../notifications/app_notifications.dart';
import '../profiles/person_picture.dart';
import '../state/app_model.dart';
import '../state/settings.dart';
import '../stream_windows/stream_windows.dart';
import '../theme/palette.dart';
import '../updates/update_checks.dart';
import '../updates/update_question.dart';
import 'home_screen.dart';
import 'parts.dart';
import 'welcome_screen.dart';

/// The whole app.
class Null9 extends StatelessWidget {
  const Null9({
    super.key,
    required this.app,
    required this.settings,
    required this.updates,
    required this.notifications,
    this.streamWindows,
  });

  final AppModel app;
  final Settings settings;
  final UpdateChecks updates;
  final AppNotifications notifications;

  /// Null keeps every stream inside the app.
  final StreamWindows? streamWindows;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: settings,
    builder: (_, _) => FileSettings(
      settings: settings,
      child: _app(
        Palette.of(
          settings.look,
          showsRoleColours: settings.showsRoleColours,
          showsChannelLooks: settings.showsChannelLooks,
        ),
      ),
    ),
  );

  Widget _app(Palette palette) {
    return MaterialApp(
      title: 'Null9',
      debugShowCheckedModeBanner: false,
      theme: palette.theme,
      // Colors follow the sliders in the settings at once.
      themeAnimationStyle: AnimationStyle.noAnimation,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: _Scaled(MediaQuery.textScalerOf(context), palette),
        ),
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
            child: child!,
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
