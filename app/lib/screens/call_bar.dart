import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:global_keys/global_keys.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../call/call_service.dart';
import '../call_activities/call_activities.dart';
import '../events/stream_plans.dart';
import '../live_alerts/live_follows.dart';
import '../call/encryption_status.dart';
import '../call/share_support.dart';
import '../call/watching.dart' hide Watching;
import '../call_signs/knock_parts.dart';
import '../call_signs/sign_parts.dart';
import '../cameras/camera_signs.dart';
import '../cameras/camera_window.dart';
import '../phone_call/making_way.dart';
import '../phone_call/phone_line.dart';
import '../control/program_news.dart';
import '../recording/record_dialog.dart';
import '../recording/recording_parts.dart';
import '../recording/recordings.dart';
import '../rounds/ready_card.dart';
import '../share_check/share_picks.dart';
import '../soundboard/board_sound.dart';
import '../soundboard/soundboard.dart';
import '../state/priority_speakers.dart';
import '../state/session.dart';
import '../stream_details/call_details_button.dart';
import '../stream_details/moving_sign.dart';
import '../state/settings.dart';
import '../sleep_timer/sleep_parts.dart';
import '../sleep_timer/sleep_window.dart';
import '../start/start_parts.dart';
import '../start/starter.dart';
import '../terminal/terminal_places.dart';
import '../terminal/watched_terminal_view.dart';
import '../state/stream_password.dart';
import '../state/system_secret.dart';
import '../predictions/prediction_places.dart';
import '../tabletop/table_parts.dart';
import '../stream_log/summary_parts.dart';
import '../theme/palette.dart';
import '../theme/reading.dart';
import '../ui/in_reach.dart';
import '../timer/timer_sign.dart';
import '../screen_part/part_choice.dart';
import '../ui/share_dialog.dart';
import '../ui/stream_dialog.dart';
import '../voice_input/voice_input.dart';
import '../voice_input/voice_settings.dart';
import '../call_check/check_window.dart';
import '../theme/sign_shapes.dart';
import 'call_places.dart';
import '../type_to_talk/reading_sign.dart';
import '../type_to_talk/type_to_talk.dart';
import '../whispers/whisper_parts.dart';
import '../whispers/whisper_windows.dart';
import '../whispers/whispers.dart';
import 'closed_sign.dart';
import 'encryption_sign.dart';
import 'hold_to_talk.dart';
import 'more_below.dart';
import 'night_voice_parts.dart';
import 'message_tile.dart' show timeOf;
import 'one_hand.dart';
import 'parts.dart';
import 'priority_parts.dart';
import 'share_viewers.dart';
import 'stream_microphone.dart';
import 'streaming_panel.dart';
import 'trouble_note.dart';
import 'watching_view.dart';
import 'who_is_here.dart';

/// Phones share only for those who try what comes in 0.5.0.
bool canShare(CallService calls, Settings settings) =>
    (calls.shareSupport.screens ||
        calls.shareSupport.windows ||
        calls.shareSupport.streams) &&
    (!calls.shareSupport.isPhone || settings.triesNext);

/// Runs [action] and shows why it did not work out.
Future<void> attemptCall(
  BuildContext context,
  Future<void> Function() action,
) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    await action();
  } on CallException catch (error) {
    messenger.showSnackBar(SnackBar(content: Text(error.message)));
  }
}

const _shareSound = 'share.sound';
const _shareEncoder = 'share.encoder';
const _sharePreset = 'share.preset';

/// What the person chose last time.
EncoderChoice encoderIn(Settings settings) {
  final name = settings.choice<String>(_shareEncoder);
  final preset = settings.choice<int>(_sharePreset);
  return EncoderChoice(
    ShareEncoder.values.asNameMap()[name] ?? ShareEncoder.automatic,
    (preset ?? EncoderChoice.bestPreset).clamp(1, EncoderChoice.bestPreset),
  );
}

/// Offers [choice] again next time. Null changes nothing.
void keepEncoder(Settings settings, EncoderChoice? choice) {
  if (choice == null) return;
  final EncoderChoice(:encoder, :preset) = choice;
  settings
    ..setChoice(
      _shareEncoder,
      encoder == ShareEncoder.automatic ? null : encoder.name,
    )
    ..setChoice(
      _sharePreset,
      preset == EncoderChoice.bestPreset ? null : preset,
    );
}

/// Whether sound went along with what this person shared last.
bool sharesSound(Settings settings) =>
    settings.choice<bool>(_shareSound) ?? false;

/// Remembers the answer. Null when the person was not asked.
void rememberSound(Settings settings, {required bool? withSound}) {
  if (withSound == null) return;
  settings.setChoice(_shareSound, withSound ? true : null);
}

Future<void> pickShare(
  BuildContext context,
  Session session,
  Settings settings,
) async {
  final tellsFollowers = LiveFollowsScope.isOffered(context);
  final aboutFollowers = aboutTellingOfShare(
    session.callChannel?.name ?? 'the channel',
  );
  final plan = ownPlanAbout(session, session.callChannel?.id);
  final plannedFor = plan == null ? null : timeOf(context, plan.startsAt);
  final terminal = terminalOf(context, session);
  final choice = await showDialog<ShareChoice>(
    context: context,
    builder: (_) => ShareDialog(
      onTerminal: terminal,
      calls: session.calls,
      plannedFor: plannedFor,
      // Often meant for the people there, as with [tellsFollowers].
      startsPlanned: false,
      tellsFollowers: tellsFollowers ? false : null,
      aboutFollowers: aboutFollowers,
      limits: session.shareLimits,
      limitsInWords: limitsInWords(session.screenLimits),
      channelName: session.callChannel?.name,
      offersStream: session.calls.shareSupport.streams,
      startsWithSound: sharesSound(settings),
      maySendSound: session.callChannel?.may('share_sound') ?? true,
      offersFormats: session.triesLater,
      mayHaveLight: session.triesLater,
      offersPart: session.triesLater,
      coveringIn: session.triesLater ? settings : null,
      startsWithEncoder: encoderIn(settings),
      startsWithPicks: SharePicks.load(settings),
      sendTest: session.api.testUpload,
      makesWay: MakingWay.isOnIn(settings),
    ),
  );
  if (choice == null || !context.mounted) return;
  session.streams
    ..tellsFollowersOfShare = choice.tellsFollowers
    ..isSharePlanned = plan != null && choice.isPlanned;
  if (choice.source == ShareSource.obs) {
    return showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => StreamDialog(
        calls: session.calls,
        password: StreamPassword(SystemSecret.streamPassword(settings)),
        kbps: choice.maxKbps,
        limitsInWords: limitsInWords(session.screenLimits, isStream: true),
        tellsFollowers: tellsFollowers ? choice.tellsFollowers : null,
        aboutFollowers: aboutFollowers,
        onTellsFollowers: (tells) =>
            session.streams.tellsFollowersOfShare = tells,
      ),
    );
  }
  rememberSound(settings, withSound: choice.withSound);
  keepEncoder(settings, choice.encoder);
  choice.picks?.save(settings);
  await attemptCall(
    context,
    () => session.calls.startShare(
      choice.source,
      frameRate: choice.frameRate,
      width: choice.width,
      height: choice.height,
      maxKbps: choice.maxKbps,
      withSound: choice.withSound ?? false,
      encoder: (choice.encoder ?? const EncoderChoice()).zooming(
        mayZoom: session.triesLater,
      ),
      pickPart: pickPartOf(context, choice),
    ),
  );
}

