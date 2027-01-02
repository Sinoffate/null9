import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:livekit_client/livekit_client.dart'
    show RemoteTrack, VideoTrack;

import '../pointing/screen_dot.dart';
import '../terminal/terminal_socket.dart';
import '../terminal/terminals.dart';
import 'call_access.dart';
import 'call_key_library.dart';
import 'call_key_link.dart';
import 'kept_streams.dart';
import 'keys/api.dart';
import 'received_shares.dart';
import 'share_preview.dart' show wholePicture;
import 'share_support.dart';
import 'shown_picture.dart';
import 'stream_details.dart';
import 'watch_agreement.dart';
import 'watch_allowance.dart';
import 'watch_connection.dart';
import 'watching.dart';

/// The call that this device is in, as far as watching needs it.
abstract interface class CurrentCall {
  String get channelId;

  /// The key of the Null9 server, while we are in the group of the call.
  List<int>? get serverKey;

  /// The device key of everyone in that group, as text.
  Map<String, String> get deviceKeys;

  /// Where its shares come in. Null while it is not connected.
  ShareReceiver? get receiver;
}

/// What this device shares and watches on one Null9 server, in the call or not.
class WatchingShares implements Watching, WatchHost {
  WatchingShares({
    this._connect = _connectAlone,
    this._loadLibrary = loadCallKeyLibrary,
    this._makeAgreement = _realAgreement,
    this._count = _countPackets,
    ScreenDot? screenDot,
  }) : _screenDot = screenDot ?? ScreenDot();

  static WatchAgreement _realAgreement(
    WatchHost host,
    void Function() onChanged,
  ) => WatchAgreement(host: host, onChanged: onChanged);

  static ShareConnection _connectAlone(
    String channelId,
    Future<SharePlace?> Function() askForPlace,
    void Function() onChanged,
  ) => WatchConnection(askForPlace: askForPlace, onChanged: onChanged);

  final ShareConnection Function(
    String channelId,
    Future<SharePlace?> Function() askForPlace,
    void Function() onChanged,
  )
  _connect;
  final Future<void> Function() _loadLibrary;
  final WatchAgreement Function(WatchHost host, void Function() onChanged)
  _makeAgreement;
  final Future<({int received, int lost})> Function(VideoTrack picture) _count;

  @override
  final ValueNotifier<WatchState> state = ValueNotifier(const WatchState());

  @override
  late final Terminals terminals = Terminals(_TerminalHost(this));

  WatchServer? _server;
  WatchAgreement? _agreement;
  CallDevice? _device;
  String? _identity;
  Future<void>? _preparing;
  List<StreamSubscription<void>> _listening = const [];

  /// How long the message about a share that is over stays.
  static const _overFor = Duration(seconds: 10);

  /// How long a picture still comes in after it went off the screen. Each time it comes
  /// back, the sharer has to send a whole picture, which costs everyone.
  static const _restsAfter = Duration(seconds: 5);

  CurrentCall? _call;

  /// Whether the app itself can't be seen, as on a phone whose screen is off. No picture
  /// needs to come in then, wherever it would stand.
  bool _isOffScreen = false;
  set isOffScreen(bool isOffScreen) {
    if (isOffScreen == _isOffScreen) return;
    _isOffScreen = isOffScreen;
    _opened.forEach(_lookAtPlaces);
    _connections();
    _show();
  }

  /// By channel, for those whose call we are not in.
  final _alone = <String, ShareConnection>{};
  var _allowance = WatchAllowance();
  final _opened = <_Opened>[];

  /// How loud the shares of a person are, also the next ones.
  final _volumes = <String, double>{};

  /// The same, without silence.
  final _heard = <String, double>{};

  /// How sharp this person wants the shares of someone, also the next ones.
  final _choices = <String, PictureChoice>{};

  /// The groups of shares that this device was taken out of.
  final _takenOutOf = <String>{};
  int _lastId = 0;

  /// Runs while several pictures come in and there is no call whose voice tells how the
  /// connection does.
  Timer? _looks;
  bool _isCounting = false;

