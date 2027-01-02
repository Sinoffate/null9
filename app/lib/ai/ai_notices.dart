import '../state/settings.dart';
import 'models.dart';

/// On which servers someone has read where their questions to the AI go.
class AiNotices {
  /// Without [_settings], it forgets that at the end.
  AiNotices(this._accountId, [this._settings]);

  final String _accountId;
  final Settings? _settings;
  final Map<String, String> _here = {};

  String _name(String serverId) => 'ai.read.$_accountId.$serverId';

  /// Whether they have not read it, or the host changed the model or its address since.
  bool isNeeded(String serverId, ServerAi ai) {
    final name = _name(serverId);
    final read = _settings?.choice<String>(name) ?? _here[name];
    return read == null || read != (ai.setupId ?? '');
  }

  void read(String serverId, ServerAi ai) {
    final name = _name(serverId);
    _here[name] = ai.setupId ?? '';
    _settings?.setChoice(name, ai.setupId ?? '');
  }
}