/// What a server allows for shared screens. Null without limits.
String? limitsInWords(ScreenLimits limits, {bool isStream = false}) {
  final all = [
    if (limits.maxHeight case final height?) '$height lines',
    if (limits.maxFps case final rate?) '$rate frames per second',
    if (limits.maxKbps case final rate?) '$rate kilobits per second',
  ];
  return all.isEmpty
      ? null
      : 'You may send at most ${all.join(', ')}. Anything above that '
            '${isStream ? 'ends the stream' : 'is lowered'}.';
}

/// What a person can do to their call right now, by a button or by a hotkey. Null is what
/// they can't do.
class CallActions {
  CallActions(this._context, this._session, this._settings, this._priority);

  final BuildContext _context;
  final Session _session;
  final Settings _settings;
  final PrioritySpeakers _priority;

  CallService get _calls => _session.calls;

  /// Nothing while the call on this device is that of another session.
  CallState get _state => _session.callState.value;

  /// While joining, this decides how the call begins.
  bool get _hasSound => _state.phase != CallPhase.idle;

  /// Whether the server lets them talk. A moderator can take that away.
  bool get maySpeak =>
      _state.maySpeak && !(_session.callChannel?.isMutedHere ?? false);

  /// While the phone rings or is in use, nothing opens the microphone or the sound.
  bool get isPhoneBusy => _state.phone.isBusy;

  Future<void> Function()? get mute =>
      _hasSound && maySpeak && !isPhoneBusy && !_state.isOnlyListening
      ? () => attemptCall(_context, _toggleMute)
      : null;

  Future<void> _toggleMute() async {
    final state = _state;
    // Nobody means to talk to people they can't hear.
    if (state.isDeafened) await _calls.setDeafened(false);
    await _calls.setMuted(!state.isMuted);
  }

  Future<void> Function()? get deafen => _hasSound && !isPhoneBusy
      ? () =>
            attemptCall(_context, () => _calls.setDeafened(!_state.isDeafened))
      : null;

  /// Whether this device can share at all, and may.
  bool get canShareHere => canShare(_calls, _settings);

  bool get isSharing => _state.shares.any((share) => share.isMine);

  Future<void> Function()? get stopSharing =>
      isSharing ? () => attemptCall(_context, _calls.stopShare) : null;

  /// Puts the pause card over what they share or stream, or takes it away.
  Future<void> Function()? get toggleCover => cover ?? uncover;

  /// Null if it is up already, or nothing can have it.
  Future<void> Function()? get cover {
    final card = _session.pauseCard;
    return _canCover && !card.covering.isOn
        ? () => card.cover(_settings)
        : null;
  }

  Future<void> Function()? get uncover {
    final card = _session.pauseCard;
    return _canCover && card.canUncover ? () async => card.uncover() : null;
  }

  bool get _canCover => _settings.triesLater && _session.pauseCard.canCover;

  /// Asks what to share. Nothing is shared before the person chooses.
  Future<void> Function()? get share =>
      !_session.isGuest &&
          _state.phase == CallPhase.inCall &&
          !isSharing &&
          !_calls.streaming.state.value.isOn &&
          canShare(_calls, _settings) &&
          !_session.isVisiting
      ? () => pickShare(_context, _session, _settings)
      : null;

  /// Opens a terminal that nobody else sees yet.
  Future<void> Function()? get terminal => terminalOf(_context, _session);

  Future<void> Function()? get stopCamera => _session.isCameraOn
      ? () => attemptCall(_context, _calls.cameras.turnOff)
      : null;

  /// Shows the person their own picture. Nothing is sent before they say so there.
  Future<void> Function()? get camera =>
      !_session.isGuest &&
          _state.phase == CallPhase.inCall &&
          _session.callCameraLimits != null &&
          !_session.isCameraOn &&
          _session.cameraRefusal == null
      ? openCamera
      : null;

  /// The same for another camera, while one is on. A phone has one camera at a time, and
  /// turns that one around in the call: a second picture would change what others see.
  Future<void> Function()? get changeCamera =>
      _session.isCameraOn && defaultTargetPlatform != TargetPlatform.android
      ? openCamera
      : null;

  Future<void> openCamera() => showCameraWindow(_context, _session, _settings);

  /// Turns "priority speaker" on or off. Leaving the call turns it off too.
  Future<void> Function()? get priority =>
      _hasSound && (_priority.isAllowed || _priority.isOn)
      ? _togglePriority
      : null;

  Future<void> _togglePriority() async {
    final messenger = ScaffoldMessenger.of(_context);
    if (await _priority.toggle() case final problem?) {
      messenger.showSnackBar(SnackBar(content: Text(problem)));
    }
  }

  /// Raises this person's hand, or lowers it.
  Future<void> Function()? get hand =>
      _session.signs.isOffered ? _session.signs.toggleHand : null;

  /// Starts a break, which closes the microphone first, or ends one.
  Future<void> Function()? get rest =>
      _session.signs.isOffered ? _session.signs.toggleBreak : null;

  /// Asks first, and then records the call on this device.
  Future<void> Function()? recordWith(Recordings recordings) =>
      _state.phase == CallPhase.inCall &&
          _calls.canRecord &&
          recordings.own == null &&
          _session.mayRecordCall
      ? () => _record(recordings)
      : null;

  Future<void> _record(Recordings recordings) async {
    final channel = _session.callChannel;
    if (channel == null ||
        !await askToRecord(_context, recordings, channel.name)) {
      return;
    }
    // They can have left the call, or joined another, before they pressed the button.
    if (!_context.mounted || _session.callChannel?.id != channel.id) return;
    await attemptCall(_context, recordings.start);
  }

  /// Plays one of this person's sounds, or stops it if it plays already.
  Future<void> Function(BoardSound sound)? playOn(Soundboard board) =>
      _state.phase == CallPhase.inCall && maySpeak
      ? (sound) => attemptCall(_context, () => board.press(sound))
      : null;

  Future<void> leave() => attemptCall(_context, _session.leaveCall);
}

