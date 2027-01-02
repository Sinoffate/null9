import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/players/player_ask.dart';
import 'package:null9/players/players_api.dart';

/// Messages that ask for players, as far as a server would change them for one person.
class FakePlayers implements PlayersApi {
  FakePlayers({
    required this.check,
    required this.ownId,
    required this.change,
    required this.nameOf,
  });

  /// Writes it down, or throws.
  final void Function(String what) check;
  final String Function() ownId;

  /// Gives the message again, with what is in [asks] now.
  final Message Function(String messageId) change;
  final String Function(String userId) nameOf;

  /// By message.
  final asks = <String, PlayerAsk>{};
  List<SpotSet> sets = [];

  Player person(String id) => (id: id, name: nameOf(id));

  /// The ask of a message that someone sends.
  void add(String messageId, String game, NewAsk ask, {required String by}) {
    final spots = [
      for (final (at, spot) in ask.spots.indexed)
        Spot(
          id: 'spot$at',
          name: spot.name,
          places: spot.places,
          people: [if (at == ask.ownSpot) person(by)],
        ),
    ];
    asks[messageId] = PlayerAsk(
      game: game,
      places: spots.isEmpty
          ? ask.places
          : spots.fold(0, (sum, spot) => sum + spot.places),
      startsAt: ask.startsAt,
      endsAt: (ask.startsAt ?? DateTime.now()).add(const Duration(hours: 4)),
      isNewChannel: ask.channelId == null,
      channelId: ask.channelId,
      people: [person(by)],
      spots: spots.isEmpty ? null : spots,
      isMine: by == ownId(),
    );
  }

  /// Puts [people] in, or changes the state.
  Message set(
    String messageId, {
    List<String>? people,
    AskState? state,
    String? channelId,
    List<Spot>? spots,
    List<String>? standingByAny,
    bool? needsChannel,
    bool? mayJoin,
  }) {
    final old = asks[messageId]!;
    final now = people?.map(person).toList() ?? old.people;
    asks[messageId] = PlayerAsk(
      game: old.game,
      places: old.places,
      startsAt: old.startsAt,
      endsAt: old.endsAt,
      state: state ?? old.state,
      startedAt: state == AskState.started ? DateTime.now() : old.startedAt,
      isNewChannel: old.isNewChannel,
      needsChannel: needsChannel ?? old.needsChannel,
      people: now,
      spots: spots ?? old.spots,
      standingByAny: standingByAny?.map(person).toList() ?? old.standingByAny,
      isMine: now.any((one) => one.id == ownId()),
      mayJoin: mayJoin ?? old.mayJoin,
      channelId: channelId ?? old.channelId,
    );
    return change(messageId);
  }

  List<Spot> _moved(List<Spot> spots, String? to) => [
    for (final spot in spots)
      Spot(
        id: spot.id,
        name: spot.name,
        places: spot.places,
        people: [
          for (final one in spot.people)
            if (one.id != ownId()) one,
          if (spot.id == to) person(ownId()),
        ],
        standingBy: spot.standingBy,
      ),
  ];

  @override
  Future<Message> answer(
    String messageId, {
    required bool isIn,
    String? spotId,
  }) async {
    check('players $messageId $isIn${spotId == null ? '' : ' $spotId'}');
    final ask = asks[messageId]!;
    final spot = ask.spots?.where((one) => one.id == spotId).firstOrNull;
    if (isIn && (spot?.isFull ?? ask.isFull)) {
      throw const ApiException(ApiProblem.full, 'That spot is taken.');
    }
    return set(
      messageId,
      people: [
        for (final one in ask.people)
          if (one.id != ownId()) one.id,
        if (isIn) ownId(),
      ],
      spots: ask.spots == null
          ? null
          : _moved(ask.spots!, isIn ? spotId : null),
    );
  }

  @override
  Future<Message> start(String messageId, {String? channelId}) async {
    check('start $messageId $channelId');
    return set(messageId, state: AskState.started, channelId: channelId);
  }

  @override
  Future<Message> takeBack(String messageId) async {
    check('take back $messageId');
    return set(messageId, state: AskState.takenBack);
  }

  @override
  Future<Message> changeSpots(String messageId, List<NewSpot> spots) async {
    check('spots $messageId ${described(spots)}');
    final old = asks[messageId]!.spots!;
    return set(
      messageId,
      spots: [
        for (final (at, spot) in spots.indexed)
          Spot(
            id: spot.id ?? 'new$at',
            name: spot.name,
            places: spot.places,
            people:
                old.where((one) => one.id == spot.id).firstOrNull?.people ??
                const [],
          ),
      ],
    );
  }

  @override
  Future<Message> standBy(
    String messageId, {
    required bool isOn,
    String? spotId,
  }) async {
    check('stand by $messageId $isOn $spotId');
    return set(
      messageId,
      standingByAny: [if (isOn && spotId == null) ownId()],
      spots: [
        for (final spot in asks[messageId]!.spots!)
          Spot(
            id: spot.id,
            name: spot.name,
            places: spot.places,
            people: spot.people,
            standingBy: [if (isOn && spot.id == spotId) person(ownId())],
          ),
      ],
    );
  }

  @override
  Future<List<SpotSet>> spotSets(String serverId) async {
    check('spot sets $serverId');
    return sets;
  }

  @override
  Future<SpotSet> saveSet(
    String serverId, {
    required String game,
    required String name,
    required List<NewSpot> spots,
  }) async {
    check('save set $game, $name: ${described(spots)}');
    final saved = SpotSet(
      id: 'set${sets.length}',
      game: game,
      name: name,
      spots: spots,
    );
    sets = [...sets, saved];
    return saved;
  }

  @override
  Future<void> deleteSet(String setId) async {
    check('delete set $setId');
    sets = [
      for (final one in sets)
        if (one.id != setId) one,
    ];
  }

  /// Such as "Healer 2, Tank 1".
  static String described(List<NewSpot> spots) =>
      [for (final spot in spots) '${spot.name} ${spot.places}'].join(', ');
}
