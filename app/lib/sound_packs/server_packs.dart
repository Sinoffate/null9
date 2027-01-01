import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../permissions/parts.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'pack_card.dart';
import 'share_pack_dialog.dart';
import 'sound_pack.dart';
import 'sound_packs.dart';

/// The most packs that a server keeps, and how many can be from one person.
const _mostPacks = 50;
const _mostFromOne = 5;

const tooOldForPacks =
    "This server can't keep sound packs yet. Whoever runs it can update it. You can "
    'still post one in a channel.';

bool mayKeepPacks(ServerDetails server) =>
    server.permissions.containsAll(const ['send_messages', 'share_themes']);

/// Opens the sound packs that people shared with everyone on [server].
Future<void> showServerPacks(
  BuildContext context, {
  required SoundPacks packs,
  required ServerDetails server,
}) => showDialog<void>(
  context: context,
  builder: (_) => _ServerPacks(packs: packs, server: server),
);

class _ServerPacks extends StatefulWidget {
  const _ServerPacks({required this.packs, required this.server});

  final SoundPacks packs;
  final ServerDetails server;

  @override
  State<_ServerPacks> createState() => _ServerPacksState();
}

class _ServerPacksState extends State<_ServerPacks> {
  Session get _session => widget.packs.session;
  Null9Api get _api => _session.api;
  String get _serverId => widget.server.id;

  /// The newest first. Null until they are here.
  List<ServerSoundPack>? _packs;

  bool _isTooOld = false;
  String? _problem;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final packs = await _api.serverSoundPacks(_serverId);
      if (!mounted) return;
      setState(() {
        _packs = packs;
        _isTooOld = packs == null;
      });
    } on ApiException catch (error) {
      if (mounted) setState(() => _problem = error.message);
    }
  }

  Future<void> _remove(ServerSoundPack pack) async {
    final isDone = await askFirst(
      context,
      _session,
      title: 'Take ${pack.name} out?',
      text:
          'It leaves the list for everyone on ${widget.server.name}. People who use '
          'it keep it.',
      action: 'Take it out',
      onAction: () => _api.removeServerSoundPack(_serverId, pack.id),
    );
    if (!isDone || !mounted) return;
    setState(() => _packs = [..._packs!.where((p) => p.id != pack.id)]);
  }

  Future<void> _share() async {
    final isShared = await showSharePack(
      context,
      packs: widget.packs,
      server: widget.server,
      onServer: true,
    );
    if (isShared && mounted) await _load();
  }

  Widget _row(ServerSoundPack pack) {
    final isOwn = pack.sharedBy == _session.account.id;
    final name = _session.nameOf(pack.sharedBy, serverId: _serverId);
    return PackCard(
      key: ValueKey(pack.id),
      packs: widget.packs,
      api: _api,
      id: 'sounds ${pack.id}',
      read: () =>
          _api.readServerSoundPack(_serverId, pack.id, limit: largestSoundPack),
      name: pack.name,
      from: name,
      sharedBy: isOwn ? 'Shared by you' : 'Shared by $name',
      remove: isOwn || widget.server.permissions.contains('remove_themes')
          ? IconButton(
              onPressed: () => unawaited(_remove(pack)),
              tooltip: 'Take ${pack.name} out of the list',
              icon: const Icon(Icons.delete_outline),
            )
          : null,
      // The button to undo it is on the page behind this window.
      onUsed: () => Navigator.pop(context),
    );
  }

  /// Why the person can't share one here, or null.
  String? _refusal(List<ServerSoundPack> packs) {
    if (!mayKeepPacks(widget.server)) {
      return 'You may not share packs on this server.';
    }
    final own = packs.where((pack) => pack.sharedBy == _session.account.id);
    if (own.length >= _mostFromOne) {
      return 'You have $_mostFromOne packs here, which is the most. Take one out to '
          'share another.';
    }
    if (packs.length >= _mostPacks) {
      return 'This server has room for $_mostPacks packs, and all of it is used.';
    }
    return null;
  }

  List<Widget> _list(BuildContext context) {
    final palette = context.palette;
    final muted = TextStyle(fontSize: 16, color: palette.muted);
    if (_isTooOld) return [Text(tooOldForPacks, style: muted)];
    if (_problem case final problem?) {
      return [
        Problem(problem),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton(
            onPressed: () {
              setState(() => _problem = null);
              unawaited(_load());
            },
            child: const Text('Try again'),
          ),
        ),
      ];
    }
    final packs = _packs;
    if (packs == null) return [Text('Loading…', style: muted)];
    return [
      if (packs.isEmpty)
        Text('Nobody shared a pack here yet.', style: muted)
      else ...[
        Text(
          'Everyone on this server can listen to them and use them.',
          style: muted,
        ),
        Column(
          children: [
            for (final pack in packs) ...[
              Divider(height: 1, color: palette.line),
              _row(pack),
            ],
          ],
        ),
      ],
      if (_refusal(packs) case final refusal?)
        Text(refusal, style: muted)
      else
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton.icon(
            onPressed: () => unawaited(_share()),
            icon: const Icon(Icons.add),
            label: const Text('Share the sounds you use'),
          ),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _session,
    builder: (context, _) => AlertDialog(
      title: Text('Sound packs on ${widget.server.name}'),
      scrollable: true,
      content: SizedBox(
        width: 590,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 16,
          children: _list(context),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    ),
  );
}
