// The kit switches incoming tracks on by itself. Stopping that needs parts that
// it keeps for itself.
// ignore_for_file: implementation_imports, invalid_use_of_internal_member

import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:flutter_webrtc/src/native/media_stream_track_impl.dart';
import 'package:flutter_webrtc/src/native/rtc_peerconnection_impl.dart';

import 'allowed_codecs.dart';
import 'call_network.dart';
import 'constant_bitrate.dart';
import 'resending.dart';
import 'steady_recording.dart';

/// Sound or a picture from someone else. Only [isOpen] can switch it on.
class IncomingTrack extends MediaStreamTrackNative {
  IncomingTrack._(rtc.MediaStreamTrack track, String connection)
    : super(track.id!, track.label!, track.kind!, false, connection);

  bool get isOpen => enabled;
  set isOpen(bool isOpen) => super.enabled = isOpen;

  /// The kit uses this to switch every new track on, so it only closes.
  @override
  set enabled(bool isEnabled) {
    if (!isEnabled) super.enabled = false;
  }
}

/// Makes the connections of one call. On them, everything from others passes
/// through its decryption and starts closed, and everything we send has its
/// encryption before the server hears of it.
class CallConnections {
  CallConnections({required this.decrypt, required this.encrypt});

  /// Puts decryption on a receiver, which keeps it until its connection closes.
  final Future<void> Function(rtc.RTCRtpReceiver receiver) decrypt;

  /// Puts encryption on a sender, before anything is agreed that it could send.
  final Future<void> Function(
    rtc.RTCRtpSender sender,
    rtc.MediaStreamTrack track,
  )
  encrypt;

  /// Whether a picture from others is a share that someone here watches, by the name that the
  /// media server gave it. Only such a picture may come in a newer format than H.264.
  bool Function(String track)? isWatched;

  /// Hears whether a receiver may get a newer format, before it can. It then may hold only
  /// the key of a share that someone watches, so that nothing else is ever decoded there.
  Future<void> Function(rtc.RTCRtpReceiver receiver, bool mayBeNewer)? setNewer;

  /// Runs just before the kit decides whether to use one of the server's addresses.
  void Function()? beforeAddress;

  /// Whether something from others is in stereo, by the name that the media server gave
  /// it. Voices are not.
  bool Function(String track)? isStereo;

  /// What we send in stereo and without pauses, by the media library's names.
  final ownStereoTracks = <String>{};

  /// What else we send without pauses.
  final ownSteadyTracks = <String>{};

  final _ownTracks = <String>{};

  /// Apart from the above and [anyAddress], it does what the kit's own function does.
  Future<rtc.RTCPeerConnection> connect(
    Map<String, dynamic> configuration, [
    Map<String, dynamic> constraints = const {},
  ]) async {
    final made = await rtc.WebRTC.invokeMethod('createPeerConnection', {
      'configuration': {...anyAddress, ...configuration},
      'constraints': constraints.isEmpty
          ? {
              'mandatory': <String, dynamic>{},
              'optional': [
                {'DtlsSrtpKeyAgreement': true},
              ],
            }
          : constraints,
    });
    return _Connection(made['peerConnectionId'] as String, configuration, this);
  }
}

/// Checks and prepares what the server offers before the app answers. Sound and
/// pictures start only once it does.
class _Connection extends RTCPeerConnectionNative {
  _Connection(this._id, Map<String, dynamic> configuration, this._call)
    // The kit's parameter is private there, so it can't be a super parameter.
    // ignore: use_super_parameters
    : super(_id, configuration);

  final String _id;
  final CallConnections _call;
  final _tracks = <String, IncomingTrack>{};
  final _decrypted = <String>{};
  Future<void> _lastStep = Future.value();
  bool _isSafe = true;

  /// The parts of the last offer from the server that carry stereo sound.
  Set<String> _stereo = const {};

  Future<void> _lastToSend = Future.value();

  /// Whether something could not be given its encryption.
  bool _isUnprotected = false;

