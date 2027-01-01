import 'dart:async';
import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../call/call_service.dart';
import '../cameras/camera_choices.dart';
import '../hotkeys/hotkey_choices.dart';
import '../invites/invite_links.dart';
import '../headset/headset_buttons.dart';
import '../quick_switcher/call_spots.dart';
import '../recording/recordings.dart';
import '../screens/call_bar.dart';
import '../screens/parts.dart' show phoneWidth;
import '../sleep_timer/sleep_timer.dart';
import '../state/app_model.dart';
import '../state/call_volumes.dart';
import '../state/priority_speakers.dart';
import '../state/settings.dart';
import '../tabletop/call_table.dart';
import '../theme/palette.dart';
import '../ui/phone_sheet.dart';
import 'guest_bar.dart';
import 'guest_mark.dart';
import 'guest_screen.dart';
import 'guest_session.dart';
import 'guest_visit.dart';
import 'models.dart';
import 'other_call.dart';

/// What the pages about the call of a guest share. It lasts as long as the call.
class GuestCall {
  GuestCall(this.session, AppModel app, {required bool Function() isInFront})
    : volumes = CallVolumes(
        session.calls,
        app.settings,
        state: session.callState,
        canKeep: session.canRemember,
      ),
      sleepTimer = SleepTimer(session, app.settings, clock: app.now),
      table = CallTable(session),
      cameraChoices = CallCameraChoices(session, app.settings),
      priority = PrioritySpeakers(session, app.settings),
      recordings = Recordings(
        session,
        app.settings,
        files: app.recordingFiles,
        playSound: app.playRecordingSound,
        isInFront: isInFront,
      );

  final GuestSession session;
  final CallVolumes volumes;
  final CallCameraChoices cameraChoices;
  final PrioritySpeakers priority;
  final Recordings recordings;

  // The call panel needs both, and offers neither to a guest.
  final SleepTimer sleepTimer;
  final CallTable table;

  CallActions actions(BuildContext context, Settings settings) =>
      CallActions(context, session, settings, priority);

  void dispose() {
    volumes.dispose();
    cameraChoices.dispose();
    priority.dispose();
    recordings.dispose();
    sleepTimer.dispose();
    table.dispose();
  }
}

/// Shows the page for guests over the rest of the app, or their call in a line below it.
class GuestLayer extends StatefulWidget {
  const GuestLayer({
    super.key,
    required this.app,
    required this.settings,
    required this.links,
    required this.child,
  });

  final AppModel app;
  final Settings settings;

  /// Null opens no links.
  final InviteLinks? links;

  /// The servers of this person, or signing in.
  final Widget child;

  @override
  State<GuestLayer> createState() => _GuestLayerState();
}

class _GuestLayerState extends State<GuestLayer> with WidgetsBindingObserver {
  GuestCall? _call;
  VisitNotice? _notice;
  Timer? _afterCall;
  late final StreamSubscription<HotkeyUse>? _fromHotkeys;

