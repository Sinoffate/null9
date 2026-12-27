import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/live_updates.dart';
import '../api/models.dart';
import 'timeline.dart';

/// A channel, or a thread in it.
typedef _Place = ({String channelId, String? rootId});

/// Who is typing in which channel or thread, and telling others that this person is.
class Typing extends ChangeNotifier {
  Typing({required this._send, required this._isShared});

  final void Function(Json message) _send;

  /// Whether others may know when this person is typing.
  final bool Function() _isShared;

  /// How often others hear of someone who goes on typing.
  static const repeatsAfter = Duration(seconds: 4);

  /// How long someone counts as typing without news. The connection may be gone.
  static const lastsFor = Duration(seconds: 8);

  /// By place and person, whoever started first coming first.
  final Map<_Place, Map<String, Timer>> _people = {};

  /// Where others were told that this person is typing.
  _Place? _told;
  Timer? _repeat;

  static _Place _placeOf(Timeline timeline) =>
      (channelId: timeline.channelId, rootId: timeline.root?.id);

  /// The ids of the others who are typing in [timeline].
  List<String> peopleIn(Timeline timeline) => [
    ...?_people[_placeOf(timeline)]?.keys,
  ];

  /// This person changed what they are writing in [timeline].
  void typed(Timeline timeline, {required bool isEmpty}) {
    if (isEmpty || !_isShared()) return stopped(timeline);
    final place = _placeOf(timeline);
    if (place == _told && (_repeat?.isActive ?? false)) return;
    if (place != _told) _stop();
    _told = place;
    _repeat?.cancel();
    _repeat = Timer(repeatsAfter, () {});
    _tell(place, isTyping: true);
  }

  /// This person sent it, removed it or went elsewhere.
  void stopped(Timeline timeline) {
    if (_placeOf(timeline) == _told) _stop();
  }

  void _stop() {
    _repeat?.cancel();
    final told = _told;
    _told = null;
    if (told != null) _tell(told, isTyping: false);
  }

  void _tell(_Place place, {required bool isTyping}) => _send({
    'type': 'typing',
    'channel_id': place.channelId,
    'root_id': ?place.rootId,
    'typing': isTyping,
  });

  void onNews(LiveTyping news) {
    final place = (channelId: news.channelId, rootId: news.rootId);
    if (!news.isTyping) return _remove(place, news.userId);
    final people = _people[place] ??= {};
    final isNew = !people.containsKey(news.userId);
    people[news.userId]?.cancel();
    people[news.userId] = Timer(lastsFor, () => _remove(place, news.userId));
    if (isNew) notifyListeners();
  }

  /// What they were typing is here.
  void onMessage(Message message) => _remove((
    channelId: message.channelId,
    rootId: message.threadRootId,
  ), message.authorId);

  void _remove(_Place place, String? userId) {
    final people = _people[place];
    final timer = people?.remove(userId);
    if (timer == null) return;
    timer.cancel();
    if (people!.isEmpty) _people.remove(place);
    notifyListeners();
  }

  @override
  void dispose() {
    _repeat?.cancel();
    for (final people in _people.values) {
      for (final timer in people.values) {
        timer.cancel();
      }
    }
    _people.clear();
    super.dispose();
  }
}
