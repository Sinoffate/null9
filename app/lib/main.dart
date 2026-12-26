import 'package:flutter/widgets.dart';

import 'call/livekit_call_service.dart';
import 'ui/app.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(Null9App(calls: LiveKitCallService()));
}
