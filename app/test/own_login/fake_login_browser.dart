import 'dart:async';

import 'package:null9/own_login/browser_trip.dart';
import 'package:null9/own_login/models.dart';
import 'package:null9/own_login/way_back.dart';

/// The browser, with whoever signs in there.
class FakeLoginBrowser {
  final opened = <Uri>[];
  final doors = <FakeDoorway>[];
  bool isThere = true;
  int raised = 0;

  late final browser = LoginBrowser(
    open: (address) async {
      if (isThere) opened.add(address);
      return isThere;
    },
    wait: (_) async {
      doors.add(FakeDoorway());
      return doors.last;
    },
    raise: () async => raised++,
  );

  /// The person pressed the button on the last page.
  void comeBack([String ticket = 'T']) => doors.last._ticket.complete(ticket);
}

class FakeDoorway implements Doorway {
  final _ticket = Completer<String>();
  bool isClosed = false;

  @override
  WayBack get way => const WayBack.port(40123);

  @override
  Future<String> get ticket => _ticket.future;

  @override
  void close() => isClosed = true;
}
