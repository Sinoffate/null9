import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../message_body/message_body.dart';
import '../permissions/parts.dart' show Muted, SectionTitle;
import '../plex/plex_account.dart';
import '../plex/plex_api.dart';
import '../screens/parts.dart';
import '../screens/spacers.dart' show LabelledChoice;
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'poster.dart';
import 'seerr_accounts.dart';
import 'seerr_api.dart';

final _guide = Uri.parse(
  'https://github.com/Sinoffate/null9/blob/main/docs/self-hosting.md'
  '#let-people-ask-for-films-and-series',
);
final _plexDevices = Uri.parse(
  'https://app.plex.tv/desktop/#!/settings/devices/all',
);

/// Where people ask for films and series for the group's Plex server.
///
/// Give it a key that holds [serverId] and [address], so that nothing of one Seerr shows for
/// another.
class RequestsView extends StatefulWidget {
  const RequestsView({
    super.key,
    required this.serverId,
    required this.address,
    required this.accounts,
    required this.plex,
    this.openLink = openInBrowser,
  });

  final String serverId;

  /// Of Seerr, as the Null9 server says it.
  final String address;
  final SeerrAccounts accounts;
  final PlexAccount plex;
  final OpenLink openLink;

  @override
  State<RequestsView> createState() => _RequestsViewState();
}

class _RequestsViewState extends State<RequestsView> {
  // Null until Seerr let the person in.
  SeerrApi? _api;
  SeerrUser? _user;
  bool _isBusy = false;
  bool _needsPlex = false;
  String? _problem;
  bool _isOnMine = false;

  bool get _hasAgreed =>
      widget.accounts.hasAgreed(widget.serverId, widget.address);

  @override
  void initState() {
    super.initState();
    widget.accounts.addListener(_onAccounts);
    if (_hasAgreed) unawaited(_connect());
  }

  @override
  void dispose() {
    widget.accounts.removeListener(_onAccounts);
    // Nothing would show that it still waits.
    widget.plex.cancel();
    super.dispose();
  }

  void _onAccounts() {
    if (!mounted) return;
    if (!_hasAgreed) {
      setState(() {
        _api = _user = null;
        _needsPlex = false;
        _problem = null;
      });
    } else if (_api == null && !_isBusy) {
      // The key store was slower than this page.
      unawaited(_connect());
    }
  }

  Future<T> _use<T>(Future<T> Function(SeerrApi api, SeerrUser user) work) =>
      widget.accounts.use(widget.serverId, widget.address, work);

  Future<void> _connect() async {
    setState(() {
      _isBusy = true;
      _problem = null;
      _needsPlex = false;
    });
    try {
      final (api, user) = await _use((api, user) async => (api, user));
      _api = api;
      _user = user;
    } on SeerrNeedsPlex {
      _needsPlex = true;
    } on SeerrProblem catch (error) {
      _problem = error.message;
    }
    if (mounted) setState(() => _isBusy = false);
  }

  Future<void> _signInToPlex() async {
    setState(() => _problem = null);
    try {
      // What Plex or Seerr no longer takes would only be refused again.
      if (widget.plex.isSignedIn) await widget.plex.signOut();
      await widget.plex.signIn();
      if (!mounted || !widget.plex.isSignedIn || !_hasAgreed) return;
      widget.accounts.startOver(widget.serverId);
      await _connect();
    } on PlexException catch (error) {
      if (mounted) setState(() => _problem = error.message);
    }
  }

