import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'api/http_null9_api.dart';
import 'api/live_updates.dart';
import 'call/livekit_call_service.dart';
import 'notifications/app_notifications.dart';
import 'notifications/desktop_notices.dart';
import 'screens/null9.dart';
import 'state/app_model.dart';
import 'state/session_store.dart';
import 'state/settings.dart';
import 'updates/make_updater.dart';
import 'updates/update_checks.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    for (final font in ['Next', 'Mono']) {
      yield LicenseEntryWithLineBreaks(
        ['Atkinson Hyperlegible $font'],
        await rootBundle.loadString('fonts/OFL-AtkinsonHyperlegible$font.txt'),
      );
    }
  });
  final settings = Settings(FileSettingsStore());
  // First, so that the app does not start in another look.
  await settings.load();
  final calls = LiveKitCallService();
  final app = AppModel(
    store: SystemSessionStore(),
    calls: calls,
    makeApi: HttpNull9Api.new,
    connectLive: connectLive,
    settings: settings,
  );
  final updates = UpdateChecks(settings);
  final notifications = AppNotifications(
    app: app,
    device: settings,
    system: desktopNotices(),
  );
  runApp(
    Null9(
      app: app,
      settings: settings,
      updates: updates,
      notifications: notifications,
    ),
  );
  unawaited(updates.start());
  unawaited(makeUpdater(calls).then((updater) => updates.updater = updater));
  await app.start();
}
