// ignore_for_file: implementation_imports, invalid_use_of_internal_member
import 'package:livekit_client/livekit_client.dart';
import 'package:livekit_client/src/core/signal_client.dart'
    show SignalClientRequests;
import 'package:livekit_client/src/proto/livekit_models.pb.dart'
    show ParticipantTracks;
import 'package:livekit_client/src/proto/livekit_rtc.pb.dart'
    show UpdateSubscription;

/// Gets back what arrived while the connection was away. Call this once it is back.
///
/// The kit drops such a track, or sets it aside and forgets it. The server thinks that it
/// arrived, so without this nobody hears that person until they join again.
Future<void> recoverLostTracks(
  Room room, {
  required bool Function(RemoteTrackPublication publication) isWanted,
  required bool Function() isCurrent,
}) async {
  // The kit only takes what it set aside once it hears this.
  room.events.emit(RoomConnectedEvent(room: room, metadata: room.metadata));
  // The server may still be sending the rest.
  await Future<void>.delayed(const Duration(seconds: 1));
  if (!isCurrent()) return;
  final lost = [
    for (final person in room.remoteParticipants.values)
      for (final publication in person.trackPublications.values)
        if (publication.track == null && isWanted(publication)) publication,
  ];
  if (lost.isEmpty) return;
  _setReceiving(room, lost, isOn: false);
  // Right after each other, the server could take both for no change.
  await Future<void>.delayed(const Duration(milliseconds: 300));
  if (isCurrent()) _setReceiving(room, lost, isOn: true);
}

/// As [RemoteTrackPublication.subscribe] and its opposite do. Those refuse for a track
/// that never arrived.
void _setReceiving(
  Room room,
  List<RemoteTrackPublication> publications, {
  required bool isOn,
}) => room.engine.signalClient.sendUpdateSubscription(
  UpdateSubscription(
    participantTracks: [
      for (final publication in publications)
        ParticipantTracks(
          participantSid: publication.participant.sid,
          trackSids: [publication.sid],
        ),
    ],
    trackSids: [for (final publication in publications) publication.sid],
    subscribe: isOn,
  ),
);
