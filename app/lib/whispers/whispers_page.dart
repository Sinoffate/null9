import 'dart:async';

import 'package:global_keys/global_keys.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../hotkeys/hotkey_choices.dart';
import '../hotkeys/hotkey_settings.dart';
import '../permissions/protection.dart';
import '../permissions/ranks.dart';
import '../profiles/person_picture.dart';
import '../recording/recording_parts.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'saved_whisper.dart';
import 'whisper_parts.dart';
import 'whisper_windows.dart';
import 'whispers.dart';

/// The page of the settings for the person's own whispers and those to them.
class WhispersPage extends StatelessWidget {
  const WhispersPage({super.key, required this.session});

  final Session session;

  @override
  Widget build(BuildContext context) {
    final whispers = WhisperScope.of(context);
    if (whispers == null) return const SizedBox.shrink();
    final muted = TextStyle(fontSize: 14, color: context.palette.muted);
    final saved = whispers.saved;
    final server = session.server;
    return Align(
      alignment: Alignment.topLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 956),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(28, 12, 28, 28),
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 16,
              runSpacing: 12,
              children: [
                Text(
                  'Hold a key and only the people you picked hear you. Nobody '
                  'else in your call does.',
                  style: muted,
                ),
                if (server != null)
                  FilledButton(
                    onPressed: () => _edit(context, whispers, null),
                    child: const Text('Add a whisper'),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            if (server != null && saved.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text('You have no whispers for ${server.name} yet.'),
              ),
            for (final whisper in saved)
              _Row(
                icon: whisperIcon,
                title: whisper.name,
                about: _reach(whisper),
                trailing: [
                  Text(whispers.keyOf(whisper.id) ?? 'No key', style: muted),
                  OutlinedButton(
                    onPressed: () => _edit(context, whispers, whisper),
                    child: Text('Edit', semanticsLabel: 'Edit ${whisper.name}'),
                  ),
                ],
              ),
            const SizedBox(height: 28),
            _WhispersToMe(session: session),
            const SizedBox(height: 20),
            WhisperVolume(settings: whispers.settings),
            const SizedBox(height: 20),
            Text(
              'Only the devices you add can hear a whisper. Whoever runs the '
              'server can see who whispers to whom, and when. Someone you '
              'whisper to can still record it or pass it on.',
              style: muted,
            ),
          ],
        ),
      ),
    );
  }

  String _reach(SavedWhisper whisper) {
    final channels = [
      for (final channel in session.voiceChannels)
        if (whisper.channels.contains(channel.id)) channel.name,
    ];
    final all = [
      for (final id in whisper.people)
        if (session.memberOf(id) != null) session.nameOf(id),
      if (channels.isNotEmpty) 'everyone in ${namesInWords(channels)}',
    ];
    if (all.isEmpty) return 'Nobody you can see now';
    final words = namesInWords(all);
    return words.replaceRange(0, 1, words[0].toUpperCase());
  }

  void _edit(BuildContext context, Whispers whispers, SavedWhisper? whisper) =>
      unawaited(
        showDialog<void>(
          context: context,
          builder: (_) => _EditWhisper(
            session: session,
            whispers: whispers,
            whisper: whisper,
          ),
        ),
      );
}

class _Row extends StatelessWidget {
  const _Row({
    required this.icon,
    required this.title,
    required this.about,
    required this.trailing,
  });

  final IconData icon;
  final String title;
  final String about;
  final List<Widget> trailing;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: palette.line)),
      ),
      child: Row(
        spacing: 16,
        children: [
          Icon(icon, color: palette.muted),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Text(
                  about,
                  style: TextStyle(fontSize: 14, color: palette.muted),
                ),
              ],
            ),
          ),
          ...trailing,
        ],
      ),
    );
  }
}

/// Who may whisper to this person. The server keeps this, for all their devices.
class _WhispersToMe extends StatelessWidget {
  const _WhispersToMe({required this.session});

