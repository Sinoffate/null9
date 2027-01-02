import 'dart:async';

import 'package:flutter/foundation.dart';

import '../call/keys/terminals.dart';
import '../call/watch_agreement.dart';
import '../call/watching.dart' show ShareDevice;
import 'own_terminal.dart';
import 'terminal_part.dart';
import 'terminal_sender.dart';
import 'terminal_socket.dart';
import 'watched_terminal.dart';

/// What terminals need from the rest of the app. [WatchHost.sharesOf] gives the groups of
/// terminals here.
abstract interface class TerminalHost implements WatchHost {
  /// The channel of the call that we are in.
  String? get callChannelId;

  /// Gets our own device ready. This comes before every group.
  Future<void> prepare();
  Future<TerminalSocket?> connect(String groupId);

  /// Someone who has the keys of a terminal in [channelId], for the person to see.
  ShareDevice describe(String channelId, WatchDevice device);
}

/// Someone's terminal that the person opened, until they close it.
class OpenTerminal {
  OpenTerminal._(this.channelId, this.userId, this.terminal);

  final String channelId;
  final String userId;

  /// What it shows. It stays the same when the person tries again.
  final WatchedTerminal terminal;

  /// Our own device could not get ready.
  bool get hasFailed => _hasFailed;
  bool _hasFailed = false;

  bool get isEnded =>
      _hasFailed ||
      terminal.isBroken ||
      terminal.watch?.phase == WatchPhase.ended;
}

/// The terminals of the call that we are in: our own, and those that we watch.
///
/// See `docs/shared-terminal.md`.
class Terminals extends ChangeNotifier {
  Terminals(
    this._host, {
    this._makeAgreement = _realAgreement,
    String? Function() program = TerminalPart.installed,
    this._start = TerminalPart.start,
    this._read = readTerminalPicture,
  }) : _program = program();

  static WatchAgreement _realAgreement(
    WatchHost host,
    void Function() onChanged,
  ) => WatchAgreement.forTerminals(host: host, onChanged: onChanged);

  final TerminalHost _host;
  final WatchAgreement Function(WatchHost host, void Function() onChanged)
  _makeAgreement;

  /// Null where the app comes without it.
  final String? _program;
  final Future<TerminalPart> Function(
    String program,
    void Function(PartAnswer answer) onAnswer,
  )
  _start;

  final TerminalPicture? Function({required List<int> bytes}) _read;

  late WatchAgreement _agreement = _makeAgreement(_host, _changed);

  /// Whether this device can have a terminal of its own. Android can only watch.
  bool get canOpen => _program != null;

  /// The one that this person has open.
  OwnTerminal? get own => _own;
  OwnTerminal? _own;

  /// Those of others.
  List<OpenTerminal> get watched => List.unmodifiable(_watched);
  final _watched = <OpenTerminal>[];

  /// Opens a terminal that only this person sees. Gives the one that is open, if there is one.
  /// Null where there can be none.
  OwnTerminal? open() {
    final program = _program;
    if (program == null) return null;
    if (_own case final own?) return own;
    // Showing it needs that. If it fails, the person hears of it then.
    unawaited(_host.prepare().catchError((_) {}));
    final own = _own = OwnTerminal(
      start: (onAnswer) => _start(program, onAnswer),
      callChannelId: () => _host.callChannelId,
      startSharing: _share,
      makeSender: (share, askForPicture, onChanged) => TerminalSender(
        share: share,
        connect: _host.connect,
        askForPicture: askForPicture,
        onChanged: onChanged,
      ),
      read: _read,
    )..addListener(notifyListeners);
    notifyListeners();
    return own;
  }

  SharedWatch? _share() {
    final channelId = _host.callChannelId;
    return channelId == null ? null : _agreement.share(channelId);
  }

  /// Ends the shell, and shows nobody anything any more.
  void closeOwn() {
    final own = _own;
    if (own == null) return;
    _own = null;
    own.close();
    notifyListeners();
  }

  /// Puts a new terminal in place of one that has ended.
  void openAnew() {
    final own = _own;
    // Its window is closing, and a new shell would have none.
    if (own == null) return;
    _own = null;
    own.close();
    open();
  }

  /// Everyone who can see our terminal.
  List<ShareDevice> get ownViewers =>
      _describe(_own?.share?.channelId, _own?.share?.viewers);

  /// Devices with a warning. They stay out until the person lets them in.
  List<ShareDevice> get ownQuestions =>
      _describe(_own?.share?.channelId, _own?.share?.questions);

