import '../random_id.dart';
import 'player_ask.dart';

/// These are as on the server.
const fewestPlayers = 2, mostPlayers = 25, mostSpotKinds = 10;
const longestGame = 100, longestSpot = 30;

/// How long before its time someone can ask.
const earliestAsk = Duration(days: 7);

enum AskWhen { now, inAnHour, at }

/// A message that asks for players, as someone writes it.
class PlayersDraft {
  String game = '';
  int places = 4;

  /// Empty without spots. [places] does not count then.
  List<NewSpot> spots = const [];

  /// Which of [spots] the person takes.
  int ownSpot = 0;
  AskWhen when = AskWhen.now;

  /// For [AskWhen.at].
  DateTime? at;

  /// Null for a new voice channel.
  String? channelId;

  /// Lets the server recognise the message when it is sent again.
  String nonce = randomId();

  DateTime? startsAt(DateTime now) => switch (when) {
    AskWhen.now => null,
    AskWhen.inAnHour => now.add(const Duration(hours: 1)),
    AskWhen.at => at,
  };

  NewAsk get ask => NewAsk(
    places: places,
    startsAt: startsAt(DateTime.now()),
    channelId: channelId,
    spots: trimmedSpots(spots),
    ownSpot: ownSpot,
  );
}

List<NewSpot> trimmedSpots(List<NewSpot> spots) => [
  for (final (:id, :name, :places) in spots)
    (id: id, name: name.trim(), places: places),
];

int sumOf(List<NewSpot> spots) =>
    spots.fold(0, (sum, spot) => sum + spot.places);

/// Why [spots] can't be saved, or null. [most] is how many people fit. One without a name says
/// nothing, because it is still being written.
String? spotsProblem(List<NewSpot> spots, {required int most, int least = 1}) {
  final names = [
    for (final spot in trimmedSpots(spots))
      if (spot.name.isNotEmpty) spot.name.toLowerCase(),
  ];
  if (names.toSet().length < names.length) {
    return 'Two spots have the same name.';
  }
  final sum = sumOf(spots);
  if (sum > most) return 'That is more than $most people.';
  if (sum < least) return 'At least $least people play, with you.';
  return null;
}

bool areNamed(List<NewSpot> spots) =>
    spots.every((spot) => spot.name.trim().isNotEmpty);
