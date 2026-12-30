import '../api/models.dart';
import '../call/call_key_link.dart';
import '../call/call_service.dart';
import '../call/encryption_status.dart';
import '../state/session.dart';
import 'trust_sign.dart';

typedef CallerSign = ({DeviceTrust? trust, bool isBlocked, String words});

/// What stands beside someone in this person's own call. That is about their most
/// doubtful device, because all of them are one row here. Nothing means that nothing was
/// found, and the window about the call has the rest.
CallerSign? callerSignOf(Session session, Channel channel, String userId) {
  if (channel.id != session.callChannel?.id || userId == session.account.id) {
    return null;
  }
  final state = session.calls.state.value;
  // Nothing is known about anyone yet.
  if (state.phase == CallPhase.idle || state.phase == CallPhase.joining) {
    return null;
  }
  final isBlocked = EncryptionStatus.of(state).blocked
      .any((one) => !one.isShare && one.id.split(':').first == userId);
  final checks = session.codeChecks;
  final person = checks.sorted
      .where((person) => person.userId == userId)
      .firstOrNull;
  if (person == null) {
    // Sound can come from someone who never got the keys.
    return (
      trust: null,
      isBlocked: isBlocked,
      words: isBlocked ? soundBlocked : 'Connecting',
    );
  }
  final trust = checks.trustOf(person);
  final hasSign = standsOut(trust);
  if (!hasSign && !isBlocked) return null;
  return (
    trust: hasSign ? trust : null,
    isBlocked: isBlocked,
    words: [
      if (isBlocked) soundBlocked,
      if (hasSign) trustWords(checks, person),
    ].join('. '),
  );
}