/// A button of the call: what it does now, and its words.
typedef CallControl = ({
  IconData icon,
  String text,

  /// What does the same in the command line interface.
  String command,

  /// What a screen reader says, where [text] is too short.
  String? label,

  /// Whether it stands out, because pressing it again undoes something.
  bool isOn,
  bool isLeave,

  /// Whether someone else took this from the person, which is not what they did themselves.
  bool isTaken,

  /// Null while it can't be used.
  VoidCallback? onTap,
});

/// The buttons that every call has in every interface: mute, deafen, camera, share and
/// leave.
List<CallControl> callControls(
  CallActions actions,
  Session session,
  Channel channel, {
  bool hasShare = true,
  bool hasCamera = true,
}) {
  final calls = session.calls;
  final state = calls.state.value;
  final maySpeak = actions.maySpeak;
  final isJoining =
      state.phase == CallPhase.joining || state.phase == CallPhase.idle;
  // The server takes neither from a guest.
  final sends = !session.isGuest;
  return [
    if (!session.isHereToListen && !state.isOnlyListening)
      (
        icon: state.isMuted || !maySpeak
            ? Icons.mic_off_outlined
            : state.isMicrophoneOpen
            ? Icons.mic
            : Icons.mic_none,
        text: !maySpeak || actions.isPhoneBusy
            ? 'Muted'
            : state.isMuted
            ? 'Unmute'
            : 'Mute',
        command: state.isMuted ? 'unmute' : 'mute',
        label: !maySpeak
            ? session.muteReason(channel)
            : actions.isPhoneBusy
            ? 'Muted while your phone is in use'
            : null,
        isOn: state.isMuted,
        isLeave: false,
        isTaken: !maySpeak,
        onTap: actions.mute,
      ),
    (
      icon: state.isDeafened
          ? Icons.headset_off_outlined
          : Icons.headset_outlined,
      text: actions.isPhoneBusy
          ? 'Deafened'
          : state.isDeafened
          ? 'Undeafen'
          : 'Deafen',
      command: state.isDeafened ? 'undeafen' : 'deafen',
      label: actions.isPhoneBusy
          ? 'Deafened while your phone is in use'
          : state.isDeafened
          ? 'Undeafen, to hear the call again, and be heard unless you were '
                'muted before'
          : 'Deafen, to hear nothing and be muted',
      isOn: state.isDeafened,
      isLeave: false,
      isTaken: false,
      onTap: actions.deafen,
    ),
    if (sends && hasCamera && session.callCameraLimits != null)
      if (actions.stopCamera case final stop?)
        (
          icon: Icons.videocam_off_outlined,
          text: 'Stop camera',
          command: 'camera off',
          label: 'Stop camera, so that nobody sees you',
          isOn: true,
          isLeave: false,
          isTaken: false,
          onTap: stop,
        )
      else
        (
          icon: Icons.videocam_outlined,
          text: 'Camera',
          command: 'camera',
          label: session.cameraRefusal ?? 'Turn on your camera',
          isOn: false,
          isLeave: false,
          isTaken: channel.isCameraStoppedHere,
          onTap: actions.camera,
        ),
    if (sends && hasShare && actions.canShareHere)
      // The panel about the share has the same button.
      if (actions.isSharing && calls.watching.state.value.own == null)
        (
          icon: Icons.stop_screen_share_outlined,
          text: 'Stop',
          command: 'stop',
          label: 'Stop sharing',
          isOn: true,
          isLeave: false,
          isTaken: false,
          onTap: actions.stopSharing,
        )
      else
        (
          icon: Icons.monitor,
          text: 'Share',
          command: 'share',
          label: 'Share your screen',
          isOn: false,
          isLeave: false,
          isTaken: false,
          onTap: actions.share,
        ),
    (
      icon: Icons.logout,
      text: isJoining ? 'Cancel' : 'Leave',
      command: 'leave',
      label: isJoining ? 'Cancel joining' : 'Leave call',
      isOn: false,
      isLeave: true,
      isTaken: false,
      onTap: actions.leave,
    ),
  ];
}

/// Who shares a screen in this person's own call that they don't watch yet.
String? _nextShare(Session session, Channel channel) {
  final watching = session.calls.watching;
  final watched = {
    for (final one in watching.state.value.watched)
      if (one.channelId == channel.id) one.userId,
  };
  return session
      .callers(channel.id)
      .keys
      .where(
        (id) =>
            id != session.account.id &&
            !watched.contains(id) &&
            watching.canWatch(channel.id, id),
      )
      .firstOrNull;
}

/// Whose turn it is if it is this person's, and the screens and streams that they can watch,
/// watch or send during a call. Only what is there, because each one takes room.
List<Widget> _shares(
  BuildContext context,
  Session session,
  Channel channel, {
  required VoidCallback? stopSharing,
  required VoidCallback onWatch,
  required bool isStreamOpen,
  bool isCallPageOpen = false,
}) {
  final calls = session.calls;
  final next = _nextShare(session, channel);
  final table = CallPlaces.of(context).table;
  final prediction = (channelId: channel.id, streamId: null);
  return [
    if (table.isOn && table.isMyTurn) MyTurnPanel(table: table),
    // The page of the call has the card itself.
    if (!isCallPageOpen && PredictionPanel.isNeeded(session, prediction))
      PredictionPanel(session: session, place: prediction),
    if (next != null)
      FilledButton.icon(
        onPressed: () => CallPlaces.of(context).watch(channel.id, next),
        icon: const Icon(Icons.monitor),
        label: Text("Watch ${session.nameOf(next)}'s screen"),
      ),
    if (!isStreamOpen &&
        calls.watching.state.value.watched.any(
          (one) => one.phase != WatchPhase.ended,
        ))
      WatchPanel(session: session, onOpen: onWatch),
    if (calls.streaming.state.value.isOn) ...[
      if (!isStreamOpen || calls.viewerVoice.state.value.isOn)
        StreamingPanel(session: session),
    ] else if (calls.watching.state.value.own != null)
      OwnSharePanel(session: session, onStop: stopSharing)
    else if (session.streamLog case final log? when log.news != null)
      StreamEndedLine(log: log),
    for (final opened in calls.watching.terminals.watched)
      if (!opened.isEnded)
        WatchedTerminalPanel(session: session, opened: opened),
    if (calls.watching.terminals.own case final own? when own.isShared)
      OwnTerminalPanel(terminals: calls.watching.terminals),
  ];
}

/// The part of a [CallBar] about the own turn, shared screens and streams, for a screen that has it at
/// another place. Its bar has [CallBar.hasShares] off. It is empty while there is no call,
/// because the bar then has them in any case.
class CallShares extends StatelessWidget {
  const CallShares({
    super.key,
    required this.session,
    required this.settings,
    required this.priority,
    required this.onWatch,
  });

  final Session session;
  final Settings settings;
  final PrioritySpeakers priority;

  /// Shows what this person watches.
  final VoidCallback onWatch;

