import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../channel_copy/channel_copies.dart';
import '../channel_copy/save_copy_dialog.dart';
import '../forms/forms_section.dart';
import '../channel_backgrounds/background_dialog.dart';
import '../permissions/models.dart';
import '../permissions/navigation.dart';
import '../permissions/parts.dart';
import '../permissions/place_dialogs.dart';
import '../permissions/ranks.dart';
import '../state/session.dart';
import 'call_places.dart';
import 'channel_look.dart';
import 'parts.dart';
import 'slow_mode.dart';
import 'sound_picker.dart';

/// Everything about [channel] that can change after it was made, for someone who manages it.
/// [open] shows a page of the server's settings.
Future<void> showChannelSettings(
  BuildContext context,
  Session session,
  Channel channel, {
  required void Function(ServerPlace place) open,
}) => showCallWindow<void>(
  context,
  _ChannelSettings(
    session: session,
    channel: channel,
    copies: copiesFor(context, session, channel),
    open: open,
  ),
);

class _ChannelSettings extends StatefulWidget {
  const _ChannelSettings({
    required this.session,
    required this.channel,
    required this.copies,
    required this.open,
  });

  final Session session;

  /// As it was when the window opened.
  final Channel channel;

  /// Null for someone who may not save copies.
  final ChannelCopies? copies;
  final void Function(ServerPlace place) open;

  @override
  State<_ChannelSettings> createState() => _ChannelSettingsState();
}

class _ChannelSettingsState extends State<_ChannelSettings> {
  late final _name = TextEditingController(text: widget.channel.name);
  late final _topic = TextEditingController(text: widget.channel.topic);
  late ChannelLook _look = (
    emoji: widget.channel.emoji,
    color: widget.channel.color,
  );
  late var _sound = widget.channel.sound;
  late var _allowsVisitors = widget.channel.allowsVisitors;

  /// Null while it is no time that the server takes.
  late int? _slowMode = widget.channel.slowModeSeconds ?? 0;

  /// Whether new messages need a form. Null while this person has not chosen it.
  bool? _isFormOnly;

  @override
  void dispose() {
    _name.dispose();
    _topic.dispose();
    super.dispose();
  }

  /// Only what this person changed, so that it does not undo what someone else changed
  /// meanwhile. Null for nothing.
  ChannelChange? get _change {
    final old = widget.channel;
    final name = _name.text.trim();
    final topic = _topic.text.trim();
    final hasName = name != old.name;
    final hasTopic = topic != old.topic;
    final hasEmoji = _look.emoji != old.emoji;
    final hasColour = _look.color != old.color;
    final hasSound = _sound != old.sound;
    final hasSlowMode = _slowMode != (old.slowModeSeconds ?? 0);
    final now = widget.session.channelOf(old.id) ?? old;
    final hasFormOnly = _isFormOnly != null && _isFormOnly != now.isFormOnly;
    final hasVisitors = _allowsVisitors != old.allowsVisitors;
    if (![
      hasName,
      hasTopic,
      hasEmoji,
      hasColour,
      hasSound,
      hasSlowMode,
      hasFormOnly,
      hasVisitors,
    ].contains(true)) {
      return null;
    }
    return ChannelChange(
      name: hasName ? name : null,
      topic: hasTopic ? topic : null,
      emoji: hasEmoji ? (text: _look.emoji) : null,
      color: hasColour ? (value: _look.color) : null,
      sound: hasSound ? _sound : null,
      slowModeSeconds: hasSlowMode ? _slowMode : null,
      isFormOnly: hasFormOnly ? _isFormOnly : null,
      allowsVisitors: hasVisitors ? _allowsVisitors : null,
    );
  }

  Future<void> _save(ChannelChange change) async {
    if (change.name?.isEmpty ?? false) {
      throw const FormatException('Type a name first.');
    }
    if (_slowMode == null) throw const FormatException(SlowModePicker.problem);
    await widget.session.api.permissions.saveChannel(widget.channel.id, change);
    await widget.session.reload();
  }

