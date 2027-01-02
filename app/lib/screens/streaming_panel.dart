import 'package:material_ui/material_ui.dart';

import '../call/stream_details.dart';
import '../call/streaming.dart';
import '../call_activities/call_activities.dart';
import '../predictions/prediction_places.dart';
import '../pointing/own_pointing.dart';
import '../state/session.dart';
import '../state/streams.dart';
import '../stream_details/sending_rate.dart';
import '../stream_details/stream_details_button.dart';
import '../stream_reactions/own_reactions.dart';
import '../theme/palette.dart';
import '../ui/share_dialog.dart' show encodingInWords;
import '../pause_card/card_controls.dart';
import 'call_bar.dart';
import 'call_places.dart';
import 'encryption_sign.dart';
import 'join_call.dart';
import 'own_preview.dart';
import 'panel_question.dart';
import 'share_viewers.dart';
import 'stream_microphone.dart';
import 'watch_parts.dart';

/// Stands in the call panel, or in place of it, while this device streams.
class StreamingPanel extends StatelessWidget {
  const StreamingPanel({super.key, required this.session});

  final Session session;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      session.calls.streaming.state,
      session.calls.watching.state,
      session.calls.viewerVoice.state,
      session.predictions,
    ]),
    builder: (context, _) {
      final streaming = session.calls.streaming;
      final state = streaming.state.value;
      if (!state.isOn) return const SizedBox.shrink();
      final palette = context.palette;
      final channel = session.loadedChannel(state.channelId!);
      final stream = session.streams.find(state.streamId ?? '');
      final viewers = session.calls.watching.state.value.own?.viewers.length;
      final isInCall = session.callChannel != null;
      final prediction = (
        channelId: state.channelId!,
        streamId: state.streamId,
      );
      final status = switch (state.phase) {
        StreamPhase.starting => 'Starting',
        StreamPhase.reconnecting => 'Reconnecting',
        _ => state.isEncrypted ? 'Encrypted' : 'Checking encryption',
      };
      // Before that, it can still change what sends the picture.
      final isMeasured = state.phase != StreamPhase.starting;
      Stream<StreamDetails?>? measure() =>
          streaming.measure(every: const Duration(seconds: 1));
      final isSafe = state.phase == StreamPhase.live && state.isEncrypted;
      Widget button(IconData icon, String text, VoidCallback onPressed) =>
          Expanded(
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: palette.selection,
                foregroundColor: palette.listText,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                minimumSize: const Size(48, 44),
              ),
              onPressed: onPressed,
              icon: Icon(icon, size: 18),
              label: Text(text, textAlign: TextAlign.center),
            ),
          );
      final stop = FilledButton.icon(
        style: FilledButton.styleFrom(
          backgroundColor: palette.leave,
          foregroundColor: palette.onLeave,
          minimumSize: const Size(48, 48),
        ),
        onPressed: () => attemptCall(context, streaming.stop),
        icon: const Icon(Icons.stop_outlined, size: 18),
        label: const Text('Stop streaming'),
      );
      final content = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          Row(
            spacing: 8,
            children: [
              Icon(Icons.podcasts, size: 18, color: palette.listAccent),
              Expanded(
                child: Text(
                  'You are streaming',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                    color: palette.listAccent,
                  ),
                ),
              ),
              if (isMeasured)
                StreamDetailsButton(
                  sharer: null,
                  colour: palette.listText,
                  isSmall: Theme.of(context).platform != TargetPlatform.android,
                  // "Encrypted" and "Stop streaming" are below.
                  isAbove: true,
                  measure: measure,
                  viewers: StreamViewers(
                    session: session,
                    viewersNow: () =>
                        session.calls.watching.state.value.own?.viewers ??
                        const [],
                  ),
                ),
            ],
          ),
          // About the picture only. The chat is not encrypted, so this never stands there.
          Row(
            spacing: 6,
            children: [
              if (isSafe)
                Icon(Icons.lock_outline, size: 16, color: palette.listText)
              else
                CheckingRing(colour: palette.listText, size: 16),
              Flexible(
                child: Text(
                  status,
                  style: TextStyle(fontSize: 14, color: palette.listText),
                ),
              ),
            ],
          ),
          if (state.isHeld)
            PanelQuestion(
              title: 'Your screen is covered',
              text: 'Your phone rang. Viewers see "Paused" and no picture.',
              buttons: [
                FilledButton(
                  onPressed: session.calls.goOnSharing,
                  child: const Text('Go on'),
                ),
              ],
            ),
          OwnPointing(
            watching: session.calls.watching,
            hasPreview: hasOwnPreview(session),
            child: OwnPreview(session: session),
          ),
          OwnReactions(session: session),
          // In a call, both stand there.
          if (!isInCall) ...[
            if (PredictionPanel.isNeeded(session, prediction))
              PredictionPanel(session: session, place: prediction),
            ActivitiesButton.besideStream(session: session),
          ],
          Text(
            [
              [
                if (stream != null) streamTitle(stream),
                if (channel != null) 'in ${channel.name}',
              ].join(', '),
              if (state.hasSound) 'Viewers hear your sound',
              if (!isInCall)
                session.calls.viewerVoice.state.value.isOn
                    ? 'You are not in voice'
                    : 'You are not in voice, and your microphone is off',
            ].where((one) => one.isNotEmpty).map((one) => '$one.').join(' '),
            style: TextStyle(fontSize: 14, color: palette.listMuted),
          ),
          if (state.encoder case final encoder?)
            Text(
              encodingInWords(encoder, state.format),
              style: TextStyle(fontSize: 14, color: palette.listMuted),
            ),
          if (state.soundNotice case final notice?)
            Semantics(
              liveRegion: true,
              child: Text(
                notice,
                style: TextStyle(fontSize: 14, color: palette.listText),
              ),
            ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (isMeasured)
                SendingRate(
                  key: ValueKey(state.streamId),
                  measure: measure,
                  gap: 10,
                ),
              StreamMicrophone(session: session),
            ],
          ),
          Row(
            spacing: 8,
            children: [
              if (viewers != null)
                button(
                  Icons.visibility_outlined,
                  viewersInWords(viewers),
                  () => showOwnViewers(context),
                ),
              if (stream != null)
                button(
                  Icons.chat_bubble_outline,
                  'Chat',
                  () => CallPlaces.of(context).openStream(stream.id),
                ),
            ],
          ),
          if (!isInCall && channel != null && session.canJoin(channel))
            Row(
              children: [
                button(
                  Icons.volume_up_outlined,
                  'Join voice',
                  () => joinCall(context, session, channel),
                ),
              ],
            ),
          CardControls(
            session: session,
            settings: CallPlaces.of(context).settings,
          ),
          stop,
        ],
      );
      return Semantics(
        container: true,
        explicitChildNodes: true,
        label: 'Your stream',
        child: isInCall
            ? Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  border: Border.all(color: palette.listAccent),
                  borderRadius: palette.corners,
                ),
                child: content,
              )
            : Material(
                color: palette.bar,
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: content,
                ),
              ),
      );
    },
  );
}