  /// What each picture had counted at the last look, and what came in all since.
  Map<int, ({int received, int lost})> _counted = const {};
  int _received = 0;
  int _lost = 0;

  /// How long these looks have gone on.
  Duration _looked = Duration.zero;
  static const _lookEvery = Duration(seconds: 2);

  /// The [WatchedShare.id] of the share that pauses last.
  int? _preferred;

  /// Runs after every change of the keys, before anything else hears of it. When our
  /// picture may not be sent any more, that must stop before this returns.
  void Function()? onKeysChanged;

  @override
  void use(WatchServer? server) {
    if (server == _server) return;
    for (final one in _listening) {
      unawaited(one.cancel());
    }
    _server?.trustChanges.removeListener(_onTrust);
    ShareFormat.h265Played.removeListener(_onFormats);
    _agreement?.close();
    _agreement = null;
    terminals.reset();
    for (final one in _opened) {
      one.stopTimers();
    }
    _opened.clear();
    _volumes.clear();
    _heard.clear();
    _choices.clear();
    _takenOutOf.clear();
    _connections();
    _device?.dispose();
    _device = null;
    _identity = null;
    _preparing = null;
    _server = server;
    _listening = server == null
        ? const []
        : [
            server.messages.listen((one) {
              _agreement?.receive(one);
              terminals.receive(one);
            }),
            server.reconnections.listen((_) {
              _agreement?.reconnected();
              terminals.reconnected();
            }),
            server.presences.listen((_) {
              _agreement?.sharesChanged();
              terminals.sharesChanged();
              _show();
            }),
          ];
    server?.trustChanges.addListener(_onTrust);
    if (server != null) ShareFormat.h265Played.addListener(_onFormats);
    _show();
  }

  void _onTrust() => _agreement?.callChanged();
  void _onFormats() => _agreement?.formatsChanged();

  /// We came into a call, or left it. The pictures go on over the other connection.
  void useCall(CurrentCall? call) {
    // The voice of a call and the pictures count different packets.
    if ((call == null) != (_call == null)) _allowance = WatchAllowance();
    _call = call;
    callChanged();
  }

  /// This device went to another network.
  void networkChanged() => _agreement?.networkChanged();

  /// Someone came into the group of the call or left it, or the media server has something
  /// else.
  void callChanged() {
    _agreement?.callChanged();
    terminals.callChanged();
    _connections();
    _show();
  }

  /// How the voice of our call does, as [WatchAllowance.look] takes it. While it suffers,
  /// shares pause.
  void lookAtVoice({
    required Duration now,
    required Duration? delay,
    required int received,
    required int lost,
  }) => _look(now: now, delay: delay, received: received, lost: lost);

  void _look({
    required Duration now,
    required Duration? delay,
    required int received,
    required int lost,
  }) {
    final before = (_allowance.paused, _allowance.isLighter);
    final canWait = _canWait;
    _allowance.look(
      now: now,
      delay: delay,
      received: received,
      lost: lost,
      pictures: canWait.length,
      sharp: canWait
          .where((watch) => _receiverOf(watch)?.canGoLight(watch) ?? false)
          .length,
    );
    if ((_allowance.paused, _allowance.isLighter) == before) return;
    _connections();
    _show();
  }

  /// The shares that can pause, the one to keep longest first. The first one in our call
  /// never does, because its connection puts the voice first. Several there could still be
  /// too much for it. Without a call, the first one never does either. Those that nobody
  /// sees don't come in anyway.
  List<Watch> get _canWait {
    final call = _call;
    final open = [
      for (final one in [
        ..._opened.where((one) => one.id == _preferred),
        ..._opened.where((one) => one.id != _preferred),
      ])
        // Sound alone is too little to help the voice.
        if (one.watch case final watch?
            when watch.group != null &&
                !watch.isResting &&
                !watch.isPictureClosed)
          watch,
    ];
    final first = open
        .where((watch) => call == null || watch.channelId == call.channelId)
        .firstOrNull;
    return [
      for (final watch in open)
        if (watch != first) watch,
    ];
  }

  Set<Watch> get _waiting => _allowance.paused == 0
      ? const {}
      : {..._canWait.reversed.take(_allowance.paused)};

