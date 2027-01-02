import 'dart:math';

import '../state/settings.dart';

/// Remembers the newest message about people's days whose paper fell on this device, for each
/// server.
class FallenPaper {
  FallenPaper(this._settings);

  final Settings? _settings;
  final Map<String, int> _newest = {};

  static String _name(String serverId) => 'celebrations.fell.$serverId';

  int _last(String serverId) =>
      _newest[serverId] ?? _settings?.choice<int>(_name(serverId)) ?? 0;

  /// Whether it is newer than all that fell. [seq] is that of the message.
  bool isNew(String serverId, int seq) => seq > _last(serverId);

  void fell(String serverId, int seq) {
    if (!isNew(serverId, seq)) return;
    _newest[serverId] = max(seq, _last(serverId));
    _settings?.setChoice(_name(serverId), seq);
  }
}
