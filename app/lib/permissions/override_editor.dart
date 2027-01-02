import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../state/session.dart';
import 'confirm_change.dart';
import 'models.dart';
import 'names.dart';
import 'parts.dart';
import 'permission_search.dart';
import 'ranks.dart';
import 'reason_text.dart';
import 'role_look.dart';
import 'role_look_view.dart';
import 'role_says.dart';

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

  /// The rows whose parts are shown.
  final Set<String> _open = {};
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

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
    if (_isFollowing) {
      final group = _session.followedBy(_place)?.name ?? 'its group';
      final what = _place.isGroup ? 'group' : 'channel';
      return 'Set in $group. To change them for this $what alone, give it '
          'its own settings.';
    }
    if (_hasLeft) {
      return 'They left. What they were denied still counts if they come back.';
    }
    if (_session.outranksIn(_place, _subject)) return null;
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

  LookFrom _lookFrom() {
    final api = _session.api.permissions;
    final serverId = _session.serverId!;
    final hasChanges = _lock == null && _changes.keys.any(_isChanged);
    return LookFrom(
      roleId: _subject.id,
      channelId: _place.isGroup ? null : _place.id,
      hasChanges: hasChanges,
      load: (roleIds) async {
        if (!hasChanges) {
          return Compared.unchanged(await api.previewRoles(serverId, roleIds));
        }
        final effect = await api.tryOverride(
          serverId,
          _place,
          _saved.withChanges(_changes),
          seeAs: roleIds,
        );
        return effect.seen ?? (throw ApiException.notNull9);
      },
    );
  }

  /// A channel where the answer is the same as in this place.
  String? get _example => !_place.isGroup
      ? _place.id
      : _session
            .channelsUnder(_place.id)
            .where((under) => under.$2)
            .firstOrNull
            ?.$1
            .id;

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
                heldIn: _session.whereHeld(reason, _subject.id, channelId),
              ),
            ),
        };
      }
      final preview = await api.preview(_session.serverId!, _subject);
      final allowed = preview.channels[channelId] ?? const {};
      return {
        for (final permission in _session.permissionRows.forPlace(null).each)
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

  /// Never or always, if someone with only this role has a role that says so.
  RoleSays? _firm(String permission) {
    final said = {
      for (final role in _session.server!.roles)
        if (role.isEveryone || role.id == _subject.id) role.says(permission),
    };
    return said.contains(RoleSays.never)
        ? RoleSays.never
        : said.contains(RoleSays.always)
        ? RoleSays.always
        : null;
  }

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
    // Only these overrule what a channel says about a role.
    final firm = _firm(permission);
    final reason =
        why ??
        (firm != null && firm == (isAllowed ? RoleSays.always : RoleSays.never)
            ? 'a role of theirs says ${firm.word.toLowerCase()}'
            : setting == Setting.allow
            ? 'they cannot see it'
            : null);
    return [
      '$here, ${setting == Setting.notSet ? 'so' : 'but'} '
          '$_whom ${isAllowed ? 'can' : 'cannot'}',
      ?reason,
    ].join(': ');
  }

  @override
  Widget build(BuildContext context) {
    final lock = _lock;
    final held = _session.giveableIn(_place);
    final kind = _place.isGroup ? null : _session.channelOf(_place.id)?.kind;
    final rows = _session.permissionRows.forPlace(kind);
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
        const SizedBox(height: 14),
        Align(
          alignment: Alignment.centerLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: PermissionSearch(
              controller: _search,
              onChanged: () => setState(() {}),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Loaded(
          initial: const <String, (bool, String?)>{},
          load: _loadResults,
          version: (_saved, _session.server!.seq),
          builder: (context, results, _) {
            Widget row(PermissionInfo permission) => _permission(
              permission,
              results[permission.name],
              isOpen: lock == null && held.contains(permission.name),
              isMissing: lock == null && !held.contains(permission.name),
            );
            return _search.text.trim().isNotEmpty
                ? FoundPermissions(
                    rows: rows,
                    text: _search.text,
                    rowOf: row,
                    isHere: true,
                  )
                : Column(
                    children: [
                      for (final group in rows)
                        if (group.hasParts)
                          _group(
                            group,
                            results,
                            row,
                            mine: [
                              if (lock == null)
                                for (final part in group.parts)
                                  if (held.contains(part.name)) part,
                            ],
                            isLocked: lock != null,
                          )
                        else
                          row(group.parts.single),
                    ],
                  );
          },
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
            if (!_subject.isPerson && _session.mayLookAs(_subject.id))
              SeeItLikeThis(from: _isBusy ? null : _lookFrom),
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

  bool get _isFollowing => _session.isFollowing(_place);

  Setting _settingOf(PermissionInfo permission) =>
      _changes[permission.name] ?? _saved[permission.name];

  void _set(Iterable<PermissionInfo> permissions, Setting setting) {
    if (_isBusy) return;
    setState(() {
      for (final permission in permissions) {
        _changes[permission.name] = setting;
      }
    });
  }

  /// A row with parts. The person may change those in [mine].
  Widget _group(
    PermissionGroup row,
    Map<String, (bool, String?)> results,
    Widget Function(PermissionInfo permission) partRow, {
    required List<PermissionInfo> mine,
    required bool isLocked,
  }) {
    final settings = {for (final part in row.parts) _settingOf(part)};
    final details = {
      for (final part in row.parts) _detail(part.name, results[part.name]),
    };
    final same = settings.length == 1 ? settings.single : null;
    final isOpen = _open.contains(row.title);
    final set = row.parts.where((part) => _settingOf(part) != Setting.notSet);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PermissionRow(
          title: row.here,
          detail: [
            if (row.isHeading)
              set.isEmpty
                  ? 'Nothing set here'
                  : '${set.length} of ${row.parts.length} set here'
            else if (same == null)
              'Different for its parts'
            else ...[
              '${row.parts.length} parts',
              // What comes out can still differ.
              if (details.length == 1) details.single else same.result,
            ],
            if (!isLocked && mine.isEmpty)
              'You cannot give this, because you do not have it'
            else if (!isLocked && mine.length < row.parts.length)
              'You can change ${mine.length} of them',
          ].join('. '),
          isOpen: isOpen,
          onOpen: () => setState(
            () => isOpen ? _open.remove(row.title) : _open.add(row.title),
          ),
          control: row.isHeading
              ? null
              : mine.isNotEmpty
              ? SettingPicker(
                  about: row.here,
                  value: same,
                  onChanged: (setting) => _set(mine, setting),
                )
              : same == null
              ? null
              : SettingSign(same),
        ),
        if (isOpen)
          Padding(
            padding: const EdgeInsets.only(left: 28),
            child: Column(
              children: [for (final part in row.parts) partRow(part)],
            ),
          ),
      ],
    );
  }

  Widget _permission(
    PermissionInfo permission,
    (bool, String?)? result, {
    required bool isOpen,
    required bool isMissing,
  }) {
    final setting = _settingOf(permission);
    return PermissionRow(
      title: permission.here,
      detail: isMissing
          ? _session.notGiveable(permission.name, _place)
          : [?permission.detail, _detail(permission.name, result)].join('. '),
      control: isOpen
          ? SettingPicker(
              about: permission.here,
              value: setting,
              onChanged: (setting) => _set([permission], setting),
            )
          : SettingSign(setting),
    );
  }
}