  /// A picture came or went.
  void pictureChanged() => _show();

  /// Has the shares make room for each other while no call does it. When more arrives than
  /// the connection carries, all of them would stutter.
  void _lookAtPictures() {
    final needsLook =
        _call == null &&
        _opened.where((one) => one.watch?.mayReceive ?? false).length > 1;
    if (!needsLook) {
      _looks?.cancel();
      _looks = null;
      _counted = const {};
    } else {
      _looks ??= Timer.periodic(_lookEvery, (_) => unawaited(_countPictures()));
    }
  }

  Future<void> _countPictures() async {
    _looked += _lookEvery;
    if (_isCounting) return;
    _isCounting = true;
    try {
      final pictures = {
        for (final one in _opened)
          if (one.watch case final watch? when !watch.isResting)
            one.id: ?_receiverOf(watch)?.trackOf(watch),
      };
      final counts = await Future.wait(pictures.values.map(_count));
      if (_looks == null) return;
      final before = _counted;
      _counted = Map.fromIterables(pictures.keys, counts);
      // Only what came since the last look, because pictures come and go.
      for (final MapEntry(key: id, value: now) in _counted.entries) {
        final last = before[id];
        if (last == null || now.received < last.received) continue;
        _received += now.received - last.received;
        _lost += now.lost - last.lost;
      }
      _look(now: _looked, delay: null, received: _received, lost: _lost);
    } catch (_) {
      // A connection is being rebuilt.
    } finally {
      _isCounting = false;
    }
  }

  static Future<({int received, int lost})> _countPackets(
    VideoTrack picture,
  ) async {
    var (received, lost) = (0, 0);
    if (picture case final RemoteTrack track) {
      for (final report in await track.receiver?.getStats() ?? const []) {
        if (report.type != 'inbound-rtp') continue;
        received += (report.values['packetsReceived'] as num? ?? 0).toInt();
        lost += (report.values['packetsLost'] as num? ?? 0).toInt();
      }
    }
    return (received: received, lost: lost);
  }

  /// Says how large the picture of a share is in one [place] on the screen, in its pixels,
  /// or that it can't be seen there any more.
  void place(int shareId, Object place, Size? size) {
    final one = _opened.where((one) => one.id == shareId).firstOrNull;
    if (one == null) return;
    size == null ? one.places.remove(place) : one.places[place] = size;
    final watch = one.watch;
    final wasResting = watch?.isResting ?? false;
    final before = watch?.shownSize;
    _lookAtPlaces(one);
    if (watch == null) return;
    if (wasResting && !watch.isResting) {
      _connections();
    } else if (watch.shownSize != before) {
      _receiverOf(watch)?.applySizes();
    }
  }

  void _lookAtPlaces(_Opened one) {
    final watch = one.watch;
    if (watch == null) return;
    watch.shownSize = one.places.values.fold<Size?>(
      null,
      (most, size) => most == null
          ? size
          : Size(max(most.width, size.width), max(most.height, size.height)),
    );
    // Without a picture there is nothing to put on the screen yet. One that is kept has to
    // go on coming in.
    if (one.places.isNotEmpty && !_isOffScreen ||
        watch.isKept ||
        _receiverOf(watch)?.trackOf(watch) == null) {
      one.resting?.cancel();
      one.resting = null;
      watch.isResting = false;
      return;
    }
    if (watch.isResting) return;
    one.resting ??= Timer(_restsAfter, () {
      one.resting = null;
      watch.isResting = true;
      _connections();
      _show();
    });
  }

  /// Gets our own device ready, which has the same key as in a call.
  Future<void> prepare() =>
      _preparing ??= _prepare().onError((Object error, StackTrace stack) {
        // The next one may work.
        _preparing = null;
        Error.throwWithStackTrace(error, stack);
      });

  Future<void> _prepare() async {
    final server = _server!;
    await _loadLibrary();
    final identity = await server.identity();
    final device = await server.devices.forCall(identity);
    if (_server != server) return device.dispose();
    _identity = identity;
    _device = device;
    _agreement = _makeAgreement(this, _changed);
  }

