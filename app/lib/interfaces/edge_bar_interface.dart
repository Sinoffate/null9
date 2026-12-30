import 'dart:async';
import 'dart:math';

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../call/call_service.dart';
import '../cameras/camera_signs.dart';
import '../profiles/person_picture.dart';
import '../recording/recording_parts.dart';
import '../screens/call_bar.dart';
import '../screens/caller_menu.dart';
import '../screens/encryption_sign.dart';
import '../screens/watch_parts.dart' show WatchButton;
import '../screens/who_is_here.dart';
import '../theme/palette.dart';
import '../ui/edge_window.dart';
import 'app_interface.dart';
import 'interface_host.dart';
import 'scene_people.dart';

final edgeBarInterface = AppInterface(
  id: 'edge_bar',
  name: 'Edge bar',
  about: 'A slim bar at the side of the screen, above other windows.',
  picture: (_) => const _Picture(),
  build: (_, host) => EdgeBarView(host: host),
  isEdgeBar: true,
);

const _isLeftName = 'edge_bar.left';
const _isFoldedName = 'edge_bar.folded';

/// Of the row above a panel.
const _headHeight = 40.0;

/// Enough for a short message with a button.
const _messageHeight = 120.0;

/// What is open beside the bar.
sealed class _Panel {
  const _Panel();
}

class _Rooms extends _Panel {
  const _Rooms();
}

class _Chat extends _Panel {
  const _Chat();
}

/// The call with everything about it.
class _Call extends _Panel {
  const _Call();
}

class _Person extends _Panel {
  const _Person(this.id);

  final String id;
}

/// A bar as high as the screen, which makes the window wider while something is open.
class EdgeBarView extends StatefulWidget {
  const EdgeBarView({super.key, required this.host});

  final InterfaceHost host;

  static const barWidth = 104.0;
  static const foldedWidth = 52.0;
  static const panelWidth = 400.0;

  @override
  State<EdgeBarView> createState() => _EdgeBarViewState();
}

class _EdgeBarViewState extends State<EdgeBarView> {
  _Panel? _panel;

  /// How much room the notices take. They are laid out beside the bar all the time.
  double _noticeHeight = 0;

  /// Whether the notices are put away. New ones come out again.
  bool _areNoticesAway = false;

  /// Runs while a short message is on screen, such as why a share did not start.
  Timer? _message;

  EdgePlace? _placed;

  InterfaceHost get _host => widget.host;

  bool get _isLeft => _host.settings.choice<bool>(_isLeftName) ?? false;
  bool get _isFolded => _host.settings.choice<bool>(_isFoldedName) ?? false;

  bool get _hasNotice => _noticeHeight > 0;

  final _places = Places();

  @override
  void dispose() {
    _message?.cancel();
    unawaited(EdgeWindow.end());
    super.dispose();
  }

  void _show(_Panel? panel) => setState(() => _panel = panel);

  void _toggle(_Panel panel) =>
      _show(_panel.runtimeType == panel.runtimeType ? null : panel);

  void _onNotices(double height) {
    if (!mounted || height == _noticeHeight) return;
    setState(() {
      if (height > _noticeHeight) _areNoticesAway = false;
      _noticeHeight = height;
    });
  }

  void _onMessage() {
    _message?.cancel();
    setState(() => _message = Timer(const Duration(seconds: 6), _endMessage));
  }

  void _endMessage() => setState(() => _message = null);

  void _closePanel() {
    if (_host.board != null) _host.toggleSoundboard?.call();
    _message?.cancel();
    setState(() {
      _panel = null;
      _message = null;
      _areNoticesAway = true;
    });
  }

