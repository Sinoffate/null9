import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../state/session.dart';
import 'confirm_change.dart';
import 'models.dart';
import 'names.dart';
import 'parts.dart';
import 'ranks.dart';
import 'reason_text.dart';

/// What one role or person is allowed and denied in one place.
class OverrideEditor extends StatefulWidget {
  const OverrideEditor({
    super.key,
    required this.session,
    required this.place,
    required this.saved,
    required this.onSaved,
  });

  final Session session;
  final Place place;
  final PermissionOverride saved;

  /// Loads [saved] again.
  final Future<void> Function() onSaved;

  @override
  State<OverrideEditor> createState() => _OverrideEditorState();
}

class _OverrideEditorState extends State<OverrideEditor> {
  /// Only what the person changed. The rest follows what the server has.
  final Map<String, Setting> _changes = {};
  bool _isBusy = false;

  Session get _session => widget.session;
  Place get _place => widget.place;
  PermissionOverride get _saved => widget.saved;
  Subject get _subject => _saved.subject;

  String get _name => _session.nameOfSubject(_subject);
  String get _placeName => _session.nameOfPlace(_place) ?? '';

  bool _isChanged(String permission) {
    final change = _changes[permission];
    return change != null && change != _saved[permission];
  }

  bool get _hasLeft =>
      _subject.isPerson && _session.memberOf(_subject.id) == null;

  /// Why nothing can be changed here, if so.
  String? get _lock {
    final channel = _session.channelOf(_place.id);
    if (channel != null && channel.followsGroup) {
      final group = _session.groupOf(channel.groupId)?.name ?? 'its group';
      return 'Set in $group. To change them for this channel alone, give it '
          'its own settings.';
    }
    if (_hasLeft) {
      return 'They left. What they were denied still counts if they come back.';
    }
    if (_session.outranks(_subject)) return null;
    if (!_subject.isPerson) {
      return 'You can only change this for roles below your highest one.';
    }
    return _subject.id == _session.account.id
        ? 'You cannot change an exception for yourself.'
        : '$_name does not rank below you, so you cannot change this.';
  }

  Future<void> _save(PermissionOverride change) async {
    final api = _session.api.permissions;
    final serverId = _session.serverId!;
    setState(() => _isBusy = true);
    final isSaved = await confirmChange(
      context,
      _session,
      title: 'Save changes to $_placeName?',
      always: _place.isGroup,
      attempt: () => api.tryOverride(serverId, _place, change),
      save: (check) => api.saveOverride(serverId, _place, change, check: check),
    );
    if (isSaved) {
      await widget.onSaved();
      await _session.reload();
      _changes.clear();
    }
    if (mounted) setState(() => _isBusy = false);
  }

  /// A channel where the answer is the same as in this place.
  String? get _example => !_place.isGroup
      ? _place.id
      : _session.server!.channels
            .where((channel) {
              return channel.groupId == _place.id && channel.followsGroup;
            })
            .firstOrNull
            ?.id;

  /// What comes out for each permission as things are saved now, in words. The
  /// server works it out. Empty if it cannot say.
  Future<Map<String, (bool, String?)>> _loadResults() async {
    final channelId = _example;
    if (channelId == null || _hasLeft) return const {};
    final api = _session.api.permissions;
    try {
      if (_subject.isPerson) {
        final reasons = await api.reasons(channelId, _subject.id);
        return {
          for (final reason in reasons.all)
            reason.permission: (
              reason.isAllowed,
              reasonText(
                _session,
                reason,
                name: _name,
                groupId: reasons.groupId,
              ),
            ),
        };
      }
      final preview = await api.preview(_session.serverId!, _subject);
      final allowed = preview.channels[channelId] ?? const {};
      return {
        for (final permission in permissionsFor(null))
          permission.name: (allowed.contains(permission.name), null),
      };
    } on ApiException {
      return const {};
    }
  }

  String get _whom => _subject.isPerson
      ? _name
      : (_session.roleOf(_subject.id)?.isEveryone ?? false)
      ? 'someone without a role'
      : 'someone with only this role';

  String _detail(String permission, (bool, String?)? result) {
    if (_isChanged(permission)) return 'Not saved yet';
    final setting = _saved[permission];
    final here = switch (setting) {
      Setting.allow => 'Allowed here',
      Setting.deny => 'Denied here',
      Setting.notSet => 'Not set',
    };
    if (result == null) {
      return setting == Setting.notSet
          ? 'Not set, so what counts elsewhere counts here'
          : here;
    }
    final (isAllowed, why) = result;
    if (setting != Setting.notSet && isAllowed == (setting == Setting.allow)) {
      return here;
    }
    // A role is overruled only by not seeing the channel at all.
    final reason =
        why ?? (setting == Setting.allow ? 'they cannot see it' : null);
    return [
      '$here, ${setting == Setting.notSet ? 'so' : 'but'} '
          '$_whom ${isAllowed ? 'can' : 'cannot'}',
      ?reason,
    ].join(': ');
  }

  @override
  Widget build(BuildContext context) {
    final lock = _lock;
    final held = _session.heldIn(_place);
    final kind = _place.isGroup ? null : _session.channelOf(_place.id)?.kind;
    final permissions = _session.known(permissionsFor(kind));
    final canClear =
        _subject.isPerson &&
        !_saved.isEmpty &&
        (lock == null || (_hasLeft && !_isFollowing));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionTitle('$_name in $_placeName'),
        const SizedBox(height: 6),
        Muted(
          lock ??
              (_subject.isPerson
                  ? 'These count for $_name alone, and beat what any role says '
                        'here.'
                  : 'These count for everyone with this role, unless a person '
                        'has an exception.'),
          size: 15,
        ),
        const SizedBox(height: 8),
        Loaded(
          initial: const <String, (bool, String?)>{},
          load: _loadResults,
          version: (_saved, _session.server!.seq),
          builder: (context, results, _) => Column(
            children: [
              for (final permission in permissions)
                _row(
                  permission,
                  results[permission.name],
                  isOpen: lock == null && held.contains(permission.name),
                  isMissing: lock == null && !held.contains(permission.name),
                ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 10,
          runSpacing: 10,
          children: [
            if (canClear)
              OutlinedButton(
                onPressed: _isBusy
                    ? null
                    : () => _save(PermissionOverride(_subject)),
                child: const Text('Remove this exception'),
              ),
            if (lock == null)
              FilledButton(
                onPressed: _isBusy || !_changes.keys.any(_isChanged)
                    ? null
                    : () => _save(_saved.withChanges(_changes)),
                child: const Text('Save'),
              ),
          ],
        ),
      ],
    );
  }

  bool get _isFollowing => _session.channelOf(_place.id)?.followsGroup ?? false;

  Widget _row(
    PermissionInfo permission,
    (bool, String?)? result, {
    required bool isOpen,
    required bool isMissing,
  }) {
    final setting = _changes[permission.name] ?? _saved[permission.name];
    return PermissionRow(
      title: permission.here,
      detail: isMissing
          ? 'You cannot give this, because you do not have it'
          : [?permission.detail, _detail(permission.name, result)].join('. '),
      control: isOpen
          ? SettingPicker(
              about: permission.here,
              value: setting,
              onChanged: (setting) {
                if (_isBusy) return;
                setState(() => _changes[permission.name] = setting);
              },
            )
          : SettingSign(setting),
    );
  }
}