  /// Starts the keys of a share in our call, or of a [stream] in any channel. Null if there
  /// is one already. Call [prepare] first. [streamId] is as for [WatchAgreement.share].
  SharedWatch? share(
    String channelId, {
    StreamPlace? stream,
    String? streamId,
  }) {
    final shared = _agreement?.share(
      channelId,
      stream: stream,
      streamId: streamId,
    );
    return shared?..restPointing(rests: _pointingRests);
  }

  bool get isSharing => shared != null;

  /// The keys of what this device shares.
  SharedWatch? get shared => _agreement?.shared;

  /// As [WatchServer.askToSpeak].
  Future<SharePlace?> askToSpeak(String channelId) async =>
      await _server?.askToSpeak(channelId);

  /// The name of this device. Null before [prepare].
  @override
  String? get identity => _identity;

  // What the agreement asks

  @override
  List<int>? get serverKey => _call?.serverKey;
  @override
  String? keyInCall(String identity) => _call?.deviceKeys[identity];
  @override
  Iterable<String> sharesOf(String channelId, String userId) =>
      _server?.sharesOf(channelId, userId) ?? const [];
  @override
  CallDevice newDevice() => _device!.forCall();

  /// One that failed stays out until the app starts again.
  @override
  Set<ShareFormat> get playableFormats =>
      ShareFormat.playedHere.difference(_failedFormats);
  final _failedFormats = <ShareFormat>{};
  @override
  void cannotPlay(ShareFormat format) => _failedFormats.add(format);
  @override
  void send(Map<String, Object?> message) => _server?.send(message);
  @override
  WatchTrust trustOf(String userId, String deviceKey) =>
      switch (_server?.trustOf(userId, deviceKey)) {
        DeviceTrust.verified => WatchTrust.known,
        DeviceTrust.wrongPerson ||
        DeviceTrust.removed ||
        DeviceTrust.otherDevice ||
        DeviceTrust.sameName => WatchTrust.warned,
        DeviceTrust.newDevice ||
        DeviceTrust.notVerified ||
        null => WatchTrust.notCompared,
      };

  // What the person does

  @override
  void watch(String channelId, String userId, {String? streamId}) {
    // One that ended makes room for the next.
    _opened.removeWhere((one) {
      final isOld =
          one.isEnded &&
          one.channelId == channelId &&
          one.userId == userId &&
          (streamId == null || one.streamId == streamId);
      if (isOld) one.stopTimers();
      return isOld;
    });
    unawaited(_open(_Opened(++_lastId, channelId, userId, streamId)));
    _show();
  }

  Future<void> _open(_Opened opened) async {
    _opened.add(opened);
    final server = _server;
    try {
      await prepare();
    } catch (_) {
      // No connection, or no key for this device. "Try again" does all of it anew.
      opened.problem = WatchEnd.notAvailable;
      if (_server == server) _show();
      return;
    }
    if (_server != server || !_opened.contains(opened)) return;
    final groups = switch (opened.streamId) {
      final id? => [?server!.streamsIn(opened.channelId)[id]],
      null => sharesOf(opened.channelId, opened.userId),
    };
    for (final groupId in groups) {
      opened.watch = _agreement!.watch(
        channelId: opened.channelId,
        userId: opened.userId,
        groupId: groupId,
      );
      if (opened.watch case final watch?) {
        watch.volume = _volumes[opened.userId] ?? 1;
        watch.choice = _choices[opened.userId] ?? PictureChoice.automatic;
        break;
      }
    }
    if (opened.watch == null) {
      final isOpenAlready = _opened.any(
        (one) =>
            one != opened &&
            one.watch != null &&
            one.channelId == opened.channelId &&
            one.userId == opened.userId &&
            (opened.streamId == null || one.streamId == opened.streamId),
      );
      if (isOpenAlready) {
        _opened.remove(opened);
      } else {
        opened.problem = WatchEnd.notAvailable;
      }
    }
    _changed();
  }

  @override
  bool canWatch(String channelId, String userId) =>
      sharesOf(channelId, userId).any((id) => !_takenOutOf.contains(id));