  /// Runs one step at a time, so that an answer never covers something unchecked.
  Future<T> _inTurn<T>(Future<T> Function() step) {
    final result = _lastStep.then((_) {
      if (!_isSafe) throw StateError('The last offer was not safe to use.');
      return step();
    });
    _lastStep = result.then((_) {}, onError: (_) {});
    return result;
  }

  @override
  Future<void> setRemoteDescription(rtc.RTCSessionDescription description) =>
      _inTurn(() => _check(description));

  Future<void> _check(rtc.RTCSessionDescription description) async {
    Future<void> apply(String sdp) => super.setRemoteDescription(
      rtc.RTCSessionDescription(sdp, description.type),
    );
    // The server offers what we receive, and answers about what we send. The app itself never
    // sends a newer format: the share part does, on a connection of its own.
    final newerIn = switch (_call.isWatched) {
      final isWatched?
          when description.type == 'offer' && _call.setNewer != null =>
        placesOfTracks(description.sdp ?? '', isWatched),
      _ => const <int>{},
    };
    final named = withOwnNames(
      withAllowedCodecs(description.sdp ?? '', newerIn: newerIn),
      _id,
    );
    if (description.type != 'offer') {
      final own = (await getLocalDescription())?.sdp ?? '';
      return apply(
        withOwnSettings(
          named,
          own,
          stereo: _call.ownStereoTracks,
          steady: _call.ownSteadyTracks,
        ),
      );
    }
    _stereo = partsOfTracks(
      description.sdp ?? '',
      _call.isStereo ?? (_) => false,
    );

    // A new receiver first gets its decryption and is closed, and only then hears
    // which stream to expect. So this covers any stream that ever reaches it.
    final unnumbered = withoutStreamNumbers(named, except: _decrypted);
    // The names that [withOwnNames] gives.
    final newer = {for (final place in newerIn) '$_id-${place + 1}'};
    for (final receiver in await getReceivers()) {
      if (newer.contains(receiver.track?.id)) {
        await _call.setNewer!(receiver, true);
      }
    }
    await apply(unnumbered);
    // Until all of this has worked, there is no answer.
    _isSafe = false;
    final receivers = await getReceivers();
    if (!areNamesSafe([
      for (final receiver in receivers) receiver.track?.id,
    ], _call._ownTracks)) {
      throw StateError('Two tracks have the same name.');
    }
    for (final receiver in receivers) {
      final track = receiver.track!;
      if (!(_tracks[track.id]?.isOpen ?? false)) track.enabled = false;
      if (_decrypted.add(track.id!)) await _call.decrypt(receiver);
      await _call.setNewer?.call(receiver, newer.contains(track.id));
    }
    if (unnumbered != named) await apply(named);
    _isSafe = true;
  }

  @override
  Future<void> setConfiguration(Map<String, dynamic> configuration) async {
    await super.setConfiguration(configuration);
    await CallNetwork.preferAgain();
  }

  @override
  Future<rtc.RTCSessionDescription?> getRemoteDescription() async {
    final description = await super.getRemoteDescription();
    // The kit asks for this first, and then decides at once.
    _call.beforeAddress?.call();
    return description;
  }

  @override
  Future<rtc.RTCSessionDescription> createAnswer([
    Map<String, dynamic>? constraints,
  ]) => _inTurn(() async {
    final answer = await super.createAnswer(constraints ?? {});
    return rtc.RTCSessionDescription(
      withStereo(answer.sdp ?? '', _stereo.contains),
      answer.type,
    );
  });

  @override
  Future<void> setLocalDescription(rtc.RTCSessionDescription description) =>
      _inTurn(() async {
        await super.setLocalDescription(description);
        // Receivers that ended are gone now, and a new one can get their name.
        final names = {
          for (final receiver in await getReceivers()) receiver.track?.id,
        };
        _decrypted.retainAll(names);
        _tracks.removeWhere((name, _) => !names.contains(name));
      });

  @override
  Future<rtc.RTCRtpTransceiver> addTransceiver({
    rtc.MediaStreamTrack? track,
    rtc.RTCRtpMediaType? kind,
    rtc.RTCRtpTransceiverInit? init,
  }) async {
    Future<rtc.RTCRtpTransceiver> add() =>
        super.addTransceiver(track: track, kind: kind, init: init);
    if (track == null) return add();
    return _addProtected(track, add, (added) => added.sender);
  }

