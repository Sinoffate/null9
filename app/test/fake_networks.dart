import 'dart:async';

import 'package:null9/call/network_changes.dart';

class FakeNetworks implements NetworkChanges {
  final StreamController<NetworkKind> controller = StreamController.broadcast(
    sync: true,
  );
  @override
  Stream<NetworkKind> get changes => controller.stream;
  @override
  bool isUrgent = false;
  @override
  void dispose() {}
}
