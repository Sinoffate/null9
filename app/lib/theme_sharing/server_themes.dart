import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../permissions/parts.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../state/settings.dart';
import '../theme/look.dart';
import '../theme/palette.dart';
import '../theme/theme_file.dart';
import 'theme_attachment.dart';
import 'theme_card.dart';
import 'theme_loader.dart';

/// Opens the themes that people shared with everyone on [server].
Future<void> showServerThemes(
  BuildContext context, {
  required Session session,
  required Settings settings,
  required ServerDetails server,
}) => showDialog<void>(
  context: context,
  builder: (_) => Dialog.fullscreen(
    child: _ServerThemes(session: session, settings: settings, server: server),
  ),
);

class _ServerThemes extends StatefulWidget {
  const _ServerThemes({
    required this.session,
    required this.settings,
    required this.server,
  });

  final Session session;
  final Settings settings;
  final ServerDetails server;

  @override
  State<_ServerThemes> createState() => _ServerThemesState();
}

class _ServerThemesState extends State<_ServerThemes> {
  /// Each one is a file to load and maybe a picture to unpack, so not all at once.
  static const _atOnce = 6;

  Session get _session => widget.session;
  Null9Api get _api => _session.api;
  String get _serverId => widget.server.id;

  /// The newest first. Null until they are here.
  List<ServerTheme>? _themes;
  int _shown = _atOnce;

  /// The server is too old to keep themes.
  bool _isTooOld = false;
  bool _isSharing = false;

  /// Why the list is not here, or why sharing did not work.
  String? _problem;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final themes = await _api.serverThemes(_serverId);
      if (!mounted) return;
      setState(() {
        _themes = themes;
        _isTooOld = themes == null;
        _problem = null;
      });
    } on ApiException catch (error) {
      if (mounted) setState(() => _problem = error.message);
    }
  }

  bool get _mayShare => _may('send_messages') && _may('share_themes');

  bool _may(String permission) =>
      widget.server.permissions.contains(permission);

  bool _isShared(Look look) => _themes!.any(
    (theme) =>
        theme.sharedBy == _session.account.id &&
        loadedTheme(_api, _keyOf(theme)) == look,
  );

  static String _keyOf(ServerTheme theme) => 'theme ${theme.id}';

  Future<void> _share(Look look) async {
    setState(() {
      _isSharing = true;
      _problem = null;
    });
    String? problem;
    try {
      final shared = await _api.shareTheme(
        _serverId,
        utf8.encode(writeTheme(look)),
      );
      keepLoadedTheme(_api, _keyOf(shared), look);
      _themes = [shared, ...?_themes];
    } on ApiException catch (error) {
      problem = error.message;
    }
    if (!mounted) return;
    setState(() {
      _isSharing = false;
      _problem = problem;
    });
  }

  Future<void> _remove(ServerTheme theme) async {
    final isDone = await askFirst(
      context,
      _session,
      title: 'Take ${theme.name} out?',
      text:
          'It leaves the list for everyone on ${widget.server.name}. People who use '
          'it already keep it.',
      action: 'Take it out',
      onAction: () => _api.removeServerTheme(_serverId, theme.id),
    );
    if (!isDone || !mounted) return;
    setState(() => _themes = [..._themes!.where((t) => t.id != theme.id)]);
  }

  Widget _card(ServerTheme theme) {
    final isOwn = theme.sharedBy == _session.account.id;
    final by = isOwn
        ? 'Shared by you'
        : 'Shared by ${_session.nameOf(theme.sharedBy, serverId: _serverId)}';
    final actions = [
      if (isOwn || _may('remove_themes'))
        IconButton(
          onPressed: () => unawaited(_remove(theme)),
          tooltip: 'Take ${theme.name} out of the list',
          icon: const Icon(Icons.delete_outline),
        ),
    ];
    return ThemeLoader(
      key: ValueKey(theme.id),
      api: _api,
      id: _keyOf(theme),
      read: () =>
          _api.readServerTheme(_serverId, theme.id, limit: largestThemeFile),
      builder: (look, wait) => look != null
          ? ThemeCard(theme: look, note: by, actions: actions)
          : _WaitingCard(
              name: theme.name,
              by: by,
              wait: wait,
              actions: actions,
            ),
    );
  }

  Widget _list(BuildContext context) {
    final muted = TextStyle(fontSize: 16, color: context.palette.muted);
    if (_isTooOld) {
      return Text(
        'This server can not keep themes yet. Whoever runs it can update it. Until '
        'then you can post a theme in a channel.',
        style: muted,
      );
    }
    final themes = _themes;
    if (themes == null) {
      return _problem == null
          ? Text('Loading…', style: muted)
          : Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton(
                onPressed: () {
                  setState(() => _problem = null);
                  unawaited(_load());
                },
                child: const Text('Try again'),
              ),
            );
    }
    if (themes.isEmpty) {
      return Text('Nobody shared a theme here yet.', style: muted);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 20,
      children: [
        Wrap(
          spacing: 16,
          runSpacing: 16,
          children: [for (final theme in themes.take(_shown)) _card(theme)],
        ),
        if (themes.length > _shown)
          OutlinedButton(
            onPressed: () => setState(() => _shown += _atOnce),
            child: const Text('Show more'),
          ),
      ],
    );
  }

  Widget _shareButton() {
    final look = widget.settings.themeOfNow;
    final isShared = _isShared(look);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 6,
      children: [
        FilledButton(
          onPressed: _isSharing || isShared
              ? null
              : () => unawaited(_share(look)),
          child: Text(_isSharing ? 'Sharing' : 'Share ${look.name}'),
        ),
        Text(
          isShared
              ? 'The theme you use now is in the list.'
              : 'Everyone on this server can see and use it, with its picture if it '
                    'has one.',
          style: TextStyle(fontSize: 14, color: context.palette.muted),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.settings, _session]),
    // So that messages at the bottom show here, and not behind this.
    builder: (context, _) => ScaffoldMessenger(
      child: Scaffold(
        body: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 12, 12, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: PageHeading(
                        'Themes on ${widget.server.name}',
                        takesFocus: true,
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(context),
                      tooltip: 'Close',
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(24, 4, 24, 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 20,
                    children: [
                      if (_themes != null && _mayShare) _shareButton(),
                      if (_problem case final problem?) Problem(problem),
                      _list(context),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Stands for a theme that is not here yet, or that this app can not use.
class _WaitingCard extends StatelessWidget {
  const _WaitingCard({
    required this.name,
    required this.by,
    required this.wait,
    required this.actions,
  });

  final String name;
  final String by;
  final ThemeWait wait;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      width: ThemeCard.width,
      padding: const EdgeInsets.fromLTRB(12, 10, 4, 8),
      decoration: BoxDecoration(
        color: palette.panel,
        border: Border.all(color: palette.line),
        borderRadius: palette.corners,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 2,
        children: [
          Text(
            name,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
          Text(by, style: TextStyle(fontSize: 14, color: palette.muted)),
          if (wait.note case final note?)
            Text(note, style: TextStyle(fontSize: 14, color: palette.muted)),
          Row(children: [?wait.action, const Spacer(), ...actions]),
        ],
      ),
    );
  }
}