  @override
  Widget build(BuildContext context) {
    final channel = session.callChannel;
    if (channel == null) return const SizedBox.shrink();
    final calls = session.calls;
    return ListenableBuilder(
      listenable: Listenable.merge([
        calls.state,
        calls.watching.state,
        calls.streaming.state,
        calls.viewerVoice.state,
        session.predictions,
        CallPlaces.of(context).table,
      ]),
      builder: (context, _) {
        final shares = _shares(
          context,
          session,
          channel,
          stopSharing: CallActions(
            context,
            session,
            settings,
            priority,
          ).stopSharing,
          onWatch: onWatch,
          isStreamOpen: false,
        );
        if (shares.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: shares,
          ),
        );
      },
    );
  }
}

/// The call this device is in. It stays on screen whatever else is open.
class CallBar extends StatelessWidget {
  const CallBar({
    super.key,
    required this.session,
    required this.priority,
    required this.recordings,
    required this.settings,
    required this.onOpen,
    required this.onWatch,
    this.onSoundboard,
    this.soundboardKey,
    this.talk,
    this.onTypeToTalk,
    this.typeToTalkKey,
    this.whispers,
    this.starter,
    this.isPhone = false,
    this.isTyping = false,
    this.isLow = false,
    this.isCallOpen = true,
    this.isCallPageOpen = false,
    this.isStreamOpen = false,
    this.hasButtons = true,
    this.above,
    this.hasActivities = true,
    this.hasShares = true,
  });

  final Session session;
  final PrioritySpeakers priority;
  final Recordings recordings;
  final Settings settings;

  /// Opens the voice channel.
  final VoidCallback onOpen;

  /// Opens or closes the soundboard. Null where there is none.
  final VoidCallback? onSoundboard;

  /// The key that does the same.
  final String? soundboardKey;

  /// Says what is read while the box is closed. Null while it is open.
  final TypeToTalk? talk;

  /// Opens or closes the box to type to talk. Null where there is none.
  final VoidCallback? onTypeToTalk;

  /// The key that opens it.
  final String? typeToTalkKey;

  /// Null on a phone.
  final Whispers? whispers;

  /// Knows whether the person is here only because Null9 started. Null in a window of its own.
  final Starter? starter;

  /// Shows what this person watches.
  final VoidCallback onWatch;
  final bool isPhone;

  /// Whether the keyboard of the phone is open. Then only one line stays, with the
  /// encryption, the buttons and whatever is wrong.
  final bool isTyping;

  /// Whether there is little height, as on a phone held sideways. Then it is one long line, or
  /// two where that has no room, with the same signs as always.
  final bool isLow;

  /// Whether the call itself is on screen, with the button to talk.
  final bool isCallOpen;

  /// Whether the page of the call is on screen, which shows what goes on in it.
  final bool isCallPageOpen;

  /// Whether a stream is on screen, whose page has all that the panels here have.
  final bool isStreamOpen;

  /// Stands right above the buttons. A guest reads there when their pass ends.
  final Widget? above;

  /// False where the screen has [callControls] of its own.
  final bool hasButtons;

  /// Whether "More" leads to the activities. False where the page of the call has a button.
  final bool hasActivities;

  /// False where the screen has [CallShares] at another place.
  final bool hasShares;

