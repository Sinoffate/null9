import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'api/http_null9_api.dart';
import 'api/live_updates.dart';
import 'call/livekit_call_service.dart';
import 'screens/null9.dart';
import 'state/app_model.dart';
import 'state/session_store.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    for (final font in ['Next', 'Mono']) {
      yield LicenseEntryWithLineBreaks(
        ['Atkinson Hyperlegible $font'],
        await rootBundle.loadString('fonts/OFL-AtkinsonHyperlegible$font.txt'),
      );
    }
  });
  final app = AppModel(
    store: SystemSessionStore(),
    calls: LiveKitCallService(),
    makeApi: HttpNull9Api.new,
    connectLive: connectLive,
  );
  runApp(Null9(app: app));
  app.start();
}