  final Session session;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session,
    builder: (context, _) {
      final choices = session.whisperChoices;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(
              'Whispers to you',
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          if (choices == null)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text('Waiting for the server.'),
            )
          else ...[
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Let people whisper to you'),
              subtitle: const Text(
                'If you turn this off, you show as not available to anyone who '
                'picks you.',
              ),
              value: choices.areOn,
              onChanged: (on) => unawaited(
                keepWhisperChoice(context, () => session.setWhispersOn(on: on)),
              ),
            ),
            for (final id in choices.blocked)
              _Row(
                icon: Icons.block,
                title: session.currentNameOf(id) ?? 'Someone',
                about: "Can't whisper to you or poke you",
                trailing: [
                  OutlinedButton(
                    onPressed: () => unawaited(
                      keepWhisperChoice(
                        context,
                        () => session.setWhispersBlocked(id, blocked: false),
                      ),
                    ),
                    child: Text(
                      'Unblock',
                      semanticsLabel:
                          'Unblock ${session.currentNameOf(id) ?? 'someone'}',
                    ),
                  ),
                ],
              ),
          ],
        ],
      );
    },
  );
}

/// Adds or changes a whisper. Its key works at once, and the rest once it is saved.
class _EditWhisper extends StatefulWidget {
  const _EditWhisper({
    required this.session,
    required this.whispers,
    required this.whisper,
  });

  final Session session;
  final Whispers whispers;

  /// Null for a new one.
  final SavedWhisper? whisper;

  @override
  State<_EditWhisper> createState() => _EditWhisperState();
}

class _EditWhisperState extends State<_EditWhisper> {
  /// Above this many people, a search box appears.
  static const _fewPeople = 10;

  late final _name = TextEditingController(text: widget.whisper?.name);
  final _search = TextEditingController();
  late final _people = {...?widget.whisper?.people};
  late final _channels = {...?widget.whisper?.channels};
  late final String _id = widget.whisper?.id ?? Whispers.newId();
  late final String _serverId =
      widget.whisper?.serverId ?? widget.session.serverId!;
  bool _isSaved = false;

  Session get _session => widget.session;
  WhisperHotkey get _use => WhisperHotkey(_id, title: 'This whisper');

  @override
  void dispose() {
    _name.dispose();
    _search.dispose();
    // The key was for something that never came to be.
    final hotkeys = widget.whispers.hotkeys;
    if (widget.whisper == null && !_isSaved && hotkeys.choices[_use] != null) {
      final use = _use;
      scheduleMicrotask(
        () => unawaited(hotkeys.change(hotkeys.choices.having(use, null))),
      );
    }
    super.dispose();
  }

  bool get _isComplete =>
      _name.text.trim().isNotEmpty &&
      (_people.isNotEmpty || _channels.isNotEmpty);

  void _save() {
    _isSaved = true;
    widget.whispers.save(
      SavedWhisper(
        id: _id,
        serverId: _serverId,
        name: _name.text.trim(),
        people: _people,
        channels: _channels,
      ),
    );
    Navigator.pop(context);
  }

  void _toggle(Set<String> all, String id, {required bool isIn}) =>
      setState(() => isIn ? all.add(id) : all.remove(id));

  /// The voice channel that someone is in now, as far as this person sees.
  Channel? _placeOf(String userId) => _session.voiceChannels
      .where((channel) => _session.callers(channel.id).containsKey(userId))
      .firstOrNull;

