import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../activity/installed_games.dart' show SteamGame;
import '../api/models.dart';
import '../api/null9_api.dart';
import '../permissions/parts.dart';
import '../screens/call_places.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'game_news.dart';

/// Chooses a game for the news of the server on screen, or changes [before].
Future<void> showNewsWindow(
  BuildContext context,
  Session session, {
  NewsGame? before,
}) => showCallWindow(
  context,
  NewsWindow(session: session, before: before),
  // That would lose what was typed.
  closesBeside: false,
);

class NewsWindow extends StatefulWidget {
  const NewsWindow({super.key, required this.session, this.before});

  final Session session;

  /// Null for a new game.
  final NewsGame? before;

  @override
  State<NewsWindow> createState() => _NewsWindowState();
}

class _NewsWindowState extends State<NewsWindow> {
  /// More games than this have a box to search in them.
  static const _mostWithoutSearch = 8;

  static const _start = 'store.steampowered.com/app/';

  late final String _serverId = widget.session.serverId!;
  final _address = TextEditingController();
  final _search = TextEditingController();
  late final _name = TextEditingController(text: widget.before?.name);

  /// Those that Steam installed on this computer. They leave it only by being chosen.
  List<SteamGame> _installed = const [];
  SteamGame? _picked;
  late String? _channelId = widget.before?.channelId ?? _firstChannel();
  late bool _onlyUpdates = widget.before?.onlyUpdates ?? true;
  bool _isBusy = false;
  String? _problem;

  Session get _session => widget.session;

  List<Channel> get _channels => [
    for (final channel in _session.server?.channels ?? const <Channel>[])
      if (channel.kind == ChannelKind.text) channel,
  ];

  /// The one that is open, or the first.
  String? _firstChannel() {
    final open = _session.channel;
    return open?.kind == ChannelKind.text
        ? open!.id
        : _channels.firstOrNull?.id;
  }

  @override
  void initState() {
    super.initState();
    if (widget.before == null) unawaited(_find());
  }

  @override
  void dispose() {
    _address.dispose();
    _search.dispose();
    _name.dispose();
    super.dispose();
  }

  /// A phone has no list, because it has no games of Steam.
  Future<void> _find() async {
    final found = await _session.games?.findSteamGames();
    if (mounted && found != null) setState(() => _installed = found);
  }

  void _pick(SteamGame game) => setState(() {
    _picked = game;
    _address.clear();
    _name.text = String.fromCharCodes(game.name.runes.take(longestGameName));
  });

  void _typeAddress(String address) => setState(() {
    _picked = null;
    _name.text = readSteamPage(address)?.name ?? '';
  });

  int? get _number =>
      widget.before?.appId ??
      _picked?.number ??
      readSteamPage(_address.text)?.number;

  /// Not while someone still types the start of a right one.
  bool get _isAddressWrong {
    final typed = _address.text.trim().toLowerCase();
    return readSteamPage(typed) == null &&
        !_start.startsWith(typed) &&
        !'https://$_start'.startsWith(typed);
  }

  /// What the server would refuse, as far as the app can know.
  String? _refusal(int? number, String name, Channel? channel) {
    final games = _session.gameNews.of(_serverId)?.games ?? const [];
    final before = widget.before;
    if (before == null && games.length >= mostNewsGames) {
      return 'This server has $mostNewsGames games with news, which is the most. '
          'Take one off first.';
    }
    if (number == null || channel == null) return null;
    final isTwice = games.any(
      (game) =>
          game.id != before?.id &&
          game.appId == number &&
          game.channelId == channel.id,
    );
    return isTwice
        ? '${channel.name} already gets the news of '
              '${name.isEmpty ? 'this game' : name}.'
        : null;
  }