  @override
  bool canWatchStream(String channelId, String streamId) {
    final id = _server?.streamsIn(channelId)[streamId];
    return id != null && !_takenOutOf.contains(id);
  }

  _Opened? _find(WatchedShare share) =>
      _opened.where((one) => one.id == share.id).firstOrNull;

  @override
  void tryAgain(WatchedShare share) {
    final opened = _find(share);
    if (opened == null || !opened.isEnded) return;
    watch(opened.channelId, opened.userId, streamId: opened.streamId);
  }

  @override
  void watchAnyway(WatchedShare share) => _find(share)?.watch?.accept();

  @override
  void prefer(WatchedShare? share) {
    if (share?.id == _preferred) return;
    _preferred = share?.id;
    if (_allowance.paused == 0) return;
    _connections();
    _show();
  }

  @override
  void close(WatchedShare share) {
    final opened = _find(share);
    if (opened == null) return;
    _opened.remove(opened);
    opened.stopTimers();
    opened.watch?.stop();
    _changed();
  }

  @override
  void answer(ShareDevice device, {required bool mayWatch}) {
    final share = _agreement?.shared;
    final asked = share?.questions
        .where(
          (one) =>
              one.identity == device.identity &&
              one.deviceKey == device.deviceKey,
        )
        .firstOrNull;
    if (asked != null) share!.answer(asked, mayWatch: mayWatch);
  }

  @override
  void takeOut(String userId) => _agreement?.shared?.takeOut(userId);

  @override
  void letPoint(ShareDevice? viewer) =>
      _agreement?.shared?.letPoint(viewer?.identity);

  /// Nobody can point at our share while it is covered.
  void restPointing({required bool rests}) {
    _pointingRests = rests;
    _agreement?.shared?.restPointing(rests: rests);
  }

  /// Also holds for a share that has no group yet.
  bool _pointingRests = false;

  final ScreenDot _screenDot;
  SharedPlace? _sharedPlace;
  bool _isDotOnScreen = false;

  /// The dot that [_onOwnDot] listens to.
  ValueListenable<PointedDot?>? _followed;

  /// What of this computer's screen is shared next. Null if it can't have the dot on it.
  set sharedPlace(SharedPlace? place) {
    _sharedPlace = ScreenDot.isSupported ? place : null;
    _isDotOnScreen = _sharedPlace != null;
    _dotArea = PointedDot.everything;
  }

  /// Which part of that place viewers see. Null while nobody knows.
  set dotArea(Rect? area) {
    if (area == _dotArea) return;
    _dotArea = area;
    unawaited(_onOwnDot());
  }

  Rect? _dotArea = PointedDot.everything;

  void _followOwnDot() {
    final dot = _agreement?.shared?.dot;
    if (dot == _followed) return;
    _followed?.removeListener(_onOwnDot);
    _followed = dot?..addListener(_onOwnDot);
    unawaited(_onOwnDot());
  }

  Future<void> _onOwnDot() async {
    final place = _sharedPlace;
    if (place == null) return;
    final pointer = state.value.own?.pointer;
    final dot = _followed?.value;
    if (dot == null || pointer == null) return _screenDot.hide();
    final area = _dotArea;
    if (area == null) unawaited(_screenDot.hide());
    final isShown =
        area != null &&
        await _screenDot.show(place, dot.within(area), pointer.name);
    // The preview has it meanwhile. A window can be out of sight for a moment only.
    if (place != _sharedPlace || area != _dotArea) return;
    if (isShown == _isDotOnScreen) return;
    _isDotOnScreen = isShown;
    _show();
  }

  static final _noDot = ValueNotifier<PointedDot?>(null);
  @override
  ValueListenable<PointedDot?> get ownDot => _agreement?.shared?.dot ?? _noDot;
  @override
  ValueListenable<PointedDot?> dotOf(WatchedShare share) =>
      _find(share)?.watch?.dot ?? _noDot;
  @override
  void startPointing(WatchedShare share) =>
      _find(share)?.watch?.startPointing();
  @override
  void stopPointing(WatchedShare share) => _find(share)?.watch?.stopPointing();
  @override
  void point(WatchedShare share, PointedDot spot) =>
      _find(share)?.watch?.point(spot);