  /// Whether picking one more channel would be too many to whisper to at once.
  bool _isFull(Channel channel) {
    final own = _session.callChannel?.id;
    return !_channels.contains(channel.id) &&
        channel.id != own &&
        _channels.where((id) => id != own).length >= mostOtherChannels;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _session,
    builder: (context, _) {
      final palette = context.palette;
      final muted = TextStyle(fontSize: 14, color: palette.muted);
      final everyone = [
        for (final member in _session.members)
          if (member.id != _session.account.id &&
              (_people.contains(member.id) ||
                  _session.mayAct(Act.whisper, member.id)))
            member,
      ];
      final looked = _search.text.trim().toLowerCase();
      final shown = [
        for (final member in everyone)
          if (member.displayName.toLowerCase().contains(looked) ||
              member.username.toLowerCase().contains(looked))
            member,
      ];
      final people = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('People', style: muted),
          if (everyone.length > _fewPeople)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: TextField(
                controller: _search,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'Search people',
                  isDense: true,
                ),
              ),
            ),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 300),
            child: SingleChildScrollView(
              child: Column(
                children: [
                  for (final member in shown)
                    _Pick(
                      leading: PersonPicture(
                        id: member.id,
                        name: member.displayName,
                        size: 26,
                      ),
                      name: member.displayName,
                      place: _placeOf(member.id)?.name ?? 'Not available',
                      isPicked: _people.contains(member.id),
                      onChanged: (isIn) =>
                          _toggle(_people, member.id, isIn: isIn),
                    ),
                ],
              ),
            ),
          ),
          if (shown.isEmpty) const Text('Nobody has a name like that.'),
        ],
      );
      final channels = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Whole voice channels', style: muted),
          for (final channel in _session.voiceChannels)
            _Pick(
              leading: const Icon(Icons.volume_up_outlined),
              name: channel.name,
              place: switch (_session.callers(channel.id).length) {
                0 => 'Empty',
                1 => '1 person',
                final count => '$count people',
              },
              isPicked: _channels.contains(channel.id),
              onChanged: _isFull(channel)
                  ? null
                  : (isIn) => _toggle(_channels, channel.id, isIn: isIn),
            ),
          const SizedBox(height: 8),
          Text(
            _session.voiceChannels.any(_isFull)
                ? 'You can whisper to $mostOtherChannels other channels at '
                      'most.'
                : 'A channel reaches everyone in it when you press the key, '
                      'also people who join later.',
            style: muted,
          ),
        ],
      );
      return AlertDialog(
        scrollable: true,
        title: Text(widget.whisper == null ? 'Add a whisper' : 'Edit whisper'),
        content: SizedBox(
          width: 660,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 18,
            children: [
              TextField(
                controller: _name,
                autofocus: widget.whisper == null,
                maxLength: Whispers.longestName,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'Name',
                  counterText: '',
                ),
              ),
              HotkeySettings(
                hotkeys: widget.whispers.hotkeys,
                system: KeySystem.current,
                whispers: widget.whispers.keys,
                only: [_use],
              ),
              if (MediaQuery.sizeOf(context).width < phoneWidth)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 18,
                  children: [people, channels],
                )
              else
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 32,
                  children: [
                    Expanded(child: people),
                    Expanded(child: channels),
                  ],
                ),
              Text(
                "People who aren't available now can still be picked. They are "
                'added once they can be reached.',
                style: muted,
              ),
            ],
          ),
        ),
        actions: [
          if (widget.whisper case final whisper?)
            OutlinedButton(
              onPressed: () {
                Navigator.pop(context);
                widget.whispers.remove(whisper);
              },
              child: const Text('Delete whisper'),
            ),
          OutlinedButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: _isComplete ? _save : null,
            child: const Text('Save'),
          ),
        ],
      );
    },
  );
}

/// Someone or a channel to pick, and where they are.
class _Pick extends StatelessWidget {
  const _Pick({
    required this.leading,
    required this.name,
    required this.place,
    required this.isPicked,
    required this.onChanged,
  });

  final Widget leading;
  final String name;
  final String place;
  final bool isPicked;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => CheckboxListTile(
    contentPadding: EdgeInsets.zero,
    controlAffinity: ListTileControlAffinity.leading,
    dense: true,
    value: isPicked,
    onChanged: onChanged == null ? null : (isIn) => onChanged!(isIn!),
    title: Row(
      spacing: 10,
      children: [
        leading,
        Expanded(
          child: Text(
            name,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 16),
          ),
        ),
        Text(
          place,
          style: TextStyle(fontSize: 14, color: context.palette.muted),
        ),
      ],
    ),
  );
}