  Future<void> _save() async {
    if (_isBusy) return;
    final api = _session.api.gameNews;
    final name = _name.text.trim();
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      if (widget.before case final before?) {
        await api.change(
          before.id,
          name: name,
          channelId: _channelId!,
          onlyUpdates: _onlyUpdates,
        );
      } else {
        await api.add(
          _serverId,
          appId: _number!,
          name: name,
          channelId: _channelId!,
          onlyUpdates: _onlyUpdates,
        );
      }
      unawaited(_session.gameNews.load(_serverId));
      if (mounted) Navigator.pop(context);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _isBusy = false;
        _problem = error.message;
      });
    }
  }

  List<Widget> _choice() {
    final sought = _search.text.trim().toLowerCase();
    final shown = [
      for (final game in _installed)
        if (game.name.toLowerCase().contains(sought)) game,
    ];
    return [
      if (_installed.isNotEmpty) ...[
        const Text(
          'Steam games on this computer',
          style: TextStyle(fontSize: 15),
        ),
        if (_installed.length > _mostWithoutSearch)
          LabelledField(
            label: 'Search your games',
            controller: _search,
            onChanged: (_) => setState(() {}),
          ),
        if (shown.isEmpty)
          const Text('No game has that name.')
        else
          _GameList(shown, picked: _picked, onPick: _pick),
      ],
      LabelledField(
        label: _installed.isEmpty
            ? 'Address of its page on Steam'
            : 'Or the address of its page on Steam',
        controller: _address,
        hint: '$_start…',
        keyboardType: TextInputType.url,
        onChanged: _typeAddress,
      ),
      if (_isAddressWrong)
        const Problem(
          "This isn't a page of a game on Steam. It starts with $_start",
        ),
    ];
  }

  List<Widget> _fields(List<Channel> channels, Channel? channel) {
    final isNew = widget.before == null;
    return [
      if (isNew) ..._choice(),
      if (!isNew || _picked == null && _number != null)
        LabelledField(
          label: 'Name in the posts',
          controller: _name,
          onChanged: (_) => setState(() {}),
        ),
      DropdownButtonFormField<String>(
        key: ValueKey(channel?.id),
        initialValue: channel?.id,
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'Post in'),
        items: [
          for (final one in channels)
            DropdownMenuItem(
              value: one.id,
              child: Text(one.name, overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: (id) => setState(() => _channelId = id),
      ),
      const Text('What to post', style: TextStyle(fontSize: 15)),
      RadioGroup<bool>(
        groupValue: _onlyUpdates,
        onChanged: (only) => setState(() => _onlyUpdates = only!),
        child: const Material(
          type: MaterialType.transparency,
          child: Column(
            children: [
              RadioListTile<bool>(
                contentPadding: EdgeInsets.zero,
                value: true,
                title: Text('Only updates'),
                subtitle: Text(
                  'What the maker marks as an update. Some never do, and then '
                  'nothing comes.',
                ),
              ),
              RadioListTile<bool>(
                contentPadding: EdgeInsets.zero,
                value: false,
                title: Text('Everything the maker announces'),
                subtitle: Text('Also sales and events.'),
              ),
            ],
          ),
        ),
      ),
      if (isNew)
        const Muted(
          'Steam then sees the internet address of this server, and that it asks '
          'about this game.',
        ),
    ];
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _session,
    builder: (context, _) {
      final channels = _channels;
      final channel = channels.where((one) => one.id == _channelId).firstOrNull;
      final name = _name.text.trim();
      final number = _number;
      final refusal = _refusal(number, name, channel);
      final isLong = name.runes.length > longestGameName;
      final maySave =
          !_isBusy &&
          number != null &&
          name.isNotEmpty &&
          !isLong &&
          channel != null &&
          refusal == null &&
          // The server on screen can change behind the window.
          _session.serverId == _serverId;
      return CallWindow(
        title: 'News of a game',
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: maySave ? _save : null,
            child: Text(widget.before == null ? 'Add it' : 'Save'),
          ),
        ],
        children: [
          ..._fields(channels, channel),
          if (isLong)
            const Problem(
              'The name can have up to $longestGameName characters.',
            ),
          if (refusal != null) Problem(refusal),
          if (_problem case final problem?)
            Note(
              title: 'Not saved.',
              text: problem,
              isError: true,
              action: OutlinedButton(
                onPressed: maySave ? _save : null,
                child: const Text('Try again'),
              ),
            ),
        ],
      );
    },
  );
}

/// Games to choose one from, in two columns if there is room.
class _GameList extends StatelessWidget {
  const _GameList(this.games, {required this.picked, required this.onPick});

  final List<SteamGame> games;
  final SteamGame? picked;
  final ValueChanged<SteamGame> onPick;

  Widget _one(BuildContext context, SteamGame game) {
    final palette = context.palette;
    final isPicked = game == picked;
    return Semantics(
      button: true,
      selected: isPicked,
      child: Material(
        color: isPicked ? palette.selection : palette.main,
        shape: RoundedRectangleBorder(
          borderRadius: palette.corners,
          side: BorderSide(
            color: isPicked ? palette.accent : palette.line,
            width: isPicked ? 2 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => onPick(game),
          child: Container(
            constraints: const BoxConstraints(minHeight: 44),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              spacing: 8,
              children: [
                Expanded(
                  child: Text(
                    game.name,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: isPicked ? FontWeight.bold : null,
                    ),
                  ),
                ),
                if (isPicked) const Icon(Icons.check, size: 18),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final columns = hasLargeText(context) ? 1 : 2;
    // Someone may have hundreds of games.
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 220),
      child: SingleChildScrollView(
        child: Column(
          spacing: 8,
          children: [
            for (var i = 0; i < games.length; i += columns)
              Row(
                spacing: 8,
                children: [
                  for (var j = i; j < i + columns; j++)
                    Expanded(
                      child: j < games.length
                          ? _one(context, games[j])
                          : const SizedBox.shrink(),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
