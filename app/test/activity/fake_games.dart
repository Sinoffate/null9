import 'package:null9/activity/game_door.dart';
import 'package:null9/activity/game_sharing.dart';
import 'package:null9/activity/installed_games.dart';
import 'package:null9/state/settings.dart';

const hills = Game.inFolder('Hollow Hills', '/games/hills');
const trains = Game.inFolder('Tiny Trains', '/games/trains');

/// A computer with two games on it.
class FakeGames {
  final door = FakeDoor();
  List<Game> installed = [trains, hills];
  Map<int, String> programs = {};
  int looks = 0;

  GameSharing sharing(Settings settings) => GameSharing(
    settings,
    door: door,
    findGames: () async => [...installed],
    findPrograms: () async {
      looks++;
      return {...programs};
    },
  );
}

class FakeDoor implements GameDoor {
  /// Set while it is open.
  OnDetails? say;

  @override
  Future<void> open(OnDetails onDetails) async => say = onDetails;

  @override
  Future<void> close() async => say = null;
}