  Future<void> _askToSignOut() async {
    final isSure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Sign out of Seerr and Plex?'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 12,
            children: [
              const Text(
                'Null9 forgets both sign-ins on this device, and that you agreed to '
                "Seerr's address. Seerr keeps the token that it got. To make that token "
                'useless, remove Null9 from your devices at Plex.',
              ),
              const Text(
                'If you set up this Seerr yourself, sign in on its own page after that. It '
                'can lose its connection to Plex until then.',
              ),
              TextButton(
                onPressed: () => widget.openLink(_plexDevices),
                child: const Text('Open my devices at Plex'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Sign out'),
          ),
        ],
      ),
    );
    if (isSure != true) return;
    await widget.accounts.leave(widget.serverId);
    await widget.plex.signOut();
  }

  List<Widget> _signInSteps() => [
    if (widget.plex.isSigningIn) ...[
      const Text(
        'Sign in on the page of Plex that opened in your browser. Null9 goes on by '
        'itself after that.',
        style: TextStyle(fontSize: 16),
      ),
      Wrap(
        spacing: 12,
        runSpacing: 8,
        children: [
          if (widget.plex.page case final page?)
            OutlinedButton(
              onPressed: () => widget.openLink(page),
              child: const Text('Open the page again'),
            ),
          TextButton(
            onPressed: widget.plex.cancel,
            child: const Text('Cancel'),
          ),
        ],
      ),
    ] else if (_isBusy)
      const Text('Signing in to Seerr…', style: TextStyle(fontSize: 16))
    else ...[
      if (_needsPlex) ...[
        const Text(
          'Sign in with the Plex account that you want to use here. That happens on '
          "Plex's own page, and Null9 never sees your password.",
          style: TextStyle(fontSize: 16),
        ),
      ],
      if (_problem case final problem?) Problem(problem),
      Wrap(
        spacing: 12,
        runSpacing: 8,
        children: [
          if (!_needsPlex)
            FilledButton(onPressed: _connect, child: const Text('Try again')),
          if (_needsPlex)
            FilledButton(
              onPressed: _signInToPlex,
              child: const Text('Sign in with Plex'),
            )
          else
            OutlinedButton(
              onPressed: _signInToPlex,
              child: const Text('Use another Plex account'),
            ),
          OutlinedButton(
            onPressed: () => widget.openLink(Uri.parse(widget.address)),
            child: const Text('Open Seerr in my browser'),
          ),
          TextButton(onPressed: _askToSignOut, child: const Text('Sign out')),
        ],
      ),
    ],
  ];

  Widget _narrow(List<Widget> children) => ListView(
    padding: context.palette.page(),
    children: [
      Align(
        alignment: AlignmentDirectional.topStart,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 16,
            children: children,
          ),
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.accounts, widget.plex]),
    builder: (context, _) {
      if (!_hasAgreed) {
        return _narrow([
          _Question(
            address: widget.address,
            openLink: widget.openLink,
            onYes: () => widget.accounts.agree(widget.serverId, widget.address),
          ),
        ]);
      }
      final (api, user) = (_api, _user);
      if (api == null || user == null) {
        return _narrow([
          const SectionTitle('Films and series'),
          ..._signInSteps(),
        ]);
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Wrap(
              spacing: 16,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 360),
                  child: LabelledChoice<bool>(
                    label: 'What to show',
                    isShown: false,
                    values: const {false: 'Find', true: 'My requests'},
                    value: _isOnMine,
                    onChanged: (isOnMine) =>
                        setState(() => _isOnMine = isOnMine),
                  ),
                ),
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (user.name.isNotEmpty)
                      Muted('Signed in as ${user.name}'),
                    TextButton(
                      onPressed: _askToSignOut,
                      child: const Text('Sign out'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (!widget.accounts.isKept || !widget.plex.isKept)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16),
              child: Muted(
                'This system has no working key store, so you will have to sign in again '
                'next time.',
              ),
            ),
          Expanded(
            child: IndexedStack(
              index: _isOnMine ? 1 : 0,
              sizing: StackFit.expand,
              children: [
                _Find(use: _use, api: api),
                // Made again each time, so that it shows what is new.
                if (_isOnMine) _Mine(use: _use, api: api) else const SizedBox(),
              ],
            ),
          ),
        ],
      );
    },
  );
}

typedef _Use = Future<T> Function<T>(
  Future<T> Function(SeerrApi api, SeerrUser user) work,
);

/// What decision 0019 has the app ask before the Plex token goes anywhere. The same words come
/// again, as loud, whenever the address changes.
class _Question extends StatefulWidget {
  const _Question({
    required this.address,
    required this.openLink,
    required this.onYes,
  });

  final String address;
  final OpenLink openLink;
  final VoidCallback onYes;

  @override
  State<_Question> createState() => _QuestionState();
}

class _QuestionState extends State<_Question> {
  bool _isShown = false;