  /// Everyone who can see the terminal of someone else.
  List<ShareDevice> viewersOf(OpenTerminal opened) =>
      _describe(opened.channelId, opened.terminal.watch?.viewers);

  /// The device that shows it. Null before that is known.
  ShareDevice? sharerOf(OpenTerminal opened) =>
      _describe(opened.channelId, [?opened.terminal.watch?.sharer]).firstOrNull;

  List<ShareDevice> _describe(String? channelId, List<WatchDevice>? devices) =>
      [
        for (final device in devices ?? const <WatchDevice>[])
          _host.describe(channelId!, device),
      ];

  bool isTakingOut(String userId) => _own?.share?.isTakingOut(userId) ?? false;

  /// Keeps someone out of our terminal for as long as it is shared.
  void takeOut(String userId) => _own?.share?.takeOut(userId);

  /// Answers one of [ownQuestions].
  void answer(ShareDevice device, {required bool mayWatch}) {
    final share = _own?.share;
    final asked = share?.questions
        .where(
          (one) =>
              one.identity == device.identity &&
              one.deviceKey == device.deviceKey,
        )
        .firstOrNull;
    if (asked != null) share!.answer(asked, mayWatch: mayWatch);
  }

  /// Whether someone in our call shows a terminal that this device does not watch yet.
  bool canWatch(String channelId, String userId) =>
      channelId == _host.callChannelId &&
      _host.sharesOf(channelId, userId).isNotEmpty &&
      _find(channelId, userId) == null;

  /// The one of someone that this person watches. Null once it ended.
  OpenTerminal? find(String channelId, String userId) =>
      _find(channelId, userId);

  OpenTerminal? _find(String channelId, String userId) => _watched
      .where(
        (one) =>
            !one.isEnded && one.channelId == channelId && one.userId == userId,
      )
      .firstOrNull;

  /// Opens what someone shows in our call.
  void watch(String channelId, String userId) {
    if (_find(channelId, userId) != null) return;
    // One that ended makes room for the next.
    _watched.removeWhere(
      (one) => one.channelId == channelId && one.userId == userId,
    );
    final opened = OpenTerminal._(
      channelId,
      userId,
      WatchedTerminal(_host.connect),
    );
    _watched.add(opened);
    unawaited(_open(opened));
    notifyListeners();
  }

  Future<void> _open(OpenTerminal opened) async {
    try {
      await _host.prepare();
    } catch (_) {
      // No connection, or no key for this device. Trying again does all of it anew.
      opened._hasFailed = true;
      return notifyListeners();
    }
    if (!_watched.contains(opened)) return;
    final groupId = _host.sharesOf(opened.channelId, opened.userId).firstOrNull;
    final watch = groupId == null
        ? null
        : _agreement.watch(
            channelId: opened.channelId,
            userId: opened.userId,
            groupId: groupId,
          );
    if (watch == null) {
      opened._hasFailed = true;
    } else {
      opened.terminal.use(watch);
    }
    notifyListeners();
  }

  /// Stops watching, or puts away the message about how it ended.
  void close(OpenTerminal opened) {
    if (!_watched.remove(opened)) return;
    opened.terminal.close();
    opened.terminal.watch?.stop();
    notifyListeners();
  }

  // What the call and the server do

  /// Someone came into the group of the call or left it, or we did.
  void callChanged() {
    final channelId = _host.callChannelId;
    _own?.callChanged();
    // The server says so too, but it may be out of reach.
    final share = _agreement.shared;
    if (share != null && share.channelId != channelId) share.stop();
    for (final watch in _agreement.watches) {
      if (watch.channelId != channelId) watch.stop();
    }
    _agreement.callChanged();
  }

  void sharesChanged() {
    _agreement.sharesChanged();
    notifyListeners();
  }

  void receive(Map<String, Object?> message) => _agreement.receive(message);
  void reconnected() => _agreement.reconnected();

  /// The person signed out, or is at another server now. The terminal itself is theirs, but it
  /// must not outlive the session that it was opened in.
  void reset() {
    closeOwn();
    for (final one in [..._watched]) {
      close(one);
    }
    _agreement.close();
    _agreement = _makeAgreement(_host, _changed);
  }

  /// Runs before the server hears of a change.
  void _changed() {
    _own?.shareChanged();
    for (final one in [..._watched]) {
      one.terminal.watchChanged();
    }
    notifyListeners();
  }
}