  @override
  String? personCode(ShareDevice device) {
    bool has(Iterable<WatchDevice> devices) => devices.any(
      (one) =>
          one.identity == device.identity && one.deviceKey == device.deviceKey,
    );
    final shared = _agreement?.shared;
    List<int> code = const [];
    try {
      if (shared != null && has(shared.viewers)) {
        code = shared.personCode(device.identity);
      } else {
        final watch = _agreement?.watches
            .where((one) => has([?one.sharer, ...one.viewers]))
            .firstOrNull;
        code = watch?.personCode(device.identity) ?? const [];
      }
    } on CallKeyError {
      // Our own device has none.
    }
    return code.isEmpty
        ? null
        : code.map((group) => '$group'.padLeft(5, '0')).join(' ');
  }

  @override
  Widget pictureOf(WatchedShare share) {
    final track = trackOf(share);
    if (track == null) return const SizedBox.shrink();
    return ShownPicture(
      key: ValueKey(share.id),
      onShown: (place, size) => this.place(share.id, place, size),
      child: wholePicture(track),
    );
  }

  @override
  void closePicture(WatchedShare share) => _setPictureClosed(share, true);

  @override
  void openPicture(WatchedShare share) => _setPictureClosed(share, false);

  void _setPictureClosed(WatchedShare share, bool isClosed) {
    final watch = _find(share)?.watch;
    if (watch == null || watch.isPictureClosed == isClosed) return;
    watch.isPictureClosed = isClosed;
    _connections();
    _show();
  }

  @override
  void stopListening() =>
      state.value.watched.where((one) => one.isOnlySound).forEach(close);

  // It looks for the track each time, because the picture can move to another connection.
  @override
  Stream<StreamDetails?> detailsOf(WatchedShare share) => measureStream(
    isMine: false,
    reports: () async => switch (trackOf(share)) {
      final RemoteTrack track => await track.receiver?.getStats() ?? const [],
      _ => const [],
    },
  );

  @override
  void setVolume(WatchedShare share, double volume) {
    final opened = _find(share);
    if (opened == null) return;
    _volumes[opened.userId] = volume;
    if (volume > 0) _heard[opened.userId] = volume;
    for (final watch in _agreement?.watches ?? const <Watch>[]) {
      if (watch.userId != opened.userId) continue;
      watch.volume = volume;
      _receiverOf(watch)?.applyVolumes();
    }
    _show();
  }

  @override
  void chooseSize(WatchedShare share, PictureChoice choice) {
    final opened = _find(share);
    if (opened == null) return;
    _choices[opened.userId] = choice;
    for (final watch in _agreement?.watches ?? const <Watch>[]) {
      if (watch.userId != opened.userId) continue;
      watch.choice = choice;
      _receiverOf(watch)?.applySizes();
    }
    _show();
  }

  // The pictures

  /// The picture of a share, if there is one now and it is encrypted.
  VideoTrack? trackOf(WatchedShare share) {
    final watch = _find(share)?.watch;
    return watch == null ? null : _receiverOf(watch)?.trackOf(watch);
  }

  /// Keeps the last seconds of a share in memory from now on, or stops that and lets go
  /// of them at once. Nothing calls this yet: it waits for the host's switch.
  void keep(WatchedShare share, {required bool isKept}) =>
      _find(share)?.watch?.isKept = isKept;

  /// What is kept of a share now.
  KeptNow? keptOf(WatchedShare share) {
    final watch = _find(share)?.watch;
    return watch == null ? null : _receiverOf(watch)?.keptOf(watch);
  }

  /// What the shares of a channel come over while we are not in its call.
  @visibleForTesting
  ShareConnection? connectionTo(String channelId) => _alone[channelId];

  @visibleForTesting
  List<Watch> get watches => _agreement?.watches ?? const [];