  /// Something with a window or page of its own.
  Widget _elsewhere(
    String title,
    String text,
    String action,
    VoidCallback? onPressed, {
    Widget? picture,
  }) => Row(
    spacing: 12,
    children: [
      ?picture,
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: const TextStyle(fontSize: 15)),
            Muted(text),
          ],
        ),
      ),
      OutlinedButton(onPressed: onPressed, child: Text(action)),
    ],
  );

  Widget _permissions(Channel channel, {required bool isChanged}) {
    final place = Place.channel(channel.id);
    final group = widget.session.groupOf(channel.groupId)?.name ?? 'its group';
    return _elsewhere(
      'Who can see and use it',
      isChanged
          ? 'Save your changes first to go there.'
          : channel.followsGroup
          ? 'The same as in $group'
          : 'Set for each role and person',
      'Permissions',
      isChanged
          ? null
          : () {
              Navigator.pop(context);
              widget.open(ChannelsPlace(place));
            },
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    // Moving it is saved at once, and shows here.
    listenable: widget.session,
    builder: (context, _) {
      final session = widget.session;
      final channel = session.channelOf(widget.channel.id) ?? widget.channel;
      final change = _change;
      final name = _name.text.trim();
      return ActionDialog(
        session: session,
        title: 'Settings for ${widget.channel.name}',
        action: session.mayEdit(channel) ? 'Save' : null,
        cancel: session.mayEdit(channel) ? 'Cancel' : 'Close',
        onAction: change == null ? null : () => _save(change),
        children: [
          if (channel.may('manage_channels')) ...[
            LabelledField(
              label: 'Channel name',
              controller: _name,
              onChanged: (_) => setState(() {}),
            ),
            LabelledField(
              label: 'What it is for',
              controller: _topic,
              onChanged: (_) => setState(() {}),
            ),
            ChannelLookPicker(
              kind: channel.kind,
              name: name.isEmpty ? channel.name : name,
              value: _look,
              onChanged: (look) => setState(() => _look = look),
            ),
          ],
          if (session.hasSlowMode(channel))
            SlowModePicker(
              seconds: widget.channel.slowModeSeconds ?? 0,
              mayChange: session.maySlow(channel),
              onChanged: (seconds) => setState(() => _slowMode = seconds),
            ),
          if (channel.kind == ChannelKind.text &&
              channel.may('manage_channels') &&
              session.hasForms)
            FormsSection(
              session: session,
              channel: channel,
              isFormOnly: _isFormOnly ?? channel.isFormOnly,
              onFormOnly: (isOnly) => setState(() => _isFormOnly = isOnly),
            ),
          if (session.triesLater &&
              channel.hasBackgrounds &&
              channel.kind == ChannelKind.text &&
              channel.may('manage_channels'))
            _elsewhere(
              'Background',
              switch (channel.background) {
                null => 'None',
                final background => background.name,
              },
              'Change',
              () => unawaited(showBackgroundDialog(context, session, channel)),
              picture: BackgroundThumb(
                session: session,
                background: channel.background,
              ),
            ),
          if (channel.kind == ChannelKind.voice &&
              channel.may('change_channel_sound')) ...[
            SoundPicker(
              value: _sound,
              onChanged: (sound) => setState(() => _sound = sound),
            ),
            const Muted('People in the call switch at once.'),
          ],
          if (channel.may('arrange_channels') &&
              (session.server?.groups.isNotEmpty ?? false))
            _elsewhere(
              'Group',
              switch (session.groupOf(channel.groupId)) {
                final group? => session.pathOf(group),
                null when channel.groupId == null => 'No group',
                null => "A group that you can't see",
              },
              'Move',
              () => unawaited(moveToGroup(context, session, channel)),
            ),
          if (_allowsVisitors case final allows?
              when session.triesLater &&
                  channel.kind == ChannelKind.voice &&
                  channel.temporary == null &&
                  channel.may('change_channel_permissions'))
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('People inside can let others in'),
              subtitle: Muted(
                'Someone who sees ${channel.name} but may not join it can knock. '
                'Anyone in the call can then let them in for that one visit. They '
                'read no messages here and let nobody in themselves. The log '
                'shows it.',
              ),
              value: allows,
              // The server asks for the right to join, too.
              onChanged: allows || channel.may('connect')
                  ? (allows) => setState(() => _allowsVisitors = allows)
                  : null,
            ),
          if (session.manageablePlaces.contains(Place.channel(channel.id)))
            _permissions(channel, isChanged: change != null),
          if (widget.copies case final copies?)
            SaveCopyRow(session: session, copies: copies, channel: channel),
        ],
      );
    },
  );
}
