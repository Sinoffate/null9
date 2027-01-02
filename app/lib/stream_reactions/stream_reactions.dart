import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/live_updates.dart';
import '../api/models.dart';
import '../reactions/reaction_dialogs.dart' show ChosenEmoji;
import '../state/settings.dart';

/// The emoji that people send to a stream while they watch it. The server passes them on and
/// keeps none, and says how many there were but not from whom.
class StreamReactions extends ChangeNotifier {
  StreamReactions({required this._send, required this._settings}) {
    _settings?.addListener(notifyListeners);
  }

  final void Function(Json message) _send;
  final Settings? _settings;
  final _news = StreamController<LiveStreamReactions>.broadcast();

  static const _shown = 'streams.reactions';

  /// Whether this person sees reactions, on what they watch and on what they stream.
  bool get isShown => _settings?.choice<bool>(_shown) ?? true;
  set isShown(bool isShown) =>
      _settings?.setChoice(_shown, isShown ? null : false);

  /// The last one that this person picked from all emoji, to send it again.
  ChosenEmoji? get picked => _picked;
  ChosenEmoji? _picked;
  set picked(ChosenEmoji? emoji) {
    _picked = emoji;
    notifyListeners();
  }

  /// What everyone sends to one stream, this person too.
  Stream<List<StreamReaction>> of(String streamId) => _news.stream
      .where((news) => news.streamId == streamId)
      .map((news) => news.reactions);

  void onNews(LiveStreamReactions news) => _news.add(news);

  /// The server drops what is too fast. So this person sees only what others see too.
  void react(String streamId, ChosenEmoji chosen) => _send({
    'type': 'stream_reaction',
    'stream_id': streamId,
    'emoji': chosen.emoji,
    'custom_id': ?chosen.customId,
  });

  @override
  void dispose() {
    _settings?.removeListener(notifyListeners);
    unawaited(_news.close());
    super.dispose();
  }
}