  /// Runs one at a time: adding something to send with its encryption, or making
  /// an offer. So an offer never covers something without encryption.
  Future<T> _sendInTurn<T>(Future<T> Function() step) {
    final result = _lastToSend.then((_) => step());
    _lastToSend = result.then((_) {}, onError: (_) {});
    return result;
  }

  Future<T> _addProtected<T>(
    rtc.MediaStreamTrack track,
    Future<T> Function() add,
    rtc.RTCRtpSender Function(T added) senderOf,
  ) {
    if (track.id case final id?) _call._ownTracks.add(id);
    return _sendInTurn(() async {
      final wasUnprotected = _isUnprotected;
      // Stays so if anything here fails.
      _isUnprotected = true;
      final added = await add();
      await _call.encrypt(senderOf(added), track);
      _isUnprotected = wasUnprotected;
      return added;
    });
  }

  @override
  Future<rtc.RTCSessionDescription> createOffer([
    Map<String, dynamic>? constraints,
  ]) => _sendInTurn(() async {
    if (_isUnprotected) {
      throw StateError('Something would go out unencrypted.');
    }
    final offer = await super.createOffer(constraints ?? {});
    final sdp = withAllowedCodecs(offer.sdp ?? '');
    return rtc.RTCSessionDescription(
      waitsForResentVoice ? withVoiceResending(sdp) : sdp,
      offer.type,
    );
  });

  @override
  Future<rtc.RTCRtpSender> addTrack(
    rtc.MediaStreamTrack track, [
    rtc.MediaStream? stream,
  ]) => _addProtected(
    track,
    () => super.addTrack(track, stream),
    (sender) => sender,
  );

  @override
  set onTrack(void Function(rtc.RTCTrackEvent event)? listener) {
    super.onTrack = listener == null
        ? null
        : (event) {
            final track = IncomingTrack._(event.track, _id)..isOpen = false;
            _tracks[track.id] = track;
            // The rest of the app only hears of it once its decryption is ready.
            _inTurn(
              () async => listener(
                rtc.RTCTrackEvent(
                  receiver: event.receiver,
                  streams: event.streams,
                  track: track,
                  transceiver: event.transceiver,
                ),
              ),
            ).ignore();
          };
  }
}

/// An offer in which we choose how to tell its tracks apart. Each part of it that
/// carries a track gets a name from [connection] and its place in the offer.
String withOwnNames(String offer, String connection) {
  final track = RegExp(r'^(a=msid:[^ \r]*)[^\r]*');
  // Some servers name the track here too.
  final other = RegExp(r'^a=ssrc:[^ ]* msid:');
  return _eachPart(offer, (part, line) {
    if (other.hasMatch(line)) return null;
    return line.replaceFirstMapped(
      track,
      (match) => '${match[1]} $connection-$part',
    );
  });
}

/// Leaves out which streams to expect, [except] for the tracks with these names.
String withoutStreamNumbers(String offer, {required Set<String> except}) {
  final known = <int>{};
  _eachPart(offer, (part, line) {
    if (line.startsWith('a=msid:') &&
        except.contains(line.trimRight().split(' ').last)) {
      known.add(part);
    }
    return line;
  });
  return _eachPart(
    offer,
    (part, line) =>
        line.startsWith('a=ssrc') && !known.contains(part) ? null : line,
  );
}

/// Changes each line, or drops it for null. Parts are counted from 1, and what
/// comes before them is part 0.
String _eachPart(String offer, String? Function(int part, String line) change) {
  var part = 0;
  return [
    for (final line in offer.split('\n'))
      ?change(line.startsWith('m=') ? ++part : part, line),
  ].join('\n');
}

/// Whether each name points to one track, and to none of [ownTracks]. The media
/// library finds tracks by name.
bool areNamesSafe(Iterable<String?> names, Set<String> ownTracks) {
  final seen = <String>{};
  return names.every(
    (name) =>
        name != null &&
        name.isNotEmpty &&
        !ownTracks.contains(name) &&
        seen.add(name),
  );
}
