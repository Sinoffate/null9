import 'dart:async';

import 'package:null9/games_in_common/models.dart';
import 'package:null9/games_in_common/steam.dart';

final steamKey = 'A' * 32;
const steamId = '76561190000000001';

/// Steam with one account, which calls its profile "ann".
class FakeSteam implements SteamApi {
  List<SharedGame> games = const [
    SharedGame('Hollow Hills', steamApp: 7),
    SharedGame('Deep Space', steamApp: 8),
  ];
  SteamException? failure;

  /// Holds back every list of games until it completes.
  Completer<void>? hold;

  /// Those for several people.
  Set<int> several = const {};

  /// The games that each question without a key was about.
  final askedAbout = <List<int>>[];

  /// The keys that came with each question.
  final keys = <String>[];

  void _check(String key) {
    keys.add(key);
    if (failure case final failure?) throw failure;
  }

  @override
  Future<List<SharedGame>> gamesOf(
    String steamId, {
    required String key,
  }) async {
    _check(key);
    await hold?.future;
    return [...games];
  }

  @override
  Future<Set<int>> forSeveral(List<int> games) async {
    askedAbout.add(games);
    if (failure case final failure?) throw failure;
    await hold?.future;
    return several.intersection({...games});
  }

  @override
  Future<String> idOf(String name, {required String key}) async {
    _check(key);
    return name == 'ann' ? steamId : throw SteamException.unknownProfile;
  }
}