  /// Everything else to do in the call now. What this person can't use is left out.
  List<MoreEntry> _moreEntries(
    BuildContext context, {
    required bool hasCamera,
  }) {
    // Then [context] can be gone too.
    if (session.callChannel == null || !context.mounted) return const [];
    final calls = session.calls;
    final isIn = calls.state.value.phase == CallPhase.inCall;
    final actions = CallActions(context, session, settings, priority);
    final sleepTimer = CallPlaces.of(context).sleepTimer;
    final record = actions.recordWith(recordings);
    return [
      if (actions.hand case final toggle?)
        MoreEntry(icon: handIcon, text: handText(session.signs), onTap: toggle),
      if (actions.rest case final toggle?)
        MoreEntry(
          icon: breakIcon,
          text: breakText(session.signs),
          onTap: toggle,
        ),
      if (hasActivities && activitiesOf(session).isNotEmpty)
        MoreEntry(
          icon: Icons.sports_esports_outlined,
          text: 'Activities',
          onTap: () => unawaited(showActivities(context, session)),
        ),
      if (hasCamera)
        if (actions.camera case final open?)
          MoreEntry(icon: Icons.videocam_outlined, text: 'Camera', onTap: open),
      // Otherwise the window for sharing offers it.
      if (actions.share == null)
        if (actions.terminal case final open?)
          MoreEntry(icon: Icons.terminal, text: 'Open a terminal', onTap: open),
      // Whatever is set can be changed, also without the switch for new things.
      // A guest would use up their pass with it.
      if (isIn &&
          !session.isGuest &&
          (settings.triesLater || sleepTimer.plan != null))
        MoreEntry(
          icon: sleepIcon,
          text: 'Sleep timer…',
          onTap: () => showSleepWindow(context, sleepTimer),
        ),
      if (onTypeToTalk case final open? when isIn)
        MoreEntry(
          icon: readsOutIcon,
          text: 'Type to talk',
          trailing: typeToTalkKey,
          onTap: open,
        ),
      if (onSoundboard case final open? when isIn)
        MoreEntry(
          icon: Icons.play_circle_outline,
          text: 'Soundboard',
          trailing: soundboardKey,
          onTap: open,
        ),
      if (actions.priority case final toggle?)
        MoreEntry(
          icon: Icons.star_outline,
          text: 'Priority speaker',
          trailing: priority.isOn ? 'On' : 'Off',
          isOn: priority.isOn,
          onTap: toggle,
        ),
      if (isIn && (whispers?.inCall.isNotEmpty ?? false))
        MoreEntry(
          icon: whisperIcon,
          text: 'Who hears your whispers',
          onTap: () => showWhoHears(context),
        ),
      if (isIn && !session.isGuest && calls.canRecord && recordings.own == null)
        MoreEntry(
          icon: Icons.radio_button_checked,
          text: record != null
              ? 'Record this call'
              : 'Recording is off.\nThis server asks people not to record.',
          onTap: record,
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final channel = session.callChannel;
    final sleepTimer = CallPlaces.of(context).sleepTimer;
    // The last minute before it leaves, or that it did.
    final sleepNews = SleepNews(timer: sleepTimer, session: session);
    if (channel == null) {
      // Then all of this belongs to the call of a guest.
      if (session.isCallElsewhere) return const SizedBox.shrink();
      return ValueListenableBuilder(
        valueListenable: session.calls.viewerVoice.state,
        builder: (context, voice, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SleepNews(
              timer: sleepTimer,
              session: session,
              padding: const EdgeInsets.all(10),
            ),
            // Nobody should have to look for the way to turn it off.
            if (!isStreamOpen || voice.isOn) StreamingPanel(session: session),
            if (session.streamLog case final log? when log.news != null)
              Padding(
                padding: const EdgeInsets.all(10),
                child: StreamEndedLine(log: log),
              ),
            if (!isStreamOpen) WatchPanel(session: session, onOpen: onWatch),
          ],
        ),
      );
    }
    final palette = context.palette;
    final calls = session.calls;
    return ListenableBuilder(
      listenable: Listenable.merge([
        calls.state,
        calls.watching.state,
        calls.watching.terminals,
        calls.streaming.state,
        calls.viewerVoice.state,
        calls.cameras,
        calls.nightVoice.state,
        session.signs,
        session.knocks,
        priority,
        recordings,
        whispers,
        session.predictions,
        CallPlaces.of(context).table,
        sleepTimer,
        starter,
        settings,
        session.rounds,
        session.timer,
      ]),
      builder: (context, _) {
        final state = calls.state.value;
        final isIn = state.phase == CallPhase.inCall;
        final actions = CallActions(context, session, settings, priority);
        final maySpeak = actions.maySpeak;
        final title = switch (state.phase) {
          CallPhase.reconnecting => 'Reconnecting to ${channel.name}',
          CallPhase.inCall => 'In ${channel.name}',
          _ => 'Joining ${channel.name}',
        };
        final isSeen = session.isCameraOn;
        final controls = hasButtons
            ? callControls(
                actions,
                session,
                channel,
                hasShare: !isPhone,
                // A phone has it on the page of the call, and a line that ends it.
                hasCamera: !isPhone || isSeen && (isTyping || isLow),
              )
            : const <CallControl>[];
        // With a camera there are too many for one row. What sends a picture stands above.
        final sends = controls.length > 4 && !isPhone && !palette.hasLines
            ? [
                for (final control in controls)
                  if (_sendsPicture(control)) CallButton(control, isLine: true),
              ]
            : const <Widget>[];
        final buttons = [
          for (final control in controls)
            if (sends.isEmpty || !_sendsPicture(control))
              InReach(
                child: CallButton(control, isIconOnly: isTyping || isLow),
              ),
        ];

        /// The same way in for a finger. A screen reader finds it on the title.
        Widget opens(Widget child) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTap: onOpen,
          child: child,
        );
        List<MoreEntry> entries() =>
            _moreEntries(context, hasCamera: isPhone && !isCallOpen);
        final more = entries().isEmpty ? null : _MoreButton(entries());
        final isShort = isIn && !isPhone;
        final name = InkWell(
          onTap: onOpen,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: isPhone ? 48 : 0),
            child: Align(
              alignment: Alignment.centerLeft,
              widthFactor: 1,
              heightFactor: 1,
              child: Text(
                title,
                maxLines: isShort ? 1 : null,
                overflow: isShort ? TextOverflow.ellipsis : null,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                  color: palette.listText,
                ),
              ),
            ),
          ),
        );
        // Beside the title it would leave no room for the words.
        final isLarge = hasLargeText(context);
        // On a phone it stands above the buttons too, where it has the whole width.
        final isTitleAbove = isPhone && !isLarge;
        final microphone = opens(
          maySpeak
              ? MicrophoneSign(
                  voice: session.voice,
                  state: state,
                  isCallOpen: isCallOpen,
                  isStillMuted: session.signs.isStillMuted,
                )
              : Text(
                  session.muteReason(channel),
                  style: TextStyle(fontSize: 14, color: palette.listText),
                ),
        );
        final reading = switch (talk) {
          final talk? when isIn => ReadingSign(talk: talk),
          _ => null,
        };
        final music = isIn && state.isForMusic
            ? opens(
                Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 6,
                  children: [
                    Icon(Icons.music_note, size: 16, color: palette.listText),
                    Flexible(
                      child: Text(
                        'Music, noise removal off',
                        style: TextStyle(fontSize: 14, color: palette.listText),
                      ),
                    ),
                  ],
                ),
              )
            : null;
        final night = NightVoiceLine.of(calls.nightVoice);
        final whisperReady = switch (whispers) {
          final whispers? when isIn => WhisperReady(whispers: whispers),
          _ => null,
        };
        final prioritySign = priority.isOn
            ? PrioritySign(
                'You are a priority speaker',
                colour: palette.listAccent,
              )
            : null;
        final isLastMinute = sleepTimer.secondsLeft != null;
        // In the last minute the question says it.
        final sleeps =
            !isLastMinute &&
                (sleepTimer.plan != null || sleepTimer.note != null)
            ? SleepSign(timer: sleepTimer)
            : null;
        // A phone has less room, and the page of the call has the timer itself.
        final timer =
            isIn && session.timer.timer != null && !(isPhone && isCallOpen)
            ? opens(TimerLine(timers: session.timer))
            : null;
        final started = isIn && (starter?.hasJustJoined ?? false)
            ? const StartSign()
            : null;
        final cameraProblems = CameraProblems(session: session);
        final backgroundNote = BackgroundNote(
          session: session,
          settings: settings,
          onChange: actions.changeCamera,
        );
        final ownSigns = isIn ? OwnSigns(session: session) : null;
        final question =
            isIn &&
                (!isCallOpen || !session.knocks.isPageOpen) &&
                KnockPanel.isFor(context, session)
            ? KnockPanel(session: session, channel: channel, onOpen: onOpen)
            : isIn && session.signs.question != null
            ? SignQuestionPanel(
                session: session,
                stopCamera: actions.stopCamera,
                stopSharing:
                    actions.stopSharing ??
                    () => attemptCall(context, calls.streaming.stop),
              )
            : null;
        // A phone has a line of its own for it.
        final seen = isSeen && !isPhone
            ? opens(SeenSign(session: session))
            : null;
        final height = MediaQuery.sizeOf(context).height;
        // Words with more space need more room than is there.
        final isRoomy = ReadingScope.isRoomy(context);
        final sign = EncryptionSign(
          state: state,
          onTap: () => showWhoIsHere(context),
        );
        // It never scrolls out of sight.
        final isSignFixed = isRoomy && !isTitleAbove;
        final about = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isShort)
              Row(
                spacing: 6,
                children: [
                  Expanded(
                    child: Tooltip(
                      message: title,
                      excludeFromSemantics: true,
                      child: name,
                    ),
                  ),
                  if (!isLarge) ?more,
                ],
              )
            else if (!isTitleAbove)
              // Below the title where both don't fit, but before the signs.
              SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  children: [name, if (isPhone) ?more],
                ),
              ),
            cameraProblems,
            Wrap(
              spacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (!isSignFixed) sign,
                if (isShort)
                  MovingSign(
                    isMoving: state.isMoving,
                    colour: palette.listText,
                    child: CallDetailsButton(
                      connection: calls.connection,
                      colour: palette.listText,
                      warning: palette.listAccent,
                      isSmall: true,
                      onCheck: () => showSoundCheck(context, session),
                    ),
                  ),
                WhoSign(checks: session.codeChecks),
              ],
            ),
            if (isIn) microphone,
            ?night,
            ProgramNews(session: session),
            if (!isTitleAbove) ?started,
            ?seen,
            if (!isTitleAbove) ?timer,
            ?reading,
            ?music,
            if (isIn) opens(HeardByViewers(session: session)),
            // A phone has it above, where it has the whole width.
            if (!isTitleAbove) ?sleeps,
            ?whisperReady,
            if (!isTitleAbove) ?ownSigns,
            ArrivalNews(checks: session.codeChecks),
            ?prioritySign,
            if (isLarge && !isPhone) ?more,
          ],
        );
        final readyCheck =
            !isIn || isCallPageOpen || session.rounds.round == null
            ? null
            : isPhone
            ? ReadyLine(rounds: session.rounds)
            : ReadyQuestion(rounds: session.rounds);
        final above = this.above;
        final phone = phoneLine(calls, actions);
        final recorded = !recordings.isShown
            ? null
            : isRoomy
            ? ConstrainedBox(
                constraints: BoxConstraints(maxHeight: height * 0.18),
                child: SingleChildScrollView(
                  child: RecordingPanel(recordings: recordings),
                ),
              )
            : RecordingPanel(recordings: recordings);
        final shares = hasShares
            ? _shares(
                context,
                session,
                channel,
                stopSharing: actions.stopSharing,
                onWatch: onWatch,
                isStreamOpen: isStreamOpen,
                isCallPageOpen: isCallPageOpen,
              )
            : const <Widget>[];
        final trouble = TroubleNote.of(calls);
        final thumb = isPhone && hasButtons ? thumbIn(context, settings) : null;
        if (thumb != null) {
          final sheet = CallPlaces.of(context).sheet;
          // While typing, only what is not as it should be gets a line, and large text has no
          // room for that.
          final hasWords =
              !isTyping ||
              !isLarge &&
                  EncryptionStatus.of(state).step != EncryptionStep.encrypted;
          final hasRows = OneHandPanel.hasRows(context, isTyping: isTyping);
          final isJoining =
              state.phase == CallPhase.joining || state.phase == CallPhase.idle;
          final controls = callControls(
            actions,
            session,
            channel,
            hasShare: false,
            hasCamera: false,
          );
          return ListenableBuilder(
            listenable: Listenable.merge([session.voice, sheet]),
            builder: (context, _) {
              final voice = session.voice;
              final hasTalk =
                  voice.usesButton &&
                  voice.settings.mode == VoiceMode.pushToTalk;
              final isOpen = sheet.isShowing(_moreSheet);
              final needsMicrophone =
                  isIn &&
                  (state.isChecking ||
                      MicrophoneSign.isSilent(state) ||
                      !hasTalk &&
                          (!isTyping ||
                              !maySpeak ||
                              state.microphoneProblem != null));
              final more = CallButton(
                (
                  icon: Icons.more_horiz,
                  text: 'More',
                  command: 'more',
                  label: 'More for this call',
                  isOn: false,
                  isLeave: false,
                  isTaken: false,
                  onTap: entries().isEmpty
                      ? null
                      : () => isOpen
                            ? sheet.close()
                            : unawaited(
                                sheet.show(
                                  MoreSheet(
                                    changes: Listenable.merge([
                                      session,
                                      session.signs,
                                      calls.state,
                                      priority,
                                      recordings,
                                      sleepTimer,
                                      settings,
                                    ]),
                                    entries: entries,
                                    onClose: sheet.close,
                                  ),
                                  name: _moreSheet,
                                  side: thumb,
                                ),
                              ),
                ),
                isIconOnly: isTyping && !hasRows,
                isBeside: hasRows,
                isOpen: isOpen,
              );
              Widget button(CallControl control) => CallButton(
                control,
                isIconOnly: isTyping && !hasRows,
                isBeside: hasRows,
              );
              return _CallPanel(
                padding: EdgeInsets.zero,
                child: OneHandPanel(
                  thumb: thumb,
                  isTyping: isTyping,
                  fixed: [?recorded, ?above],
                  news: [
                    if (isLastMinute) sleepNews,
                    if (!isTyping)
                      for (final share in shares)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: share,
                        )
                    else if (calls.streaming.state.value.isOn)
                      StreamingPanel(session: session),
                    if (isSeen)
                      SeenLine(session: session, onStop: actions.stopCamera),
                    cameraProblems,
                    WhoSign(checks: session.codeChecks),
                    ArrivalNews(checks: session.codeChecks),
                    if (isIn) opens(HeardByViewers(session: session)),
                    if (!isTyping) ...[
                      ?readyCheck,
                      ?question,
                      ?night,
                      ?ownSigns,
                      ?sleeps,
                      ?timer,
                      ?started,
                      ?trouble,
                      ?music,
                      ?prioritySign,
                    ],
                  ],
                  name: isTyping
                      ? null
                      : InkWell(
                          onTap: onOpen,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 48),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              widthFactor: 1,
                              heightFactor: 1,
                              child: Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.bold,
                                  color: palette.listText,
                                ),
                              ),
                            ),
                          ),
                        ),
                  signs: [if (hasWords) sign, if (needsMicrophone) microphone],
                  gapSign: isTyping && !hasWords
                      ? EncryptionSign(
                          state: state,
                          onTap: () => showWhoIsHere(context),
                          isSmall: true,
                        )
                      : null,
                  talk: hasTalk
                      ? TalkButton(
                          voice: voice,
                          state: state,
                          refusal: isJoining
                              ? 'You can talk once this is done'
                              : maySpeak
                              ? null
                              : session.muteReason(channel),
                          height: isTyping || !isCallOpen
                              ? 48
                              : isLarge
                              ? 64
                              : 80,
                        )
                      : null,
                  buttons: [
                    for (final control in controls)
                      if (!control.isLeave) button(control),
                    // Nothing of it is for a guest.
                    if (!session.isGuest) more,
                    for (final control in controls)
                      if (control.isLeave) button(control),
                  ],
                ),
              );
            },
          );
        }
        if (isTyping || isLow) {
          final isLong =
              isIn &&
              !isTyping &&
              !isLarge &&
              MediaQuery.sizeOf(context).width >= 640;
          // Beside the buttons, such words would get one to a line.
          final isSignAbove = isRoomy && !isLong;
          final signs = [
            if (isRoomy && !isTyping) ?sleeps,
            if (!isTyping && !isLong)
              Row(
                spacing: 8,
                children: [
                  Expanded(child: isIn ? microphone : name),
                  ?more,
                ],
              ),
            WhoSign(checks: session.codeChecks),
            cameraProblems,
            if (!isTyping) ...[?night, ?ownSigns, ?question],
            if (isSeen && !hasButtons) SeenSign(session: session),
            if (backgroundNote.hasNews) backgroundNote,
            if (isIn &&
                isTyping &&
                (!maySpeak ||
                    state.microphoneProblem != null ||
                    MicrophoneSign.isSilent(state)))
              microphone,
            if (isIn) opens(HeardByViewers(session: session)),
            ?reading,
            ProgramNews(session: session),
            ArrivalNews(checks: session.codeChecks),
            if (!isTyping)
              Wrap(
                spacing: 16,
                children: [
                  ?started,
                  ?music,
                  ?whisperReady,
                  ?prioritySign,
                  ?timer,
                ],
              ),
          ];
          // Above the keyboard, the rest shares a small part of the screen.
          final isOneScroll = isRoomy && isTyping;
          Widget scrolled(double part, List<Widget> children) => ConstrainedBox(
            constraints: BoxConstraints(maxHeight: height * part),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: children,
              ),
            ),
          );
          return _CallPanel(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (isOneScroll) ...[
                  sign,
                  scrolled(0.2, [
                    if (isLastMinute) sleepNews,
                    ?phone,
                    ?recorded,
                    ?above,
                    ...signs,
                  ]),
                ] else ...[
                  if (isLastMinute) sleepNews,
                  ?phone,
                  ?recorded,
                  ?above,
                  if (!isTyping && !isRoomy) ?sleeps,
                ],
                if (!isTyping)
                  ...shares
                else if (calls.streaming.state.value.isOn)
                  StreamingPanel(session: session),
                ?readyCheck,
                if (isSignAbove && !isOneScroll) sign,
                Row(
                  spacing: isLong ? 12 : 4,
                  children: [
                    Expanded(
                      child: Row(
                        spacing: 16,
                        children: [
                          if (isLong) Flexible(child: name),
                          if (!isSignAbove) Flexible(child: sign),
                          if (isLong) Flexible(child: microphone),
                        ],
                      ),
                    ),
                    if (isLong) ?more,
                    for (final button in buttons)
                      SizedBox(width: 48, child: button),
                  ],
                ),
                if (!isRoomy)
                  ...signs
                else if (!isOneScroll)
                  scrolled(0.2, signs),
              ],
            ),
          );
        }
        final perRow = palette.hasLines ? 2 : buttons.length;
        final seenLine = isSeen && isPhone
            ? SeenLine(session: session, onStop: actions.stopCamera)
            : null;
        final questions = [?readyCheck, ?question];
        final panels = [
          ?phone,
          if (whispers case final whispers? when whispers.held != null)
            WhisperPanel(whispers: whispers, session: session),
          // Never out of sight.
          if (!isRoomy) ?recorded,
          if (backgroundNote.hasNews) backgroundNote,
          ...shares,
          // On a phone, large text leaves no room outside of what scrolls.
          if (!isPhone) ...[...questions, ?trouble],
        ];
        final roomyPart = switch ((isPhone, recorded == null)) {
          (true, true) => 0.22,
          (true, false) => 0.18,
          (false, true) => 0.45,
          (false, false) => 0.32,
        };
        // How high everything but the buttons may be together, where little fits.
        final isSideways = !isPhone && height < 480;
        final scrolled = isRoomy && !isSideways
            ? height * roomyPart
            : isLarge && !isPhone && !isRoomy
            ? max(80.0, height * 0.4)
            : isSideways
            ? max(80.0, height - (sends.isEmpty ? 230 : 290))
            : null;
        return _CallPanel(
          padding: const EdgeInsets.all(14),
          // Beside the buttons, large text would get one word to a line.
          child: isTitleAbove
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 10,
                  children: [
                    if (isLastMinute) sleepNews,
                    ?recorded,
                    ...shares,
                    ?readyCheck,
                    ?question,
                    ?seenLine,
                    ?above,
                    ?sleeps,
                    ?started,
                    ?phone,
                    ?ownSigns,
                    ?trouble,
                    Column(
                      children: [
                        ?timer,
                        Row(
                          spacing: 8,
                          children: [
                            Expanded(child: name),
                            ?more,
                          ],
                        ),
                        Row(
                          spacing: 8,
                          children: [
                            Expanded(child: about),
                            for (final button in buttons)
                              SizedBox(
                                // "/deafen" is longer than "Deafen".
                                width: palette.hasLines ? 70 : 66,
                                child: button,
                              ),
                          ],
                        ),
                      ],
                    ),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 12,
                  children: [
                    if (isSignFixed) sign,
                    if (isRoomy) ?recorded,
                    if (scrolled case final height?)
                      // The buttons stay in view, and the rest scrolls.
                      ConstrainedBox(
                        constraints: BoxConstraints(maxHeight: height),
                        child: MoreBelow(
                          background: palette.bar,
                          builder: (scroll) => SingleChildScrollView(
                            controller: scroll,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              spacing: 12,
                              children: [
                                if (isLastMinute) sleepNews,
                                if (isPhone) ?trouble,
                                about,
                                ...panels,
                                if (isPhone) ...questions,
                              ],
                            ),
                          ),
                        ),
                      )
                    else if (isPhone) ...[
                      if (isLastMinute) sleepNews,
                      // The channel above needs some of the screen too.
                      ConstrainedBox(
                        constraints: BoxConstraints(maxHeight: height * 0.22),
                        child: SingleChildScrollView(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            spacing: 12,
                            children: [?trouble, about],
                          ),
                        ),
                      ),
                      ...panels,
                      if (questions.isNotEmpty)
                        ConstrainedBox(
                          constraints: BoxConstraints(maxHeight: height * 0.22),
                          child: SingleChildScrollView(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              spacing: 12,
                              children: questions,
                            ),
                          ),
                        ),
                    ] else ...[
                      if (isLastMinute) sleepNews,
                      // The channels above need some of the window too.
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxHeight: MediaQuery.sizeOf(context).height * 0.4,
                        ),
                        child: SingleChildScrollView(child: about),
                      ),
                      ...panels,
                    ],
                    ?seenLine,
                    ?above,
                    if (sends.isNotEmpty)
                      Row(
                        spacing: 6,
                        children: [
                          for (final button in sends) Expanded(child: button),
                        ],
                      ),
                    // Two in a row leave room for the words of commands.
                    for (var at = 0; at < buttons.length; at += perRow)
                      Row(
                        spacing: 6,
                        children: [
                          for (final button in buttons.skip(at).take(perRow))
                            Expanded(child: button),
                        ],
                      ),
                  ],
                ),
        );
      },
    );
  }
}

