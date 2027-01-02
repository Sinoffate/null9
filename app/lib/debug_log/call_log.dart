import '../call/call_details.dart';
import '../call/call_service.dart';
import '../call/share_support.dart';
import 'call_entries.dart';
import 'debug_log.dart';

/// Writes down how calls go, by watching what the rest of the app sees of them. So nothing
/// that handles sound or keys has to know about the log.
class CallLog {
  CallLog(this._calls, this._log) {
    _calls.state.addListener(_look);
    _calls.connection.addListener(_measure);
  }

  final CallService _calls;
  final DebugLog _log;
  final _inPhase = Stopwatch()..start();

  CallPhase _phase = CallPhase.idle;
  NotPrivate? _notPrivate = NotPrivate.agreeing;
  MicrophoneProblem? _microphone;
  ({ShareEncoder? encoder, FormatInUse? format, bool hasSound})? _share;
  CallProblem? _problem;

  void _look() {
    final now = _calls.state.value;
    if (now.phase != _phase) {
      _log.add(CallEntry(now, after: _inPhase.elapsed));
      _phase = now.phase;
      _inPhase.reset();
      if (_phase == CallPhase.idle) _forget();
    }
    if (_phase == CallPhase.idle) return;
    if (now.notPrivate != _notPrivate) {
      _notPrivate = now.notPrivate;
      _log.add(CallPrivacyEntry(_notPrivate));
    }
    if (now.microphoneProblem != _microphone) {
      _microphone = now.microphoneProblem;
      _log.add(MicrophoneEntry(_microphone));
    }
    final share = now.shares.any((share) => share.isMine)
        ? (
            encoder: now.shareEncoder,
            format: now.shareFormat,
            hasSound: now.isSharingSound,
          )
        : null;
    if (share != _share) {
      _share = share;
      _log.add(
        ShareEntry(
          isSharing: share != null,
          encoder: share?.encoder,
          format: share?.format,
          hasSound: share?.hasSound ?? false,
          endedByItself: share == null && now.shareNotice != null,
        ),
      );
    }
  }

  void _forget() {
    _notPrivate = NotPrivate.agreeing;
    _microphone = null;
    _share = null;
    _problem = null;
  }

  void _measure() {
    final details = _calls.connection.value;
    if (details == null || details.problem == _problem) return;
    _problem = details.problem;
    _log.add(CallQualityEntry(details));
  }

  void dispose() {
    _calls.state.removeListener(_look);
    _calls.connection.removeListener(_measure);
  }
}