  void _changed() {
    onKeysChanged?.call();
    _lookAtEnds();
    // One that is kept from now on must not rest any more when the connections look.
    _opened.forEach(_lookAtPlaces);
    _connections();
    _show();
  }

  void _lookAtEnds() {
    for (final one in _opened) {
      switch (one.watch?.end) {
        case WatchEnd.takenOut:
          _takenOutOf.add(one.watch!.groupId);
        case WatchEnd.over:
          one.closing ??= Timer(_overFor, () {
            _opened.remove(one);
            one.stopTimers();
            _show();
          });
        default:
      }
    }
  }

  ShareReceiver? _receiverOf(Watch watch) =>
      _call?.channelId == watch.channelId && _call?.receiver != null
      ? _call!.receiver
      : _alone[watch.channelId];

  /// Has each share come in over the right connection, and closes those without one.
  void _connections() {
    final watches = _agreement?.watches ?? const <Watch>[];
    final call = _call;
    final receiver = call?.receiver;
    final waiting = _waiting;
    final saving = _allowance.isLighter ? {..._canWait} : const <Watch>{};
    for (final watch in watches) {
      watch.mustSave = saving.contains(watch);
      final sharer = watch.sharer;
      // By the members of the call, and never by what the server says.
      watch.isHeardInCall =
          sharer != null &&
          call != null &&
          call.deviceKeys[sharer.identity] == sharer.deviceKey;
    }
    receiver?.update([
      for (final watch in watches)
        if (watch.channelId == call!.channelId && !waiting.contains(watch))
          watch,
    ]);
    final outside = <String, List<Watch>>{};
    for (final watch in watches) {
      // The server lets in only those who are in the group.
      if (watch.group == null) continue;
      if (receiver != null && watch.channelId == call!.channelId) continue;
      (outside[watch.channelId] ??= []).add(watch);
    }
    for (final channelId in _alone.keys.toList()) {
      if (outside.containsKey(channelId)) continue;
      unawaited(_alone.remove(channelId)!.close());
    }
    final server = _server;
    for (final MapEntry(key: channelId, value: watches) in outside.entries) {
      _alone[channelId] ??= _connect(
        channelId,
        () => server!.askToWatch(channelId),
        _show,
      );
      _alone[channelId]!.update([
        for (final watch in watches)
          if (!waiting.contains(watch)) watch,
      ]);
    }
  }

  // What the app shows

  void _show() {
    _followOwnDot();
    final server = _server;
    _opened.forEach(_lookAtPlaces);
    _lookAtPictures();
    if (server == null) {
      state.value = const WatchState();
      return;
    }
    final shared = _agreement?.shared;
    final waiting = _waiting;
    ShareDevice? describe(WatchDevice? device) =>
        device == null ? null : _describe(server, shared!.channelId, device);
    state.value = WatchState(
      own: shared == null
          ? null
          : OwnShareState(
              channelId: shared.channelId,
              streamId: shared.streamId,
              viewers: [
                for (final one in shared.viewers)
                  _describe(server, shared.channelId, one),
              ],
              questions: [
                for (final one in shared.questions)
                  _describe(server, shared.channelId, one),
              ],
              takingOut: {
                for (final one in shared.viewers)
                  if (shared.isTakingOut(one.userId)) one.userId,
              },
              pointer: describe(shared.pointer),
              lostPointer: describe(shared.lostPointer),
              isDotOnScreen: _isDotOnScreen,
              canPoint: {
                for (final one in shared.viewers)
                  if (shared.canPoint(one.identity)) one.identity,
              },
            ),
      watched: [
        for (final one in _opened)
          _describeShare(server, one, isPaused: waiting.contains(one.watch)),
      ],
    );
  }