  AppModel get _app => widget.app;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _app.addListener(_onApp);
    widget.links?.addListener(_onLink);
    _app.voice.calls.state.addListener(_onCallState);
    _fromHotkeys = _app.hotkeys?.presses.listen(_onHotkey);
    FocusManager.instance.addEarlyKeyEventHandler(_onKey);
    _onApp();
    WidgetsBinding.instance.addPostFrameCallback((_) => _onLink());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _app.removeListener(_onApp);
    widget.links?.removeListener(_onLink);
    _app.voice.calls.state.removeListener(_onCallState);
    unawaited(_fromHotkeys?.cancel());
    FocusManager.instance.removeEarlyKeyEventHandler(_onKey);
    _afterCall?.cancel();
    _app.headset?.guestActions = null;
    _call?.dispose();
    _home.sheet.dispose();
    super.dispose();
  }

  bool get _isInFront {
    final state = WidgetsBinding.instance.lifecycleState;
    return mounted &&
        ModalRoute.of(context)!.isCurrent &&
        (state == null || state == AppLifecycleState.resumed);
  }

  void _onApp() {
    final session = _app.visit?.session;
    if (session != _call?.session) {
      _call?.dispose();
      _call = session == null
          ? null
          : GuestCall(session, _app, isInFront: () => _isInFront);
      _app.headset?.guestActions = switch (_call) {
        final call? => _headsetActionsOf(call),
        null => null,
      };
    }
    final notice = _app.visit?.notice;
    // Once, in case the person looks at something else.
    if (notice is EndsSoon && _notice is! EndsSoon) _app.askStillThere?.call();
    _notice = notice;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    unawaited(_call?.recordings.confirmSeen());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.detached) unawaited(_leave());
    if (state != AppLifecycleState.resumed) return;
    _call?.session.tryNow();
    unawaited(_call?.recordings.confirmSeen());
  }

  /// Closing the app counts as leaving.
  @override
  Future<AppExitResponse> didRequestAppExit() async {
    await _leave();
    return AppExitResponse.exit;
  }

  Future<void> _leave() async {
    final visit = _app.visit;
    if (visit == null || visit.step != VisitStep.inCall) return;
    await visit.leave().timeout(const Duration(seconds: 2), onTimeout: () {});
  }

  /// Before the text field that has the focus, or it would take the key. Whoever is signed in
  /// has a page that does the same.
  KeyEventResult _onKey(KeyEvent event) {
    if (_app.session != null) return KeyEventResult.ignored;
    final held = HardwareKeyboard.instance.physicalKeysPressed;
    return _app.hotkeys?.pressInWindow(event, held) ?? false
        ? KeyEventResult.handled
        : KeyEventResult.ignored;
  }

  void _onHotkey(HotkeyUse use) {
    final actions = _call?.actions(context, widget.settings);
    if (actions == null) return;
    switch (use) {
      case HotkeyAction.mute:
        unawaited(actions.mute?.call());
      case HotkeyAction.deafen:
        unawaited(actions.deafen?.call());
      case HotkeyAction.leave:
        unawaited(actions.leave());
      default:
        break;
    }
  }

  HeadsetActions _headsetActionsOf(GuestCall call) => (
    mute: () => call.actions(context, widget.settings).mute,
    leave: () => call.actions(context, widget.settings).leave(),
  );

  bool get _isInCall => _app.voice.calls.state.value.phase != CallPhase.idle;

  /// Changing to another channel ends a call too, so this waits a moment.
  void _onCallState() {
    _afterCall?.cancel();
    if (!_isInCall && _waiting != null) {
      _afterCall = Timer(const Duration(seconds: 2), _open);
    }
  }

  /// The pass that waits for the end of a call.
  GuestLink? _waiting;

  void _onLink() {
    if (!mounted) return;
    final pass = widget.links?.takePass();
    if (pass == null) return;
    _waiting = pass;
    // Any page can open a link, and this one would cover the buttons of a call.
    if (!_isInCall) return _open();
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 30),
          persist: false,
          showCloseIcon: true,
          content: const Text('You opened a guest pass. It can wait.'),
          action: SnackBarAction(label: 'Look at it', onPressed: _open),
        ),
      );
  }

  void _open() {
    final pass = _waiting;
    _waiting = null;
    if (pass != null && mounted) _app.openGuestLink(pass);
  }

  final _home = HomeCall();

  Widget _bar(
    GuestVisit visit, {
    required VoidCallback? onOpen,
    required bool isTyping,
  }) => CallSpotScope(
    spots: _home.spots,
    child: CallSpot(
      child: GuestBar(
        app: _app,
        visit: visit,
        call: visit == _app.visit ? _call : null,
        settings: widget.settings,
        onOpen: onOpen,
        isTyping: isTyping,
      ),
    ),
  );

  /// The call of the guest, for a window that covers the line at the bottom.
  Widget _inWindow(BuildContext context, {required bool isTyping}) =>
      ListenableBuilder(
        listenable: _app,
        builder: (context, _) => switch (_app.visit) {
          final visit? when _call != null => _bar(
            visit,
            isTyping: isTyping,
            onOpen: () {
              Navigator.of(context).popUntil((route) => route.isFirst);
              _app.showVisit();
            },
          ),
          _ => const SizedBox.shrink(),
        },
      );

  /// A phone opens what belongs to the call in [_home] over the page.
  Widget _aboveHomeCall(Widget page) =>
      MediaQuery.sizeOf(context).width < phoneWidth
      ? PhoneSheetPlace(sheet: _home.sheet, child: page)
      : page;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _app,
    builder: (context, _) {
      final (visit, newVisit) = (_app.visit, _app.newVisit);
      final isOpen = _app.isVisitOpen;
      final keyboard = MediaQuery.viewInsetsOf(context).bottom;
      final isTyping = keyboard > 0;
      // Whatever is on the page, the call that goes on keeps its buttons and signs.
      final below = [
        if (visit != null && (!isOpen || newVisit != null && _call != null))
          _bar(
            visit,
            isTyping: isTyping,
            onOpen: newVisit == null ? _app.showVisit : null,
          ),
        if (isOpen && !(visit?.holdsCall ?? false))
          if (_home.bar case final bar?)
            ColoredBox(
              color: context.palette.main,
              child: SafeArea(
                top: false,
                child: Builder(
                  builder: (context) => bar(context, isTyping: isTyping),
                ),
              ),
            ),
        if (newVisit != null && !isOpen)
          _bar(newVisit, isTyping: isTyping, onOpen: _app.showVisit),
      ];
      final hasBar = below.isNotEmpty;
      return Padding(
        // Or the keyboard would cover what stands below.
        padding: EdgeInsets.only(bottom: hasBar ? keyboard : 0),
        child: MediaQuery.removeViewInsets(
          context: context,
          removeBottom: hasBar,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: MediaQuery.removePadding(
                  context: context,
                  removeBottom: hasBar,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      // It stays as it is meanwhile.
                      Offstage(
                        offstage: isOpen,
                        child: TickerMode(
                          enabled: !isOpen,
                          child: ExcludeFocus(
                            excluding: isOpen,
                            child: OtherCall(
                              home: _home,
                              guest: _inWindow,
                              child: widget.child,
                            ),
                          ),
                        ),
                      ),
                      if (isOpen)
                        _aboveHomeCall(
                          GuestScreen(
                            key: ObjectKey(_app.shownVisit),
                            app: _app,
                            visit: _app.shownVisit!,
                            call: newVisit == null ? _call : null,
                            settings: widget.settings,
                            sheet: _home.sheet,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              ...below,
            ],
          ),
        ),
      );
    },
  );
}

