import '../random_id.dart';
import 'free_times.dart';

/// As many days as one question can have.
const mostDays = 14;

/// A question about when people are free that someone is writing.
class FreeDraft {
  String title = '';

  /// Midnight in UTC for each, so that none is longer than another.
  Set<DateTime> days = const {};

  /// Minutes since midnight. An end that is not after the start is on the next day.
  int from = 18 * 60;
  int to = 0;

  /// Lets the server recognise the question when it is sent again.
  String nonce = randomId();

  List<AskedDay> get asked => daysAt(days, from, to);
}
