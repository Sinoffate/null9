import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../call/call_service.dart';
import '../call/cameras.dart';
import '../guests/guest_mark.dart';
import '../profiles/person_picture.dart';
import '../recording/recording_parts.dart';
import '../screens/encryption_sign.dart' show CheckingRing;
import '../screens/person_in_call.dart';
import '../screens/trust_sign.dart';
import '../screens/watch_parts.dart';
import '../state/session.dart';
import '../stream_windows/stream_source.dart';
import '../theme/palette.dart';
import 'camera_preview.dart' show Plate;

/// Someone's camera, for a window of its own or the full screen.
class CameraSource implements StreamSource {
  CameraSource(this._session, this._personId, this.name)
    : changes = Listenable.merge([
        _session.calls.cameras,
        _session.calls.state,
      ]);

  final Session _session;
  final String _personId;

  @override
  Object get id => 'camera $_personId';
  @override
  final String name;
  @override
  String get title => "$name's camera";
  @override
  final Listenable changes;

  CallCamera? get _camera => _session.camerasOfCall
      .where((camera) => camera.personId == _personId)
      .firstOrNull;

  @override
  String? get waiting => switch (_camera?.sign) {
    CameraSign.checking => 'Checking encryption',
    CameraSign.problem => 'Problem with $title. Null9 does not show it',
    CameraSign.heldBack => 'Nobody sees you right now',
    CameraSign.paused => 'Paused, so that your call stays clear',
    CameraSign.reconnecting => 'Reconnecting',
    CameraSign.hidden => 'You hid this camera',
    CameraSign.notLoaded => 'Not loaded on mobile data',
    CameraSign.shown || null => null,
  };

  @override
  StreamEnd? get end {
    if (_camera != null) return null;
    return switch (_session.calls.state.value.phase) {
      CallPhase.reconnecting => null,
      CallPhase.inCall => StreamEnd('$name turned off their camera'),
      _ => const StreamEnd.now(),
    };
  }

  @override
  Widget picture() => _session.calls.cameras.pictureOf(_personId);
  @override
  bool get isPointing => false;
  @override
  List<Widget> controls({ValueChanged<bool>? onHold}) => const [];
  @override
  Widget? side({required VoidCallback onClose}) => null;
}

/// Someone in a call where cameras are on: what their camera shows, or their own picture.
class CameraTile extends StatelessWidget {
  const CameraTile({
    super.key,
    required this.facts,
    required this.camera,
    required this.onLarge,
    required this.onShow,
    this.menu,
    this.isSmall = false,
    this.isLarge = false,
  });

  /// The room around a tile for the ring of whoever talks. It is there all the time, so that
  /// nothing moves.
  static const ring = 5.0;

  final PersonInCall facts;

  /// Null while their camera is off, or hidden with all others.
  final CallCamera? camera;

  /// Shows their camera large, or all of them again.
  final VoidCallback onLarge;

  /// Receives a camera that this person hid, or that waits on mobile data.
  final VoidCallback onShow;
  final Widget? menu;

  /// Whether it stands beside something larger, without room for more than a few words.
  final bool isSmall;
  final bool isLarge;

  bool get _isShown => camera?.sign == CameraSign.shown;

  List<String> get _news => [
    if (camera != null) 'camera on',
    if (facts.isPriority) 'priority speaker',
    if (facts.isRecording) 'recording this call',
    if (facts.isBlocked) soundBlocked,
    if (facts.about.isNotEmpty) facts.about.toLowerCase(),
    if (_state case (final title, _, _)?) title,
  ];

  /// What stands in the place of a camera: a title, more about it, and whether something is
  /// wrong.
  (String, String?, bool)? get _state => switch (camera?.sign) {
    CameraSign.checking => ('Checking encryption', null, false),
    CameraSign.problem => (
      camera!.isMine
          ? 'Problem with your camera'
          : "Problem with ${facts.name}'s camera",
      camera!.isMine ? 'Nobody sees it' : 'Null9 does not show it',
      true,
    ),
    CameraSign.heldBack => ('Nobody sees you right now', null, false),
    CameraSign.paused => ('Paused', 'So that your call stays clear', false),
    CameraSign.hidden => ('You hid this camera', null, false),
    CameraSign.notLoaded => ('Camera on', 'Not loaded on mobile data', false),
    CameraSign.shown || CameraSign.reconnecting || null => null,
  };

  /// The height of the plate with the name, which nothing may lie under.
  static const _plateHeight = 38.0;

  Widget _avatar() => LayoutBuilder(
    builder: (context, box) => Padding(
      // In a low tile the plate takes the middle too.
      padding: EdgeInsets.only(bottom: box.maxHeight < 110 ? _plateHeight : 0),
      child: Center(
        child: PersonPicture(
          id: facts.person.userId,
          name: facts.person.name,
          size: (box.biggest.shortestSide * 0.4).clamp(24, 96),
          opensProfile: !isSmall,
        ),
      ),
    ),
  );