/// The words for a pass that is about to end. The person can put away those that only warn.
class PassNote extends StatelessWidget {
  const PassNote({super.key, required this.visit});

  final GuestVisit visit;

  @override
  Widget build(BuildContext context) {
    final stay = visit.stay;
    final notice = visit.notice;
    if (stay == null || notice == null) return const SizedBox.shrink();
    final (title, text, spoken, button, action) = switch (notice) {
      EndsSoon() => (
        'Your pass ends in 5 minutes',
        'At ${clockText(context, stay.expiresAt)}. Then you are out of the call.',
        'Your pass ends in 5 minutes',
        'All right',
        visit.dismissNotice,
      ),
      EndsNow(:final seconds) => (
        'Your pass ends in $seconds ${_seconds(seconds)}',
        'Say goodbye.',
        'Your pass ends in one minute',
        'All right',
        visit.dismissNotice,
      ),
      IsAlone(:final seconds) => (
        'Everyone from ${stay.serverName} has left',
        "A guest can't stay alone. The call ends for you in $seconds "
            '${_seconds(seconds)}.',
        "Everyone from ${stay.serverName} has left. A guest can't stay alone. "
            'The call ends for you in one minute.',
        'Leave now',
        () => unawaited(visit.leave()),
      ),
    };
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: palette.panel,
        borderRadius: palette.corners,
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          // Said once, and not again with each second.
          final words = Semantics(
            container: true,
            liveRegion: true,
            label: spoken,
            excludeSemantics: true,
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: title,
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  const TextSpan(text: '\n'),
                  TextSpan(
                    text: text,
                    style: TextStyle(color: palette.muted),
                  ),
                ],
              ),
              style: TextStyle(fontSize: 15, color: palette.text),
            ),
          );
          final press = OutlinedButton(onPressed: action, child: Text(button));
          return box.maxWidth < 480
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 8,
                  children: [words, press],
                )
              : Row(
                  spacing: 12,
                  children: [
                    Expanded(child: words),
                    press,
                  ],
                );
        },
      ),
    );
  }

  static String _seconds(int count) => count == 1 ? 'second' : 'seconds';
}
