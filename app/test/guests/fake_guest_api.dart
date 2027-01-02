import 'dart:async';
import 'dart:typed_data';

import 'package:null9/api/host_info.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/guests/models.dart';

import '../fake_null9_api.dart';

/// The server's end of a guest pass, in the same log as everything else.
class FakeGuestApi implements GuestApi {
  FakeGuestApi(this._server);

  final FakeNull9Api _server;

  static const guestId = '7c0e6a52-3f0b-4a53-9a44-0c3a5a1f0001';
  static const sessionId = '7c0e6a52-3f0b-4a53-9a44-0c3a5a1f0002';

  late DateTime expiresAt = DateTime.now().add(const Duration(hours: 4));
  bool maySpeak = true;
  String channelName = 'Workshop';
  bool isRecorded = false;
  bool isSomeoneThere = true;

  /// Thrown by the next requests while they are set.
  ApiException? lookFailure;
  ApiException? joinFailure;
  ApiException? leaveFailure;

  /// Hold back the answers to looking and joining until they complete.
  Completer<void>? holdLook;
  Completer<void>? holdJoin;

  /// Holds back the answer to leaving until it completes.
  Completer<void>? holdLeave;

  @override
  Future<GuestOffer> look(String code) async {
    _server.check('look $code');
    await holdLook?.future;
    if (lookFailure case final failure?) throw failure;
    return GuestOffer(
      serverName: 'nullHybrid',
      channelName: channelName,
      madeBy: 'Ann',
      expiresAt: expiresAt,
      maySpeak: maySpeak,
      isRecorded: isRecorded,
      isSomeoneThere: isSomeoneThere,
      host: const HostInfo(
        name: 'Jo Example',
        contact: 'jo@example.org',
        youngestAge: 16,
      ),
    );
  }

  @override
  Future<GuestEntry> join(String code, String name) async {
    _server.check('join $code as $name');
    await holdJoin?.future;
    if (joinFailure case final failure?) throw failure;
    return (
      token: 'guest-token',
      userId: guestId,
      sessionId: sessionId,
      channelId: 'workshop',
      expiresAt: expiresAt,
    );
  }

  @override
  Future<CallGrant> call() async {
    _server.check('guest call');
    await _server.holdCall?.future;
    if (_server.callFailure case final failure?) throw failure;
    return CallGrant(
      url: 'wss://calls.example',
      token: FakeNull9Api.callToken('$guestId:$sessionId'),
    );
  }

  @override
  Future<Uint8List> readPicture(String pictureId) async {
    _server.check('guest picture $pictureId');
    return Uint8List(0);
  }

  @override
  Future<void> leave() async {
    _server.check('guest leaves');
    await holdLeave?.future;
    if (leaveFailure case final failure?) throw failure;
  }
}
