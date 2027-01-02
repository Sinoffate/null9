import '../api/models.dart';
import '../api/null9_api.dart';
import '../state/session.dart';
import '../state/timeline.dart';

/// What someone without a keyboard can say in the chat of a stream.
const readyAnswers = ['Nice!', 'Ha!', 'One moment', 'On my way', 'Good night'];

/// Whether this person may write in the chat of [stream].
bool maySay(Session session, Message stream) {
  final channel = session.loadedChannel(stream.channelId);
  return stream.streamEndedAt == null &&
      session.server?.timedOutUntil == null &&
      (channel?.may('send_messages') ?? false);
}

/// Writes [words] there. Answers with what went wrong, if anything did.
Future<String?> say(Session session, Message stream, String words) async {
  try {
    await session.api.send(
      stream.channelId,
      body: words,
      nonce: PendingMessage.newNonce(),
      threadRootId: stream.id,
      fileIds: const [],
    );
    return null;
  } on ApiException catch (error) {
    return error.message;
  }
}