/// The name of the [PhoneSheet] that "More" opens.
const _moreSheet = 'more for this call';

/// Whether [control] begins or ends sending a picture.
bool _sendsPicture(CallControl control) =>
    !control.isLeave &&
    const {'camera', 'camera off', 'share', 'stop'}.contains(control.command);

class _CallPanel extends StatelessWidget {
  const _CallPanel({required this.padding, required this.child});

  final EdgeInsets padding;
  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    explicitChildNodes: true,
    label: 'Your call',
    child: Material(
      color: context.palette.bar,
      child: Padding(padding: padding, child: child),
    ),
  );
}

/// Opens the menu with everything else to do in a call.
class _MoreButton extends StatelessWidget {
  const _MoreButton(this.entries);

  final List<MoreEntry> entries;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return MenuAnchor(
      // Beside the button, so that it does not cover the one to leave.
      style: const MenuStyle(alignment: AlignmentDirectional.topEnd),
      menuChildren: [
        for (final entry in entries)
          Semantics(
            toggled: entry.isOn,
            child: MenuItemButton(
              leadingIcon: Icon(entry.icon),
              trailingIcon: switch (entry.trailing) {
                final text? => Text(text),
                null => null,
              },
              onPressed: entry.onTap,
              child: Text(entry.text),
            ),
          ),
      ],
      builder: (context, menu, _) => FilledButton.icon(
        style: FilledButton.styleFrom(
          backgroundColor: palette.selection,
          foregroundColor: palette.listText,
          padding: const EdgeInsets.symmetric(horizontal: 12),
        ),
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
        icon: const Icon(Icons.more_horiz, size: 18),
        label: const Text('More', semanticsLabel: 'More for this call'),
      ),
    );
  }
}