  /// Tells the window once this frame is done.
  void _place(EdgePlace wanted) {
    if (wanted == _placed) return;
    _placed = wanted;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final isPlaced = await EdgeWindow.place(wanted);
      if (isPlaced || !mounted) return;
      _host.giveUp(
        'This desktop does not let apps place their windows, so there is no '
        'edge bar. Under Wayland that is always so.',
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    // Such as the question before moving to another call, or what to share.
    final isCovered = !(ModalRoute.isCurrentOf(context) ?? true);
    final hasPanel = _panel != null || _host.board != null || isCovered;
    final isOpen =
        hasPanel || _message != null || _hasNotice && !_areNoticesAway;
    final bar = _isFolded ? EdgeBarView.foldedWidth : EdgeBarView.barWidth;
    // What comes by itself covers no more of a game than it needs.
    final height = isOpen && !hasPanel
        ? _headHeight + _noticeHeight + (_message == null ? 14 : _messageHeight)
        : null;
    _place((
      isLeft: _isLeft,
      width: isOpen ? bar + EdgeBarView.panelWidth : bar,
      takesKeys: hasPanel,
      barWidth: bar,
      panelHeight: height,
    ));
    return Material(
      color: palette.main,
      child: LayoutBuilder(
        builder: (context, box) {
          // Beyond the edge of the window while it is closed.
          final panel = Positioned(
            top: 0,
            height: min(height ?? box.maxHeight, box.maxHeight),
            left: _isLeft ? bar : null,
            right: _isLeft ? null : bar,
            width: max(EdgeBarView.panelWidth, box.maxWidth - bar),
            child: ExcludeFocus(
              excluding: !isOpen,
              child: ExcludeSemantics(
                excluding: !isOpen,
                child: _Messages(
                  onMessage: _onMessage,
                  child: Scaffold(
                    backgroundColor: palette.main,
                    body: LayoutBuilder(
                      builder: (context, box) =>
                          _beside(palette, box.maxHeight, hasPanel: hasPanel),
                    ),
                  ),
                ),
              ),
            ),
          );
          return Stack(
            children: [
              panel,
              Positioned(
                top: 0,
                bottom: 0,
                left: _isLeft ? 0 : null,
                right: _isLeft ? null : 0,
                width: bar,
                child: ColoredBox(color: palette.bar, child: _strip(context)),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _beside(Palette palette, double height, {required bool hasPanel}) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: _headHeight,
            child: ColoredBox(
              color: palette.bar,
              child: Row(
                children: [
                  Expanded(child: _host.bar),
                  _SmallButton(
                    icon: Icons.close,
                    label: 'Close the panel',
                    onTap: _closePanel,
                  ),
                ],
              ),
            ),
          ),
          // Several notices can be higher than the window, or than the panel leaves room for.
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: max(0, (height - _headHeight) * (hasPanel ? 0.6 : 1)),
            ),
            child: SingleChildScrollView(
              child: _Measured(onHeight: _onNotices, child: _host.notices),
            ),
          ),
          if (_host.board case final board?)
            Flexible(
              child: Padding(padding: const EdgeInsets.all(8), child: board),
            ),
          Expanded(
            child: switch (_panel) {
              null => const SizedBox(),
              _Rooms() => ColoredBox(
                color: palette.list,
                child: _host.channels(
                  onSelected: _choose,
                  hasRoomBeside: false,
                ),
              ),
              _Chat() => _chat(palette),
              _Call() => ColoredBox(
                color: palette.bar,
                child: SingleChildScrollView(
                  // The bar beside it has the buttons.
                  child: _host.callBar(hasButtons: false),
                ),
              ),
              _Person(:final id) => _person(id),
            },
          ),
        ],
      );

  void _choose(Channel channel) {
    if (_host.session.canJoin(channel)) {
      unawaited(_host.join(channel));
      return;
    }
    _host.open(channel);
    if (channel.kind == ChannelKind.text) _show(const _Chat());
  }

  Widget _chat(Palette palette) {
    final channel = _host.textChannel;
    if (channel == null) {
      return const Center(child: Text('There is no text channel here.'));
    }
    final unread = [
      for (final one in _host.session.server!.channels)
        if (one.unread > 0 && one.id != channel.id) one,
    ];
    return Column(
      children: [
        if (unread.isNotEmpty)
          SizedBox(
            height: 52,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              children: [
                for (final one in unread)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: OutlinedButton(
                      onPressed: () => _host.open(one),
                      child: Text('${one.name}, ${one.unread} new'),
                    ),
                  ),
              ],
            ),
          ),
        Expanded(child: _host.channelPart(channel)),
      ],
    );
  }

  /// Someone in the call, in the same words as on the page of the call.
  Widget _person(String id) {
    final session = _host.session;
    final channel = session.callChannel;
    return ListenableBuilder(
      listenable: _changes,
      builder: (context, _) {
        final caller = channel == null
            ? null
            : sceneCallers(
                _host,
                channel,
              ).where((one) => one.id == id).firstOrNull;
        if (channel == null || caller == null) {
          return const Center(child: Text('They are no longer in the call.'));
        }
        final entries = [
          for (final device in caller.devices) ...device.deviceEntries(context),
        ];
        return SingleChildScrollView(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 12,
            children: [
              CallerMenu.withButton(
                session: session,
                userId: id,
                channel: channel,
                volumes: _host.volumes,
                before: entries,
                builder: (menu) => Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 12,
                  children: [
                    PersonPicture(
                      id: id,
                      name: caller.name,
                      size: 48,
                      opensProfile: true,
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final device in caller.devices)
                            ...device.words(context),
                          // Until their device is there.
                          if (caller.devices.isEmpty)
                            Text(caller.inWords)
                          else if (caller.isRecording &&
                              !caller.devices.any((one) => one.isRecording))
                            RecordingMark(
                              colour: context.palette.danger,
                              fontSize: 14,
                            ),
                        ],
                      ),
                    ),
                    menu,
                  ],
                ),
              ),
              WatchButton(session: session, channelId: channel.id, userId: id),
              PersonVolume(
                key: ValueKey(id),
                volumes: _host.volumes,
                userId: id,
                name: caller.name,
              ),
            ],
          ),
        );
      },
    );
  }

  /// What changes about a call without the session.
  late Listenable _changes = _listen();

  Listenable _listen() {
    final session = _host.session;
    return Listenable.merge([
      session.talking,
      session.codeChecks,
      session.voice,
      session.calls.state,
      session.calls.streaming.state,
      session.calls.viewerVoice.state,
      session.calls.watching.state,
      _host.recordings,
      _host.priority,
    ]);
  }

  @override
  void didUpdateWidget(EdgeBarView old) {
    super.didUpdateWidget(old);
    _changes = _listen();
  }

  /// The bar itself. It listens to the call, which changes without the session.
  Widget _strip(BuildContext context) {
    return ListenableBuilder(
      listenable: _changes,
      builder: (context, _) => LayoutBuilder(
        builder: (context, box) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Column(
            children: [
              if (!_isFolded) _rooms(context) else _foldButton(context),
              Expanded(child: _people(context)),
              ConstrainedBox(
                constraints: BoxConstraints(
                  // Leaves room for the channel and for two people, or three where some have
                  // a warning.
                  maxHeight: max(
                    box.maxHeight - 90 - 58 * _leastPlaces,
                    box.maxHeight * 0.6,
                  ),
                ),
                child: SingleChildScrollView(
                  reverse: true,
                  child: _controls(context, isLow: box.maxHeight < 720),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  int get _leastPlaces {
    final channel = _host.session.callChannel;
    if (channel == null) return 2;
    final warnings = sceneCallers(_host, channel).where((one) => one.mustShow);
    return (warnings.length + 1).clamp(2, 3);
  }

  Widget _rooms(BuildContext context) {
    final palette = context.palette;
    final name = _host.session.callChannel?.name ?? 'Channels';
    return _BarButton(
      label: _host.session.callChannel == null
          ? 'Channels'
          : 'In $name. Channels',
      isOpen: _panel is _Rooms,
      onTap: () => _toggle(const _Rooms()),
      child: Column(
        children: [
          Icon(Icons.volume_up_outlined, size: 20, color: palette.listText),
          Text(
            name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 14,
              height: 1.15,
              fontWeight: FontWeight.bold,
              color: palette.listText,
            ),
          ),
        ],
      ),
    );
  }

  Widget _people(BuildContext context) {
    final session = _host.session;
    final channel = session.callChannel;
    if (channel == null) return const SizedBox();
    final all = [
      for (final one in sceneCallers(_host, channel))
        // Folded, only who has something to hear or to know.
        if (!one.isMe && (!_isFolded || one.isTalking || one.mustShow)) one,
    ];
    final palette = context.palette;
    return LayoutBuilder(
      builder: (context, box) {
        const each = 58.0;
        final room = (box.maxHeight / each).floor();
        final shown = _places.pick(
          all,
          all.length > room && room > 1 ? room - 1 : max(0, room),
        );
        final hidden = all.length - shown.length;
        // The places can be fewer than the people with a warning.
        final hidesWarning =
            all.where((one) => one.mustShow).length >
            shown.where((one) => one.mustShow).length;
        return ClipRect(
          child: OverflowBox(
            alignment: Alignment.topCenter,
            maxHeight: double.infinity,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final one in shown)
                  SizedBox(
                    height: each,
                    child: _Face(
                      caller: one,
                      isOpen: switch (_panel) {
                        _Person(:final id) => id == one.id,
                        _ => false,
                      },
                      onTap: () => switch (_panel) {
                        _Person(:final id) when id == one.id => _show(null),
                        _ => _show(_Person(one.id)),
                      },
                    ),
                  ),
                if (hidden > 0 && room > 1)
                  SizedBox(
                    height: each,
                    child: TextButton(
                      onPressed: () => _show(const _Rooms()),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '+$hidden',
                            semanticsLabel: hidesWarning
                                ? 'And $hidden more people, some with a warning'
                                : 'And $hidden more people',
                            style: TextStyle(
                              fontWeight: hidesWarning ? FontWeight.bold : null,
                              color: hidesWarning
                                  ? palette.listDanger
                                  : palette.listText,
                            ),
                          ),
                          if (all.any(
                            (one) => one.isTalking && !shown.contains(one),
                          ))
                            Icon(
                              Icons.graphic_eq,
                              size: 16,
                              color: palette.listAccent,
                              semanticLabel: 'One of them talks',
                            ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _foldButton(BuildContext context) => _SmallButton(
    icon: _isLeft != _isFolded
        ? Icons.keyboard_double_arrow_left
        : Icons.keyboard_double_arrow_right,
    label: _isFolded ? 'Unfold the bar' : 'Fold the bar',
    onTap: () {
      _host.settings.setChoice(_isFoldedName, _isFolded ? null : true);
      _show(null);
    },
  );

  /// What stays at the bottom. Of the signs, a folded bar shows only the icon. On a low screen
  /// the buttons are icons too, so that the warnings have room for their words.
  Widget _controls(BuildContext context, {required bool isLow}) {
    final palette = context.palette;
    final session = _host.session;
    final InterfaceHost(:recordings) = _host;
    final state = session.calls.state.value;
    final isIn = session.callChannel != null;
    void openCall() => _toggle(const _Call());
    final hasIcons = _isFolded || isLow;
    Widget sign(Widget child, {bool isIcon = false}) => _isFolded || isIcon
        ? _OnlyIcon(child: child)
        : Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: child,
          );
    final news = [
      for (final channel in session.server?.channels ?? const <Channel>[])
        channel.unread,
    ].fold(0, (all, one) => all + one);
    return Column(
      spacing: 4,
      children: [
        if (_hasNotice && _areNoticesAway)
          _SmallButton(
            icon: Icons.warning_amber_rounded,
            label: 'Show the notice',
            colour: palette.listDanger,
            onTap: () => setState(() => _areNoticesAway = false),
          ),
        if (!_isFolded) ...[
          _BarButton(
            label: news == 0 ? 'Messages' : 'Messages, $news new',
            isOpen: _panel is _Chat,
            onTap: () => _toggle(const _Chat()),
            child: Badge(
              isLabelVisible: news > 0,
              label: Text(news > 99 ? '99+' : '$news'),
              backgroundColor: palette.listAccent,
              textColor: palette.bar,
              child: Icon(
                Icons.chat_bubble_outline,
                size: 22,
                color: palette.listText,
              ),
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _SmallButton(
                icon: Icons.swap_horiz,
                label: 'Move the bar to the other side',
                onTap: () => _host.settings.setChoice(
                  _isLeftName,
                  _isLeft ? null : true,
                ),
              ),
              _foldButton(context),
            ],
          ),
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: palette.listText,
              padding: const EdgeInsets.symmetric(horizontal: 4),
              minimumSize: const Size(EdgeBarView.barWidth - 8, 36),
              textStyle: const TextStyle(
                fontFamily: Palette.textFont,
                fontSize: 14,
              ),
            ),
            onPressed: () => _host.settings.interface = null,
            child: const Text('Normal view', textAlign: TextAlign.center),
          ),
        ] else
          _SmallButton(
            icon: Icons.web_asset,
            label: 'Normal view',
            onTap: () => _host.settings.interface = null,
          ),
        if (isIn) ...[
          if (recordings.own != null || recordings.names.isNotEmpty)
            sign(
              InkWell(
                onTap: openCall,
                child: RecordingMark(
                  colour: palette.listDanger,
                  names: _isFolded ? const [] : recordings.names,
                ),
              ),
            ),
          sign(EncryptionSign(state: state, onTap: openCall)),
          sign(CameraProblems(session: session)),
          sign(WhoSign(checks: session.codeChecks)),
          if (state.phase == CallPhase.inCall)
            _microphone(palette, (child) => sign(child, isIcon: hasIcons)),
          if (session.isCameraOn)
            sign(SeenSign(session: session), isIcon: hasIcons),
          for (final control in callControls(
            _host.call,
            session,
            session.callChannel!,
            // A folded bar has only what must be in reach.
            hasShare: !_isFolded,
            hasCamera: !_isFolded || session.isCameraOn,
          ))
            Padding(
              padding: EdgeInsets.symmetric(horizontal: _isFolded ? 4 : 8),
              child: SizedBox(
                width: double.infinity,
                child: CallButton(control, isIconOnly: hasIcons),
              ),
            ),
        ] else if (!_isFolded)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(
              'Not in a call',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: palette.listMuted),
            ),
          ),
        if (!isIn && _hasOtherSound)
          _SmallButton(
            icon: Icons.podcasts,
            label: 'Your stream',
            onTap: openCall,
          ),
      ],
    );
  }

  /// Whether others hear this person, in the same words as in the normal view.
  Widget _microphone(Palette palette, Widget Function(Widget child) sign) {
    final session = _host.session;
    if (!_host.call.maySpeak) {
      final reason = session.muteReason(session.callChannel!);
      return Tooltip(
        message: reason,
        excludeFromSemantics: true,
        child: sign(_MutedByOther(reason: reason)),
      );
    }
    final now = MicrophoneSign(
      voice: session.voice,
      state: session.calls.state.value,
      isCallOpen: false,
    );
    return Tooltip(
      message: now.words,
      excludeFromSemantics: true,
      child: sign(now),
    );
  }

  /// Whether something runs without a call that the normal view has a panel for.
  bool get _hasOtherSound {
    final calls = _host.session.calls;
    return calls.streaming.state.value.isOn ||
        calls.viewerVoice.state.value.isOn ||
        calls.watching.state.value.watched.isNotEmpty;
  }
}

class _BarButton extends StatelessWidget {
  const _BarButton({
    required this.label,
    required this.isOpen,
    required this.onTap,
    required this.child,
  });

  final String label;
  final bool isOpen;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Tooltip(
        message: label,
        excludeFromSemantics: true,
        child: Semantics(
          button: true,
          expanded: isOpen,
          label: label,
          excludeSemantics: true,
          onTap: onTap,
          child: Material(
            color: isOpen ? palette.selection : palette.list,
            borderRadius: palette.corners,
            child: InkWell(
              borderRadius: palette.corners,
              onTap: onTap,
              child: Container(
                width: double.infinity,
                constraints: const BoxConstraints(minHeight: 44),
                padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
                alignment: Alignment.center,
                // As high as what is in it.
                child: Center(heightFactor: 1, child: child),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SmallButton extends StatelessWidget {
  const _SmallButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.colour,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color? colour;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: label,
    iconSize: 20,
    constraints: const BoxConstraints(minWidth: 40, minHeight: 36),
    padding: EdgeInsets.zero,
    color: colour ?? context.palette.listText,
    onPressed: onTap,
    icon: Icon(icon),
  );
}

/// Someone in the call. Whoever talks has a ring and a wave.
class _Face extends StatelessWidget {
  const _Face({
    required this.caller,
    required this.isOpen,
    required this.onTap,
  });

  final SceneCaller caller;
  final bool isOpen;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Tooltip(
      message: caller.inWords,
      excludeFromSemantics: true,
      child: Semantics(
        button: true,
        expanded: isOpen,
        label: caller.inWords,
        excludeSemantics: true,
        onTap: onTap,
        child: InkWell(
          onTap: onTap,
          child: Center(
            child: SizedBox(
              width: 52,
              height: 58,
              child: Stack(
                alignment: Alignment.topCenter,
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        width: 3,
                        color: caller.isTalking
                            ? palette.listAccent
                            : isOpen
                            ? palette.listText
                            : Colors.transparent,
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(2),
                      child: PersonPicture(
                        id: caller.id,
                        name: caller.name,
                        size: 38,
                        takesFocus: false,
                      ),
                    ),
                  ),
                  if (caller.isTalking)
                    Positioned(
                      right: 0,
                      top: 0,
                      child: TalkingSign(
                        colour: palette.listAccent,
                        ink: palette.bar,
                        size: 20,
                      ),
                    ),
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: CallerSigns(caller),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Says that it takes someone else to unmute this person.
class _MutedByOther extends StatelessWidget {
  const _MutedByOther({required this.reason});

  final String reason;

  @override
  Widget build(BuildContext context) {
    final colour = context.palette.listDanger;
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        Icon(Icons.mic_off_outlined, size: 16, color: colour),
        Flexible(
          child: Text(reason, style: TextStyle(fontSize: 14, color: colour)),
        ),
      ],
    );
  }
}

/// The start of a sign, which is its icon. The words stay for screen readers.
class _OnlyIcon extends StatelessWidget {
  const _OnlyIcon({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 20,
    child: ClipRect(
      child: OverflowBox(
        fit: OverflowBoxFit.deferToChild,
        alignment: Alignment.centerLeft,
        minWidth: 0,
        maxWidth: 300,
        child: child,
      ),
    ),
  );
}

/// Says how high [child] is, whenever that changes.
class _Measured extends SingleChildRenderObjectWidget {
  const _Measured({required this.onHeight, required super.child});

  final ValueChanged<double> onHeight;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderMeasured()..onHeight = onHeight;

  @override
  void updateRenderObject(BuildContext context, _RenderMeasured box) =>
      box.onHeight = onHeight;
}

class _RenderMeasured extends RenderProxyBox {
  late ValueChanged<double> onHeight;
  double? _told;

  @override
  void performLayout() {
    super.performLayout();
    if (_told == size.height) return;
    final height = _told = size.height;
    WidgetsBinding.instance.addPostFrameCallback((_) => onHeight(height));
  }
}

/// Says when a short message comes, so that the bar makes room for it.
class _Messages extends ScaffoldMessenger {
  const _Messages({required this.onMessage, required super.child});

  final VoidCallback onMessage;

  @override
  ScaffoldMessengerState createState() => _MessagesState();
}

class _MessagesState extends ScaffoldMessengerState {
  @override
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason> showSnackBar(
    SnackBar snackBar, {
    AnimationStyle? snackBarAnimationStyle,
  }) {
    (widget as _Messages).onMessage();
    return super.showSnackBar(
      snackBar,
      snackBarAnimationStyle: snackBarAnimationStyle,
    );
  }
}

/// A screen with a bar at its right.
class _Picture extends StatelessWidget {
  const _Picture();

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    Widget block(Color colour, double height) => Container(
      width: 20,
      height: height,
      decoration: BoxDecoration(
        color: colour,
        borderRadius: BorderRadius.circular(5),
      ),
    );
    return ColoredBox(
      color: palette.selection,
      child: Align(
        alignment: Alignment.centerRight,
        child: Container(
          width: 32,
          color: palette.bar,
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            spacing: 5,
            children: [
              block(palette.listMuted, 20),
              block(palette.listAccent, 20),
              const Spacer(),
              block(palette.selection, 10),
              block(palette.leave, 10),
            ],
          ),
        ),
      ),
    );
  }
}
