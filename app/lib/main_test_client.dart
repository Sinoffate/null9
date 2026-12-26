import 'package:flutter/widgets.dart';

import 'call/livekit_call_service.dart';
import 'ui/app.dart';

/// The bare test client, for a call without a Null9 server.
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(Null9App(calls: LiveKitCallService()));
}