/// Says whether others hear this device now, and if not, what it takes.
class MicrophoneSign extends StatelessWidget {
  const MicrophoneSign({
    super.key,
    required this.voice,
    required this.state,
    this.isCallOpen = true,
    this.isStillMuted = false,
  });

  final VoiceInput voice;
  final CallState state;
  final bool isCallOpen;

  /// Whether they have just come back from a break, which leaves them muted.
  final bool isStillMuted;

  static const noSound = 'Your microphone gives no sound';

  /// It changes with [voice] and with [state].
  String get words {
    if (state.microphoneProblem case final problem?) return problem.short;
    if (state.isChecking) return 'Muted during the check';
    if (state.isMuted) {
      if (voice.mutedBecause case final why?) return 'Muted, because $why';
      return isStillMuted ? 'You are still muted' : 'You are muted';
    }
    if (isSilent(state)) return noSound;
    if (state.isMicrophoneOpen) return 'Others hear you';
    final settings = voice.settings;
    if (settings.mode == VoiceMode.voiceActivation) {
      return 'Opens when you speak';
    }
    if (voice.usesButton) {
      return isCallOpen ? 'Hold to talk' : 'Open the call to talk';
    }
    final key = settings.talkKey;
    if (key == null) return 'Choose a key to talk in the settings';
    return switch (voice.keyResult) {
      null => 'Getting your talk key ready',
      Watching(:final chosenByDesktop) =>
        'Hold ${chosenByDesktop ?? key.label} to talk',
      _ => 'Your talk key does not work. See the settings',
    };
  }

