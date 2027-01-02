import '../api/models.dart';
import '../state/session.dart';
import '../state/streams.dart';
import 'folded.dart';

/// Somewhere to go from the quick switcher.
sealed class Place {
  const Place({required this.serverId, required this.serverName});

  final String serverId;
  final String serverName;

  /// The same for the same place, also after the app starts again.
  String get key;
  String get name;
}

class ChannelPlace extends Place {
  const ChannelPlace(
    this.channel, {
    required super.serverId,
    required super.serverName,
  });

  final Channel channel;

  static String keyOf(String serverId, String channelId) =>
      'channel/$serverId/$channelId';

  @override
  String get key => keyOf(serverId, channel.id);
  @override
  String get name => channel.name;
}

class StreamPlace extends Place {
  const StreamPlace(
    this.stream, {
    required this.channelName,
    required super.serverId,
    required super.serverName,
  });

  /// The message that its chat hangs from.
  final Message stream;
  final String channelName;

  @override
  String get key => 'stream/$serverId/${stream.id}';
  @override
  String get name => streamTitle(stream);
}

class PersonPlace extends Place {
  const PersonPlace(
    this.person, {
    required super.serverId,
    required super.serverName,
  });

  final Member person;

  @override
  String get key => 'person/$serverId/${person.id}';
  @override
  String get name => person.displayName;
}

/// Everything that this person can go to now, on every server that they are on. It is all in
/// memory already, so this asks the server nothing.
List<Place> placesOf(Session session) => [
  for (final ServerSummary(:id, :name) in session.servers)
    if (session.loadedServer(id) case final server?) ...[
      for (final channel in server.channels)
        ChannelPlace(channel, serverId: id, serverName: name),
      for (final stream in session.streams.of(id)?.running ?? const <Message>[])
        if (server.channels
                .where((channel) => channel.id == stream.channelId)
                .firstOrNull
            case final channel?)
          StreamPlace(
            stream,
            channelName: channel.name,
            serverId: id,
            serverName: name,
          ),
      for (final person in session.membersOn(id))
        if (person.id != session.account.id)
          PersonPlace(person, serverId: id, serverName: name),
    ],
];

/// A place that was found, and where in its name.
typedef FoundPlace = ({Place place, FoldedMatch match});

/// Finds places by a part of their name.
class PlaceFinder {
  /// Names stay the same from one key press to the next, and hardly any is new after a
  /// change.
  final _names = <String, Folded>{};

  Folded _fold(String name) => _names[name] ??= Folded(name);

  /// What to look for when someone typed [text]. Empty for nothing.
  static String queryOf(String text) => Folded(text).text.trim();

  /// Those of [places] with [query] in their name: first the names that begin with it, then
  /// those with a word that does, then all others. Within each, those in [visited] come
  /// first, in that order, and the rest are by name.
  List<FoundPlace> find(
    String query,
    List<Place> places, {
    List<String> visited = const [],
  }) {
    if (query.isEmpty) return const [];
    final turns = {for (final (n, key) in visited.indexed) key: n};
    final found = [
      for (final place in places)
        if (_fold(place.name) case final name)
          if (name.find(query) case final match?)
            (
              place: place,
              match: match,
              turn: turns[place.key] ?? visited.length,
              text: name.text,
            ),
    ];
    found.sort((a, b) {
      for (final order in [
        a.match.rank.compareTo(b.match.rank),
        a.turn.compareTo(b.turn),
        a.text.compareTo(b.text),
        a.place.serverName.compareTo(b.place.serverName),
      ]) {
        if (order != 0) return order;
      }
      return a.place.key.compareTo(b.place.key);
    });
    return [
      for (final (:place, :match, turn: _, text: _) in found)
        (place: place, match: match),
    ];
  }
}