  WatchedShare _describeShare(
    WatchServer server,
    _Opened one, {
    required bool isPaused,
  }) {
    final watch = one.watch;
    // The stream stays the same when its share goes on with another group.
    one.streamId ??= server
        .streamsIn(one.channelId)
        .entries
        .where((stream) => stream.value == watch?.groupId)
        .firstOrNull
        ?.key;
    final sharer = watch?.sharer;
    return WatchedShare(
      id: one.id,
      channelId: one.channelId,
      streamId: one.streamId,
      userId: one.userId,
      name: server.nameOf(one.channelId, one.userId),
      phase: one.isEnded
          ? WatchPhase.ended
          : watch?.phase ?? WatchPhase.checking,
      end: one.problem ?? watch?.end,
      sharer: sharer == null ? null : _describe(server, one.channelId, sharer),
      viewers: [
        for (final viewer in watch?.viewers ?? const <WatchDevice>[])
          _describe(server, one.channelId, viewer),
      ],
      hasPicture: watch != null && _receiverOf(watch)?.trackOf(watch) != null,
      hasSound: watch != null && (_receiverOf(watch)?.hasSound(watch) ?? false),
      volume: _volumes[one.userId] ?? 1,
      volumeBefore: _heard[one.userId] ?? 1,
      isPaused: isPaused,
      pointer: switch (watch?.pointer) {
        final pointer? => _describe(server, one.channelId, pointer),
        null => null,
      },
      turn: watch?.turn ?? PointingTurn.none,
      isPictureClosed: watch?.isPictureClosed ?? false,
      hasTwoSizes:
          watch != null && (_receiverOf(watch)?.hasTwoSizes(watch) ?? false),
      choice: _choices[one.userId] ?? PictureChoice.automatic,
      isPausedBySharer:
          watch != null && (_receiverOf(watch)?.isPaused(watch) ?? false),
    );
  }

  ShareDevice _describe(
    WatchServer server,
    String channelId,
    WatchDevice device,
  ) {
    final call = _call;
    return ShareDevice(
      identity: device.identity,
      deviceKey: device.deviceKey,
      name: server.nameOf(channelId, device.userId),
      trust: server.trustOf(device.userId, device.deviceKey),
      isMe: device.identity == _identity,
      // Only those in the call know for sure who else is.
      isInCall: call?.channelId == channelId && call?.serverKey != null
          ? call!.deviceKeys.containsKey(device.identity)
          : server.isInCall(channelId, device.userId),
    );
  }
}

/// The same call and device, for terminals.
class _TerminalHost implements TerminalHost {
  _TerminalHost(this._shares);

  final WatchingShares _shares;

  @override
  String? get callChannelId => _shares._call?.channelId;
  @override
  Future<void> prepare() => _shares.prepare();
  @override
  Future<TerminalSocket?> connect(String groupId) async =>
      _shares._server?.connectTerminal(groupId);
  @override
  ShareDevice describe(String channelId, WatchDevice device) =>
      _shares._describe(_shares._server!, channelId, device);
  @override
  Iterable<String> sharesOf(String channelId, String userId) =>
      _shares._server?.terminalsOf(channelId, userId) ?? const [];
  @override
  List<int>? get serverKey => _shares.serverKey;
  @override
  String? keyInCall(String identity) => _shares.keyInCall(identity);
  @override
  CallDevice newDevice() => _shares.newDevice();
  // Nobody points at a terminal.
  @override
  String? get identity => null;
  // A terminal has no picture.
  @override
  Set<ShareFormat> get playableFormats => const {};
  @override
  void cannotPlay(ShareFormat format) {}
  @override
  void send(Map<String, Object?> message) => _shares.send(message);
  @override
  WatchTrust trustOf(String userId, String deviceKey) =>
      _shares.trustOf(userId, deviceKey);
}

/// A share that the person opened, until they close it.
class _Opened {
  _Opened(this.id, this.channelId, this.userId, this.streamId);

  final int id;
  final String channelId;
  final String userId;

  /// Null for a share that belongs to a call, and before we know.
  String? streamId;

  /// Null while our device gets ready, or if that did not work.
  Watch? watch;

  /// Why there is no [watch].
  WatchEnd? problem;

  /// Puts away the message that the share is over.
  Timer? closing;

  /// How large its picture is in each place where it is on the screen.
  final places = <Object, Size>{};

  /// Runs while it is nowhere, until it may rest.
  Timer? resting;

  void stopTimers() {
    closing?.cancel();
    resting?.cancel();
  }

  bool get isEnded => problem != null || watch?.end != null;
}