  @override
  Widget build(BuildContext context) {
    // Nobody can agree to an address that they don't see.
    final isHidden = !_isShown && StreamerScope.hidesDetails(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 16,
      children: [
        const SectionTitle('Do you trust whoever runs this Seerr?'),
        const Text(
          'Here you can ask for films and series for a Plex server. That works through '
          'Seerr, a program that whoever runs this Null9 server chose. It is at this '
          'address:',
          style: TextStyle(fontSize: 16),
        ),
        if (isHidden)
          Wrap(
            spacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text("Seerr's address: hidden by streamer mode"),
              TextButton(
                onPressed: () => setState(() => _isShown = true),
                child: const Text('Show anyway'),
              ),
            ],
          )
        else
          SelectableText(
            widget.address,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
        const Note(
          text:
              'Whoever runs this address will receive a token that can open your entire '
              'Plex account: your libraries, your watch history and your devices. Only '
              'continue if you trust them.',
        ),
        const Text(
          'Null9 cannot check who runs it. A separate, free Plex account that has only '
          "this group's library is safer than your main one. Your password stays on Plex's "
          'own page.',
          style: TextStyle(fontSize: 16),
        ),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            FilledButton(
              onPressed: isHidden ? null : widget.onYes,
              child: const Text('I trust them, continue'),
            ),
            TextButton(
              onPressed: () => widget.openLink(_guide),
              child: const Text('Read about a separate account'),
            ),
          ],
        ),
      ],
    );
  }
}

String _stockText(Stock stock, {required bool isFilm}) => switch (stock) {
  Stock.none => '',
  Stock.asked => 'Asked for',
  Stock.coming => 'On its way',
  Stock.partly => 'Partly on the Plex server',
  Stock.there => 'On the Plex server',
  Stock.blocked => 'Blocked by whoever runs this Seerr',
};

String _seasonsText(List<int> seasons) => switch (seasons) {
  [] => '',
  [0] => 'Specials',
  [final one] => 'Season $one',
  _ => 'Seasons ${seasons.join(', ')}',
};

/// A poster with words beside it.
class _Row extends StatelessWidget {
  const _Row({required this.api, required this.title, required this.children});

