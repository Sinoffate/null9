import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../state/session.dart';
import '../state/settings.dart';
import '../theme/palette.dart';
import 'start_choice.dart';

enum _Kind { usual, channel, voice }

/// Where Null9 starts on this device, for the top of the page about its window.
class StartSettings extends StatefulWidget {
  const StartSettings({
    super.key,
    required this.settings,
    required this.session,
  });

  final Settings settings;
  final Session session;

  @override
  State<StartSettings> createState() => _StartSettingsState();
}

class _StartSettingsState extends State<StartSettings> {
  Session get _session => widget.session;

  StartPlace? get _place => widget.settings.startPlaceOf(_session.signedInId);

  /// Chosen here, maybe still without a channel.
  late _Kind _kind = switch (_place) {
    null => _Kind.usual,
    StartPlace(joins: true) => _Kind.voice,
    _ => _Kind.channel,
  };

  /// Every channel that Null9 could start in, on all servers.
  List<(ServerDetails, Channel)> get _channels => [
    for (final server in _session.servers)
      if (_session.detailsOf(server.id) case final details?)
        for (final channel in details.channels)
          // A temporary one is gone by the next start.
          if (channel.temporary == null &&
              (_kind == _Kind.channel ||
                  channel.kind == ChannelKind.voice && channel.may('connect')))
            (details, channel),
  ];

  void _keep(ServerDetails server, Channel channel) =>
      widget.settings.setStartPlace(
        _session.signedInId,
        StartPlace(
          joins: _kind == _Kind.voice,
          serverId: server.id,
          channelId: channel.id,
          channelName: channel.name,
        ),
      );

  void _choose(_Kind? kind) {
    if (kind == null) return;
    setState(() => _kind = kind);
    final before = _place;
    final same = kind == _Kind.usual
        ? null
        : _channels.where((one) => one.$2.id == before?.channelId).firstOrNull;
    if (same case (final server, final channel)) {
      _keep(server, channel);
    } else {
      widget.settings.setStartPlace(_session.signedInId, null);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.settings, _session]),
    builder: (context, _) {
      final palette = context.palette;
      final small = TextStyle(fontSize: 14, color: palette.muted);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            child: Text('When Null9 starts, open', style: palette.heading(18)),
          ),
          const SizedBox(height: 4),
          Text(
            'On this device only. A notification or a link still goes where it leads.',
            style: small,
          ),
          const SizedBox(height: 4),
          RadioGroup<_Kind>(
            groupValue: _kind,
            onChanged: _choose,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _radio(_Kind.usual, 'Your first server'),
                _radio(_Kind.channel, 'A channel'),
                if (_kind == _Kind.channel) _picker('Channel'),
                _radio(_Kind.voice, 'Your usual voice channel'),
                if (_kind == _Kind.voice) ...[
                  _picker('Voice channel'),
                  Padding(
                    padding: const EdgeInsets.only(left: 40, top: 8),
                    child: Text(
                      'People see you in the channel as soon as Null9 starts. You join '
                      'muted, and only you can unmute.',
                      style: TextStyle(fontSize: 14, color: palette.text),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      );
    },
  );

  Widget _radio(_Kind kind, String title) => RadioListTile<_Kind>(
    value: kind,
    contentPadding: EdgeInsets.zero,
    title: Text(title, style: const TextStyle(fontSize: 16)),
  );

  Widget _picker(String label) {
    final channels = _channels;
    final place = _place;
    final chosen = channels
        .where((one) => one.$2.id == place?.channelId)
        .firstOrNull;
    final isGone =
        place != null &&
        chosen == null &&
        _session.servers.every((one) => _session.detailsOf(one.id) != null);
    return Padding(
      padding: const EdgeInsets.only(left: 40, top: 4),
      child: DropdownButtonFormField<String>(
        // Another list, or another choice from outside, starts it afresh.
        key: ValueKey((_kind, chosen?.$2.id)),
        initialValue: chosen?.$2.id,
        isExpanded: true,
        decoration: InputDecoration(
          labelText: label,
          errorText: isGone
              ? 'You can\'t choose ${place.channelName} any more.'
              : null,
        ),
        hint: const Text('Choose one'),
        items: [
          for (final (server, channel) in channels)
            DropdownMenuItem(
              value: channel.id,
              child: Text(
                '${server.name}, '
                '${channel.kind == ChannelKind.text ? '#' : ''}${channel.name}',
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
        onChanged: (id) {
          for (final (server, channel) in channels) {
            if (channel.id == id) _keep(server, channel);
          }
        },
      ),
    );
  }
}