  Widget _instead(BuildContext context) {
    final state = _state;
    if (state == null) return _avatar();
    final palette = context.palette;
    final isTouch = Theme.of(context).platform == TargetPlatform.android;
    final (title, more, isWrong) = state;
    final icon = switch (camera!.sign) {
      CameraSign.checking => CheckingRing(colour: palette.muted, size: 24),
      final sign => Icon(switch (sign) {
        CameraSign.problem => Icons.warning_amber_rounded,
        CameraSign.heldBack => Icons.videocam_off_outlined,
        CameraSign.paused => Icons.pause,
        CameraSign.hidden => Icons.visibility_off_outlined,
        _ => Icons.videocam_outlined,
      }, color: isWrong ? palette.danger : palette.muted),
    };
    final button = switch (camera!.sign) {
      CameraSign.hidden => 'Show',
      CameraSign.notLoaded => 'Show cameras',
      _ => null,
    };
    return Tooltip(
      message: [title, ?more].join('. '),
      excludeFromSemantics: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 8, 8, _plateHeight),
        child: Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              spacing: 6,
              children: [
                icon,
                if (!isSmall) ...[
                  Text(
                    // The button for the menu is large there, and beside the words.
                    camera!.sign == CameraSign.hidden && isTouch && !isLarge
                        ? 'Hidden'
                        : title,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                      color: isWrong ? palette.danger : palette.text,
                    ),
                  ),
                  if (more != null)
                    Text(
                      more,
                      style: TextStyle(fontSize: 14, color: palette.muted),
                    ),
                  if (button != null)
                    OutlinedButton(onPressed: onShow, child: Text(button)),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _plate(BuildContext context) {
    final palette = context.palette;
    final warning = [
      if (facts.isBlocked) soundBlocked,
      if (facts.hasTrustSign && facts.trust.isWarning)
        trustWords(facts.checks, facts.person),
    ];
    return Tooltip(
      message: [
        facts.nameInWords,
        if (facts.about.isNotEmpty) facts.about,
      ].join('. '),
      excludeFromSemantics: true,
      child: Plate(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 6,
              children: [
                if (facts.isTalking)
                  Icon(Icons.graphic_eq, size: 16, color: palette.listAccent),
                Flexible(
                  child: Text(
                    facts.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (facts.guest case final guest?)
                  Flexible(child: GuestMark(guest, isOnList: true)),
                ...facts.signs(context, isOnBar: true),
                if (facts.isRecording)
                  Icon(recordingIcon, size: 16, color: palette.listDanger),
                if (facts.isPriority)
                  Icon(Icons.star_outline, size: 16, color: palette.listAccent),
              ],
            ),
            for (final words in warning)
              Text(
                words,
                style: TextStyle(fontSize: 13, color: palette.listDanger),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final cameras = facts.session.calls.cameras;
    final canGrow = _isShown || isLarge;
    final isTouch = Theme.of(context).platform == TargetPlatform.android;
    // Outside the buttons in it, or a screen reader could not press those.
    final about = Semantics(
      container: true,
      label: [
        facts.nameInWords,
        ..._news,
        if (facts.isTalking && !facts.about.contains('Talking')) 'talking',
      ].join(', '),
      button: canGrow,
      onTapHint: isLarge ? 'show all cameras' : 'make it large',
      onTap: canGrow ? onLarge : null,
      excludeSemantics: true,
      child: Focus(
        canRequestFocus: canGrow,
        onKeyEvent: (_, event) {
          final isPress =
              event is KeyDownEvent &&
              {
                LogicalKeyboardKey.enter,
                LogicalKeyboardKey.space,
              }.contains(event.logicalKey);
          if (!isPress || !canGrow) return KeyEventResult.ignored;
          onLarge();
          return KeyEventResult.handled;
        },
        child: Builder(
          builder: (context) => GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: canGrow ? onLarge : null,
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border.all(
                  width: 2,
                  color: Focus.of(context).hasFocus
                      ? palette.text
                      : Colors.transparent,
                ),
              ),
              child: const SizedBox.expand(),
            ),
          ),
        ),
      ),
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border.all(
          width: 3,
          color: facts.isTalking ? palette.accent : Colors.transparent,
        ),
        borderRadius: BorderRadius.circular(15),
      ),
      child: Padding(
        padding: const EdgeInsets.all(ring - 3),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(11),
          child: ColoredBox(
            color: palette.panel,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (_isShown)
                  ExcludeSemantics(child: cameras.pictureOf(facts.person.id)),
                about,
                if (!_isShown) _instead(context),
                Positioned(
                  left: 8,
                  right: 8,
                  bottom: 8,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    spacing: 8,
                    children: [
                      Flexible(child: ExcludeSemantics(child: _plate(context))),
                      if (!isSmall)
                        WatchButton(
                          session: facts.session,
                          channelId: facts.channel.id,
                          userId: facts.person.userId,
                        ),
                    ],
                  ),
                ),
                // A finger holds a small one instead, where a button leaves no room.
                if (menu case final menu? when !isSmall || !isTouch)
                  Positioned(top: 6, right: 6, child: _MenuPlate(child: menu)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MenuPlate extends StatelessWidget {
  const _MenuPlate({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final isTouch = Theme.of(context).platform == TargetPlatform.android;
    return Material(
      color: palette.bar,
      borderRadius: palette.corners,
      child: IconButtonTheme(
        data: IconButtonThemeData(
          style: IconButton.styleFrom(
            foregroundColor: palette.listText,
            iconSize: 20,
            padding: EdgeInsets.zero,
            minimumSize: isTouch ? const Size(44, 44) : const Size(34, 30),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
        ),
        child: child,
      ),
    );
  }
}