  final SeerrApi api;
  final MediaTitle? title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final title = this.title;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 16,
        children: [
          Poster(api: api, title: title),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                if (title != null) ...[
                  Text(
                    title.name,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  Muted(
                    [
                      title.isFilm ? 'Film' : 'Series',
                      if (title.year.isNotEmpty) title.year,
                    ].join(', '),
                  ),
                ],
                ...children,
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Find extends StatefulWidget {
  const _Find({required this.use, required this.api});

  final _Use use;
  final SeerrApi api;

  @override
  State<_Find> createState() => _FindState();
}

class _FindState extends State<_Find> {
  final _field = TextEditingController();
  String _words = '';
  List<MediaTitle>? _found;
  int _page = 1;
  bool _hasMore = false;
  bool _isBusy = false;
  String? _problem;

  /// What the person is asking for right now.
  (bool, int)? _asking;

  /// Counts the searches, so that a slow answer can't replace a newer one.
  int _search = 0;

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    final words = _field.text.trim();
    if (words.isEmpty) return;
    _words = words;
    _found = null;
    _hasMore = false;
    await _load(1);
  }

  Future<void> _load(int page) async {
    final search = ++_search;
    final words = _words;
    setState(() {
      _page = page;
      _isBusy = true;
      _problem = null;
    });
    try {
      final found = await widget.use((api, _) => api.search(words, page: page));
      if (!mounted || search != _search) return;
      _found = [...?_found, ...found.titles];
      _hasMore = found.hasMore;
    } on SeerrProblem catch (error) {
      if (!mounted || search != _search) return;
      _problem = error.message;
    }
    setState(() => _isBusy = false);
  }

  void _say(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _request(MediaTitle title) async {
    setState(() => _asking = (title.isFilm, title.id));
    try {
      var chosen = const <int>[];
      if (!title.isFilm) {
        final seasons = await widget.use((api, _) => api.seasons(title.id));
        if (!mounted) return;
        final picked = await showDialog<List<int>>(
          context: context,
          builder: (_) => _SeasonDialog(title: title, seasons: seasons),
        );
        if (picked == null || !mounted) return;
        chosen = picked;
      }
      final isApproved = await widget.use(
        (api, _) => api.ask(title, seasons: chosen),
      );
      if (!mounted) return;
      _found = [
        for (final one in _found ?? const <MediaTitle>[])
          one.isFilm == title.isFilm && one.id == title.id
              ? one.withStock(
                  title.stock == Stock.partly
                      ? Stock.partly
                      : isApproved
                      ? Stock.coming
                      : Stock.asked,
                )
              : one,
      ];
      _say(
        isApproved
            ? '${title.name} was approved and is on its way.'
            : 'You asked for ${title.name}. Someone has to approve it first.',
      );
    } on SeerrProblem catch (error) {
      if (mounted) _say(error.message);
    } finally {
      if (mounted) setState(() => _asking = null);
    }
  }

  Widget _result(MediaTitle title) {
    final stock = _stockText(title.stock, isFilm: title.isFilm);
    // More seasons of a series may be missing.
    final mayAsk =
        title.stock == Stock.none ||
        !title.isFilm &&
            const {
              Stock.asked,
              Stock.coming,
              Stock.partly,
            }.contains(title.stock);
    return _Row(
      api: widget.api,
      title: title,
      children: [
        if (title.about.isNotEmpty)
          Text(title.about, maxLines: 3, overflow: TextOverflow.ellipsis),
        if (stock.isNotEmpty)
          Text(stock, style: const TextStyle(fontWeight: FontWeight.bold)),
        if (mayAsk)
          OutlinedButton(
            onPressed: _asking == null ? () => _request(title) : null,
            child: Text(
              _asking == (title.isFilm, title.id)
                  ? 'One moment…'
                  : title.isFilm
                  ? 'Request'
                  : 'Choose seasons',
              semanticsLabel: title.isFilm
                  ? 'Request ${title.name}'
                  : 'Choose seasons of ${title.name}',
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final found = _found;
    return ListView(
      padding: context.palette.page(),
      children: [
        LabelledField(
          label: 'Film or series',
          controller: _field,
          autofocus: true,
          onSubmitted: _start,
        ),
        const SizedBox(height: 12),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: FilledButton(onPressed: _start, child: const Text('Search')),
        ),
        const SizedBox(height: 12),
        if (found != null && found.isEmpty && !_hasMore)
          Semantics(
            liveRegion: true,
            child: Text(
              'Nothing found for $_words.',
              style: TextStyle(fontSize: 15, color: context.palette.muted),
            ),
          ),
        for (final title in found ?? const <MediaTitle>[]) _result(title),
        if (_problem case final problem?)
          Note(
            text: problem,
            action: OutlinedButton(
              onPressed: () => _load(_page),
              child: const Text('Try again'),
            ),
          )
        else if (_isBusy)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: Text('Searching…')),
          )
        else if (_hasMore)
          OutlinedButton(
            onPressed: () => _load(_page + 1),
            child: const Text('Show more'),
          ),
      ],
    );
  }
}

/// Lets the person pick the seasons that nobody has asked for yet. Closes with them.
class _SeasonDialog extends StatefulWidget {
  const _SeasonDialog({required this.title, required this.seasons});

  final MediaTitle title;
  final List<Season> seasons;

  @override
  State<_SeasonDialog> createState() => _SeasonDialogState();
}

class _SeasonDialogState extends State<_SeasonDialog> {
  final _chosen = <int>{};

  List<int> get _free => [
    for (final season in widget.seasons)
      if (season.stock == Stock.none) season.number,
  ];

  @override
  Widget build(BuildContext context) {
    final free = _free;
    return AlertDialog(
      title: Text(widget.title.name),
      content: SizedBox(
        width: 420,
        child: ListView(
          shrinkWrap: true,
          children: [
            if (free.isEmpty)
              Text(
                widget.seasons.isEmpty
                    ? 'No season of this series is known yet.'
                    : 'Every season is there or was asked for.',
              ),
            if (free.length > 1)
              CheckboxListTile(
                title: const Text('All that are missing'),
                value: _chosen.length == free.length,
                onChanged: (all) => setState(() {
                  _chosen.clear();
                  if (all ?? false) _chosen.addAll(free);
                }),
              ),
            for (final season in widget.seasons)
              CheckboxListTile(
                title: Text('Season ${season.number}'),
                subtitle: Text(
                  [
                    if (season.episodes > 0)
                      season.episodes == 1
                          ? '1 episode'
                          : '${season.episodes} episodes',
                    if (season.stock != Stock.none)
                      _stockText(season.stock, isFilm: false),
                  ].join(', '),
                ),
                value:
                    season.stock != Stock.none ||
                    _chosen.contains(season.number),
                onChanged: season.stock != Stock.none
                    ? null
                    : (isChosen) => setState(
                        () => isChosen ?? false
                            ? _chosen.add(season.number)
                            : _chosen.remove(season.number),
                      ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _chosen.isEmpty
              ? null
              : () => Navigator.pop(context, [..._chosen]..sort()),
          child: const Text('Request'),
        ),
      ],
    );
  }
}

class _Mine extends StatefulWidget {
  const _Mine({required this.use, required this.api});

  final _Use use;
  final SeerrApi api;

  @override
  State<_Mine> createState() => _MineState();
}

class _MineState extends State<_Mine> {
  List<MediaRequest>? _requests;

  /// How many of them Seerr has, and how many it was asked for.
  int _total = 0, _passed = 0;
  final Map<(bool, int), MediaTitle> _titles = {};
  bool _isBusy = false;
  String? _problem;
  int? _takingBack;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      final page = await widget.use(
        (api, user) => api.requests(user, skip: _passed),
      );
      if (!mounted) return;
      final known = {for (final one in _requests ?? const []) one.id};
      _requests = [
        ...?_requests,
        for (final one in page.requests)
          if (!known.contains(one.id)) one,
      ];
      _total = page.total;
      _passed += 20;
      for (final one in page.requests) {
        unawaited(_loadTitle((one.isFilm, one.titleId)));
      }
    } on SeerrProblem catch (error) {
      if (!mounted) return;
      _problem = error.message;
    }
    setState(() => _isBusy = false);
  }

  /// Seerr's list holds only numbers.
  Future<void> _loadTitle((bool, int) which) async {
    if (_titles.containsKey(which)) return;
    try {
      final title = await widget.use(
        (api, _) => api.title(isFilm: which.$1, id: which.$2),
      );
      if (mounted) setState(() => _titles[which] = title);
    } on SeerrProblem {
      // The row says what it is without its name.
    }
  }

  Future<void> _takeBack(MediaRequest request) async {
    setState(() => _takingBack = request.id);
    try {
      await widget.use((api, _) => api.takeBack(request));
      _requests = [
        for (final one in _requests!)
          if (one.id != request.id) one,
      ];
      _total--;
      _passed--;
    } on SeerrProblem catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.message)));
      }
    }
    if (mounted) setState(() => _takingBack = null);
  }

