import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../files/file_settings.dart';
import '../files/picture_motion.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'gif_picture.dart';

/// Has the person choose one of the GIFs that the server on screen keeps, or with
/// [fromAnyServer] also those of their other servers. Answers null if they closed it.
Future<ServerGif?> chooseGif(
  BuildContext context,
  Session session, {
  bool fromAnyServer = false,
}) => showDialog<ServerGif>(
  context: context,
  builder: (context) => AlertDialog(
    title: const Text('Send a GIF'),
    content: SizedBox(
      width: 520,
      height: 440,
      child: GifChooser(
        session,
        session.serverId!,
        fromAnyServer: fromAnyServer,
        onChosen: (gif) => Navigator.pop(context, gif),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
    ],
  ),
);

/// The GIFs to choose from, with a search.
class GifChooser extends StatefulWidget {
  const GifChooser(
    this.session,
    this.serverId, {
    super.key,
    required this.fromAnyServer,
    required this.onChosen,
  });

  final Session session;

  /// The one to begin with.
  final String serverId;

  /// Whether those of the person's other servers can be chosen too.
  final bool fromAnyServer;
  final ValueChanged<ServerGif> onChosen;

  @override
  State<GifChooser> createState() => _GifChooserState();
}

class _GifChooserState extends State<GifChooser> {
  late String _serverId = widget.serverId;
  bool _isLoading = true;
  GifList? _list;
  String? _problem;
  String _wanted = '';

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final serverId = _serverId;
    GifList? list;
    String? problem;
    try {
      list = await widget.session.api.serverGifs(serverId);
    } on ApiException catch (error) {
      problem = error.message;
    }
    if (!mounted || serverId != _serverId) return;
    setState(() {
      _isLoading = false;
      _list = list;
      _problem = problem;
    });
  }

  void _loadFrom(String serverId) {
    setState(() {
      _serverId = serverId;
      _isLoading = true;
      _list = null;
      _problem = null;
    });
    unawaited(_load());
  }

  List<ServerGif> get _found {
    final wanted = _wanted.trim().toLowerCase();
    return [
      for (final gif in _list?.all ?? const <ServerGif>[])
        if (gif.name.toLowerCase().contains(wanted)) gif,
    ];
  }

  Widget _content(List<ServerGif> found) {
    if (_isLoading) return const Center(child: Text('Loading…'));
    if (_problem case final problem?) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          Problem(problem),
          TextButton(
            onPressed: () => _loadFrom(_serverId),
            child: const Text('Try again'),
          ),
        ],
      );
    }
    final text = switch (_list) {
      null =>
        'This server can’t keep GIFs yet. Whoever runs it has to update it. You '
            'can still attach a GIF file.',
      GifList(all: []) =>
        'This server has no GIFs yet. People who may manage emoji and GIFs add them in '
            'the server settings. You can still attach a GIF file.',
      _ when found.isEmpty => 'Nothing found.',
      _ => null,
    };
    if (text != null) return Center(child: Text(text));
    final loads = FileSettings.loadsPictures(context);
    return PictureMotionControl(
      builder: (_, _) => GridView.builder(
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 160,
          mainAxisExtent: 120,
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
        ),
        itemCount: found.length,
        itemBuilder: (context, index) => _Tile(
          key: ValueKey(found[index].id),
          api: widget.session.api,
          gif: found[index],
          loads: loads,
          onChosen: () => widget.onChosen(found[index]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final found = _found;
    final servers = widget.session.servers;
    return Column(
      spacing: 12,
      children: [
        if (widget.fromAnyServer && servers.length > 1)
          DropdownButtonFormField<String>(
            initialValue: _serverId,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'GIFs of'),
            items: [
              for (final server in servers)
                DropdownMenuItem(
                  value: server.id,
                  child: Text(server.name, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (id) => _loadFrom(id!),
          ),
        if (_list?.all.isNotEmpty ?? false)
          TextField(
            // On a phone, the keyboard would cover the GIFs.
            autofocus: defaultTargetPlatform != TargetPlatform.android,
            decoration: const InputDecoration(hintText: 'Search by name'),
            onChanged: (text) => setState(() => _wanted = text),
            onSubmitted: (_) {
              if (_found.firstOrNull case final first?) {
                widget.onChosen(first);
              }
            },
          ),
        Expanded(child: _content(found)),
      ],
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({
    super.key,
    required this.api,
    required this.gif,
    required this.loads,
    required this.onChosen,
  });

  final Null9Api api;
  final ServerGif gif;

  /// Whether pictures load by themselves. If not, the name has to do.
  final bool loads;
  final VoidCallback onChosen;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final name = Center(
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Text(
          gif.name,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: TextStyle(color: palette.muted),
        ),
      ),
    );
    final pixels = MediaQuery.devicePixelRatioOf(context);
    return Semantics(
      button: true,
      label: gif.name,
      excludeSemantics: true,
      onTap: onChosen,
      child: Tooltip(
        message: gif.name,
        child: Material(
          color: palette.panel,
          borderRadius: palette.corners,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onChosen,
            child: Padding(
              // Leaves room to see that it has the focus.
              padding: const EdgeInsets.all(3),
              child: loads
                  ? Image(
                      image: GifPicture(
                        api,
                        gif.id,
                        maxSide: (160 * pixels).round(),
                      ),
                      fit: BoxFit.contain,
                      excludeFromSemantics: true,
                      frameBuilder: (_, image, frame, _) =>
                          frame == null ? name : image,
                      errorBuilder: (_, _, _) => name,
                    )
                  : name,
            ),
          ),
        ),
      ),
    );
  }
}
