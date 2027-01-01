import '../api/models.dart';
import '../random_id.dart';

/// A poll that someone is making.
class PollDraft {
  String question = '';
  List<String> answers = const ['', ''];
  bool several = false;
  int minutes = 24 * 60;

  /// Lets the server recognise the poll when it is sent again.
  String nonce = randomId();

  /// The answers that have a text.
  List<String> get _written => [
    for (final answer in answers)
      if (answer.trim().isNotEmpty) answer.trim(),
  ];

  bool get hasTwins => _written.toSet().length < _written.length;

  bool get isReady =>
      question.trim().isNotEmpty && _written.length >= 2 && !hasTwins;

  NewPoll get poll => (answers: _written, several: several, minutes: minutes);
}