  Widget _row(MediaRequest request) {
    final title = _titles[(request.isFilm, request.titleId)];
    final seasons = _seasonsText(request.seasons);
    return _Row(
      api: widget.api,
      title: title,
      children: [
        if (title == null)
          Text(
            request.isFilm ? 'A film' : 'A series',
            style: const TextStyle(fontSize: 17),
          ),
        if (seasons.isNotEmpty) Muted(seasons),
        Text(switch (request.progress) {
          Progress.waiting => 'Waits for someone to approve it',
          Progress.declined => 'Declined',
          Progress.failed =>
            'Something went wrong. Whoever runs Seerr can see what.',
          Progress.coming => 'Approved, on its way',
          Progress.partly => 'Partly on the Plex server',
          Progress.there => 'Ready on the Plex server',
          Progress.gone => 'No longer on the Plex server',
        }, style: const TextStyle(fontWeight: FontWeight.bold)),
        if (request.progress == Progress.waiting)
          OutlinedButton(
            onPressed: _takingBack == null ? () => _takeBack(request) : null,
            child: Text(
              'Take back',
              semanticsLabel: 'Take back ${title?.name ?? 'this request'}',
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final requests = _requests;
    return ListView(
      padding: context.palette.page(),
      children: [
        if (requests != null && requests.isEmpty && _passed >= _total)
          Text(
            'You have not asked for anything yet.',
            style: TextStyle(fontSize: 16, color: context.palette.muted),
          ),
        for (final request in requests ?? const <MediaRequest>[]) _row(request),
        if (_problem case final problem?)
          Note(
            text: problem,
            action: OutlinedButton(
              onPressed: _load,
              child: const Text('Try again'),
            ),
          )
        else if (_isBusy)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: Text('Loading…')),
          )
        else if (_passed < _total)
          OutlinedButton(onPressed: _load, child: const Text('Show older')),
      ],
    );
  }
}