  static bool isSilent(CallState state) =>
      state.people.any((person) => person.isMe && person.isSilent);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: voice,
    builder: (context, _) {
      final now = _line(
        context,
        words,
        isOpen: state.isMicrophoneOpen && !state.isMuted && !isSilent(state),
      );
      if (!voice.usesButton) return now;
      // Keeps the room of the longest, or the button to talk would move under the finger
      // when this changes.
      return IndexedStack(
        children: [
          now,
          _line(context, 'Others hear you', isOpen: true),
          _line(context, 'You are muted', isOpen: false),
        ],
      );
    },
  );

  Widget _line(BuildContext context, String text, {required bool isOpen}) {
    final palette = context.palette;
    final colour = isOpen ? palette.listAccent : palette.listText;
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        Icon(
          isOpen
              ? Icons.mic
              : state.isOnlyListening
              ? Icons.headset_outlined
              : Icons.mic_off_outlined,
          size: 16,
          color: colour,
        ),
        Flexible(
          child: Text(
            text,
            style: TextStyle(
              fontSize: 14,
              color: colour,
              fontWeight: isOpen ? FontWeight.bold : null,
            ),
          ),
        ),
      ],
    );
  }
}

/// One of [callControls] as the normal view draws it.
class CallButton extends StatelessWidget {
  const CallButton(
    this.control, {
    super.key,
    this.isIconOnly = false,
    this.isLine = false,
    this.isBeside = false,
    this.isOpen = false,
  });

  final CallControl control;

  /// Whether the words stand beside the icon with large text too, in a wide button.
  final bool isBeside;

  /// Whether what the button opens is open. Then it has a ring.
  final bool isOpen;

  /// The words then show on hover.
  final bool isIconOnly;

  /// Whether the words stand beside the icon, unless large text needs all the width.
  final bool isLine;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final (:icon, :text, :command, :label, :isOn, :isLeave, :isTaken, :onTap) =
        control;
    final (back, front) = isLeave
        ? (palette.leave, palette.onLeave)
        : isOn
        ? (palette.accent, palette.onAccent)
        : (palette.selection, palette.listText);
    Widget drawn(double size, [String? label]) => isTaken
        ? TakenIcon(
            icon,
            size: size,
            colour: palette.listDanger,
            semanticLabel: label,
          )
        : Icon(icon, size: size, semanticLabel: label);
    final button = FilledButton(
      style: FilledButton.styleFrom(
        backgroundColor: back,
        foregroundColor: front,
        disabledBackgroundColor: Colors.transparent,
        disabledForegroundColor: isTaken
            ? palette.listDanger
            : palette.listMuted,
        side: isOpen
            ? BorderSide(color: palette.listAccent, width: 2)
            : onTap == null
            ? BorderSide(color: palette.selection)
            : null,
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 6),
        minimumSize: isIconOnly
            ? const Size(44, 44)
            : Size(48, isLine ? 36 : 52),
      ),
      onPressed: onTap,
      child: isIconOnly
          ? drawn(24, label ?? text)
          : Flex(
              direction: isBeside || isLine && !hasLargeText(context)
                  ? Axis.horizontal
                  : Axis.vertical,
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              spacing: isBeside || isLine ? 4 : 0,
              children: [
                if (!palette.hasLines) drawn(20),
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      // As it is typed.
                      palette.hasLines ? '/$command' : text,
                      semanticsLabel: label ?? text,
                      maxLines: 1,
                      style: palette.hasLines
                          ? TextStyle(
                              fontSize: 15,
                              decoration:
                                  isTaken && SignShapes.hasSecondIn(context)
                                  ? TextDecoration.lineThrough
                                  : null,
                            )
                          : const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.normal,
                            ),
                    ),
                  ),
                ),
              ],
            ),
    );
    // Whoever can't press it wants to know why.
    final isRefused = onTap == null && isLine && label != null;
    if (!isIconOnly && !isRefused) return button;
    return Tooltip(
      message: label ?? text,
      excludeFromSemantics: true,
      child: button,
    );
  }
}
