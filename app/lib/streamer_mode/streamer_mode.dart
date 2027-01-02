import 'package:flutter/widgets.dart';

import '../call/call_service.dart';
import '../state/settings.dart';

/// When streamer mode is on.
enum StreamerModeUse {
  /// While this device shares or streams through Null9.
  whileSharing,

  /// For streaming with another program, which Null9 does not notice.
  always,
  never,
}

/// What may show about someone who knocks on the call.
enum KnockTelling {
  everything,

  /// That someone knocks, but not who or where. Only the page of the call says that.
  nameless,
  nothing,
}

/// Keeps private things off the screen while others may see it. It never hides a warning:
/// not about encryption, recording or the microphone.
class StreamerMode extends ChangeNotifier {
  StreamerMode(this._settings, this._calls, {required this._addressOf}) {
    _settings.addListener(_update);
    _calls.state.addListener(_update);
    _calls.streaming.state.addListener(_update);
    _isOn = _find();
    _now = _whatNow();
  }

  final Settings _settings;
  final CallService _calls;

  /// The server that the person is signed in to, or null.
  final String? Function() _addressOf;

  late bool _isOn;
  late ({bool hides, bool holds, KnockTelling knocks}) _now;

  static const _use = 'streamer.use';
  static const _details = 'streamer.hides_details';
  static const _notices = 'streamer.holds_notices';
  static const _live = 'streamer.tells_live';

  static StreamerModeUse useIn(Settings settings) =>
      StreamerModeUse.values.asNameMap()[settings.choice<String>(_use)] ??
      StreamerModeUse.whileSharing;
  static void setUse(Settings settings, StreamerModeUse use) => settings
      .setChoice(_use, use == StreamerModeUse.whileSharing ? null : use.name);

  static bool wantsHiding(Settings settings) =>
      settings.choice<bool>(_details) ?? true;
  static void setHiding(Settings settings, {required bool isOn}) =>
      settings.setChoice(_details, isOn ? null : false);

  static bool wantsHolding(Settings settings) =>
      settings.choice<bool>(_notices) ?? true;
  static void setHolding(Settings settings, {required bool isOn}) =>
      settings.setChoice(_notices, isOn ? null : false);

  /// Whether the person still hears of knocks and of people going live. The key is older than
  /// knocks.
  static bool tellsNews(Settings settings) =>
      settings.choice<bool>(_live) ?? false;
  static void setTellingNews(Settings settings, {required bool isOn}) =>
      settings.setChoice(_live, isOn ? true : null);

  bool get isOn => _isOn;

  /// Whether nothing may say now that someone went live. When it may, it names nobody
  /// while this is on.
  bool get holdsLive => _isOn && !tellsNews(_settings);

  /// Whether addresses, invites and codes stay hidden now.
  bool get hidesDetails => _isOn && wantsHiding(_settings);

  /// Whether nothing that another person wrote or did may pop up now.
  bool get holdsBack => _isOn && wantsHolding(_settings);

  /// What may show about knocks now. It names nobody while this is on.
  KnockTelling get knocks => !_isOn
      ? KnockTelling.everything
      : tellsNews(_settings)
      ? KnockTelling.nameless
      : KnockTelling.nothing;

  ({bool hides, bool holds, KnockTelling knocks}) _whatNow() =>
      (hides: hidesDetails, holds: holdsBack, knocks: knocks);

  /// Also before anyone watches, because the first one may join at any moment.
  bool get isSharing =>
      _calls.streaming.state.value.isOn ||
      _calls.state.value.shares.any((share) => share.isMine);

  bool _find() => switch (useIn(_settings)) {
    StreamerModeUse.whileSharing => isSharing,
    StreamerModeUse.always => true,
    StreamerModeUse.never => false,
  };

  /// The state of a call changes many times a second, and few of those matter here.
  void _update() {
    final wasOn = _isOn;
    _isOn = _find();
    final now = _whatNow();
    if (_isOn == wasOn && now == _now) return;
    _now = now;
    notifyListeners();
  }

  /// [text] that someone wrote, as others may see it now.
  String safeText(String text) => hidesDetails ? withoutInvites(text) : text;

  /// [text] from a message, without invites and the address of this server.
  String withoutInvites(String text) {
    final hidden = text.replaceAll(_invite, '(invite hidden)');
    final address = _addressOf();
    if (address == null) return hidden;
    return hidden.replaceAll(
      RegExp(
        '(?<![a-z0-9.-])(?:https?://)?${RegExp.escape(address)}(?![a-z0-9-])',
        caseSensitive: false,
      ),
      '(address hidden)',
    );
  }

  /// A server's address and a code, as in `Invitation`, or the link of one or of a guest pass.
  /// An address with any other path is an ordinary link.
  static final _invite = RegExp(
    r'(?<![\w./:-])(?:(?:https?|null9)://)?'
    r'(?:\[[0-9a-f:]+\]|localhost|[a-z0-9-]+(?:\.[a-z0-9-]+)+)'
    r'(?::\d+)?(?:/|/invite|/guest)?#[^\s<>()\[\]*`"]+',
    caseSensitive: false,
  );

  @override
  void dispose() {
    _settings.removeListener(_update);
    _calls.state.removeListener(_update);
    _calls.streaming.state.removeListener(_update);
    super.dispose();
  }
}

/// Hands streamer mode to everything below it, also to dialogs.
class StreamerScope extends InheritedNotifier<StreamerMode> {
  const StreamerScope({
    super.key,
    required StreamerMode mode,
    required super.child,
  }) : super(notifier: mode);

  static StreamerMode? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<StreamerScope>()?.notifier;

  /// Whether to hide private details now. This builds [context] again when that changes.
  static bool hidesDetails(BuildContext context) =>
      maybeOf(context)?.hidesDetails ?? false;

  /// [text] that someone wrote, as it may be on screen now.
  static String safeText(BuildContext context, String text) =>
      maybeOf(context)?.safeText(text) ?? text;
}
