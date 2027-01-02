import '../call/call_key_link.dart';
import '../direct/direct_messages.dart';
import '../friends/friends.dart';
import '../api/models.dart';
import '../api/null9_api.dart';
import '../state/known_devices.dart';
import '../state/session.dart';
import 'guest_server.dart';

/// What the app knows while this person is a guest: one call, and nothing around it.
class GuestSession extends Session {
  GuestSession({
    required this.guestServer,
    required super.address,
    required super.voice,
    required SecretStore super.deviceKey,
    required void Function() onPassEnded,
    required this._onLeft,
    super.connectTerminal,
    super.networks,
  }) : super(
         api: guestServer,
         account: Account(
           id: guestServer.pass.userId,
           username: '',
           displayName: guestServer.pass.name,
           hasJoinSounds: false,
           hasStatuses: false,
         ),
         connectLive: guestServer.connect,
         onEnded: (_) => onPassEnded(),
         // Nobody is remembered from here, and whoever is signed in keeps their own list.
         knownDevices: KnownDevices(null),
         // Cameras of others show whatever the person chose for their own servers.
         triesNext: () => true,
         triesLater: () => true,
       );

  final GuestServer guestServer;
  final void Function() _onLeft;

  @override
  bool get isGuest => true;
  @override
  DirectMessages? get direct => null;
  @override
  Friends? get friends => null;

  @override
  bool get isHereToListen => !guestServer.pass.maySpeak;

  /// Whoever made the pass may have been muted, which is not for a guest to know.
  @override
  String muteReason(Channel channel) =>
      isHereToListen ? 'You are here to listen' : "You can't speak right now";

  /// The server closes the connection of a guest only once their pass is over, and "me" asks
  /// nobody here.
  @override
  Future<bool> askWhyEnded() async {
    api.onSignedOut?.call(ApiProblem.signedOut);
    return true;
  }

  // The key of a guest is gone after the call, and so are those that they compared.
  @override
  bool canRemember(String userId) => false;

  @override
  String nameOf(String userId, {String? serverId}) =>
      guestServer.nameOf(userId) ?? super.nameOf(userId, serverId: serverId);
  @override
  String? currentNameOf(String userId) =>
      guestServer.nameOf(userId) ?? super.currentNameOf(userId);

  Channel get _channel => voiceChannels.single;

  /// Joins the call of the pass with the microphone off.
  Future<void> enter() => joinCall(_channel, isMuted: true);

  /// The way out uses up the pass, so there is no going back from here.
  @override
  Future<void> leaveCall() async {
    _onLeft();
    await super.leaveCall();
  }
}
