import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../permissions/parts.dart' show Muted;
import '../recording/recording_parts.dart' show namesInWords;
import '../screens/parts.dart';
import '../state/session.dart';
import '../state/settings.dart';
import '../theme/palette.dart';
import 'models.dart';
import 'my_games_window.dart';

/// The most people whose games the server compares, besides this person.
const _mostOthers = 49;

/// The games that the person has in common with others on the server on screen.
class GamesInCommonView extends StatefulWidget {
  const GamesInCommonView({
    super.key,
    required this.session,
    required this.settings,
    required this.people,
  });

  final Session session;
  final Settings settings;

  /// Whom to compare with at first. Those who are not on this server don't count.
  final Iterable<String> people;

  @override
  State<GamesInCommonView> createState() => _GamesInCommonViewState();
}

class _GamesInCommonViewState extends State<GamesInCommonView> {
  late final _serverId = widget.session.serverId!;
  late final String _me = widget.session.account.id;
  late Set<String> _others = {
    ...widget.people
        .where((id) => id != _me && widget.session.memberOf(id) != null)
        .take(_mostOthers),
  };

  /// Whether the person chooses whom to compare with.
  late bool _isPicking = _others.isEmpty;
  GameComparison? _found;
  ApiException? _problem;

  @override
  void initState() {
    super.initState();
    if (!_isPicking) unawaited(_compare());
    unawaited(_findSeveral());
  }

  /// The list shows without the signs until they are there.
  Future<void> _findSeveral() async {
    await widget.session.steam?.findSeveral();
    if (mounted) setState(() {});
  }

  Future<void> _compare() async {
    final others = _others;
    setState(() {
      _isPicking = false;
      _found = null;
      _problem = null;
    });
    GameComparison? found;
    ApiException? problem;
    try {
      found = await widget.session.api.compareGames(_serverId, others);
    } on ApiException catch (error) {
      problem = error;
    }
    // The person may have picked others meanwhile.
    if (!mounted || !identical(others, _others)) return;
    setState(() {
      _found = found;
      _problem = problem;
    });
  }

  Future<void> _openMyGames() async {
    await showMyGames(context, widget.session, widget.settings);
    unawaited(_findSeveral());
    // What the person shares may be different now.
    if (mounted && !_isPicking) await _compare();
  }

  String _nameOf(String id) => widget.session.nameOf(id, serverId: _serverId);

  void _pick(String id, {required bool isPicked}) => setState(
    () => _others = isPicked ? {..._others, id} : ({..._others}..remove(id)),
  );

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topLeft,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 640),
      child: Material(
        type: MaterialType.transparency,
        child: CustomScrollView(
          slivers: [
            SliverPadding(
              padding: context.palette.page(top: 12),
              sliver: SliverMainAxisGroup(
                slivers: [
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 20),
                      child: Wrap(
                        spacing: 12,
                        runSpacing: 12,
                        children: [
                          if (_isPicking)
                            FilledButton(
                              onPressed: _others.isEmpty
                                  ? null
                                  : () => unawaited(_compare()),
                              child: const Text('Find games'),
                            )
                          else
                            OutlinedButton(
                              onPressed: () =>
                                  setState(() => _isPicking = true),
                              child: const Text('Change people'),
                            ),
                          OutlinedButton(
                            onPressed: () => unawaited(_openMyGames()),
                            child: const Text('My games'),
                          ),
                        ],
                      ),
                    ),
                  ),
                  ...(_isPicking ? _picker() : _answer()),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );

  List<Widget> _picker() {
    final people = [
      for (final member in widget.session.members)
        if (member.id != _me) member,
    ];
    return [
      SliverToBoxAdapter(
        child: people.isEmpty
            ? const Text('Nobody else is on this server yet.')
            : const PageHeading('Who wants to play?'),
      ),
      SliverList.builder(
        itemCount: people.length,
        itemBuilder: (_, index) {
          final person = people[index];
          final isPicked = _others.contains(person.id);
          return CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(person.displayName),
            value: isPicked,
            onChanged: !isPicked && _others.length >= _mostOthers
                ? null
                : (isPicked) => _pick(person.id, isPicked: isPicked!),
          );
        },
      ),
    ];
  }

  List<Widget> _answer() {
    if (_problem case final problem?) {
      final sharesNothing = problem.problem == ApiProblem.conflict;
      return [
        SliverToBoxAdapter(
          child: Note(
            icon: sharesNothing
                ? Icons.videogame_asset_outlined
                : Icons.warning_amber_rounded,
            text: sharesNothing
                ? 'To see which games you have in common, share yours first. '
                      'You see the list before anyone else does.'
                : problem.message,
            isBelow: true,
            action: OutlinedButton(
              onPressed: () =>
                  unawaited(sharesNothing ? _openMyGames() : _compare()),
              child: Text(sharesNothing ? 'Look at my games' : 'Try again'),
            ),
          ),
        ),
      ];
    }
    final found = _found;
    if (found == null) {
      return const [SliverToBoxAdapter(child: Text('Comparing games…'))];
    }

    final sharing = {_me, ..._others.difference(found.notSharing)};
    final silent = [
      for (final id in _others)
        if (found.notSharing.contains(id)) _nameOf(id),
    ];
    final all = <String>[];
    final allButOne = <({String name, String missing})>[];
    for (final (:name, :userIds) in found.games) {
      final missing = sharing.difference(userIds);
      if (missing.isEmpty) {
        all.add(name);
      } else if (missing.length == 1 && sharing.length > 2) {
        allButOne.add((name: name, missing: missing.single));
      }
    }
    final several = widget.session.steam?.forSeveral ?? const <String>{};
    bool isForSeveral(String name) => several.contains(foldedName(name));
    // Those for several people first, and otherwise in the order of the server.
    List<T> sorted<T>(List<T> games, String Function(T game) nameOf) => [
      ...games.where((game) => isForSeveral(nameOf(game))),
      ...games.where((game) => !isForSeveral(nameOf(game))),
    ];
    final others = [
      for (final id in sharing)
        if (id != _me) _nameOf(id),
    ];
    final shownAll = sorted(all, (name) => name);
    final shownAllButOne = sorted(allButOne, (game) => game.name);
    return [
      SliverList.list(
        children: [
          if (silent.isNotEmpty) ...[
            Muted(
              '${namesInWords(silent)} ${silent.length == 1 ? 'is' : 'are'} '
              'not sharing games.',
            ),
            const SizedBox(height: 16),
          ],
          if (others.isEmpty)
            const Text('There is nobody to compare your games with.')
          else ...[
            PageHeading(
              'You${others.length == 1 ? ' and' : ','} '
              '${namesInWords(others)} have',
            ),
            const SizedBox(height: 8),
            if (all.isEmpty) const Text('No game in common.'),
          ],
        ],
      ),
      SliverList.builder(
        itemCount: all.length,
        itemBuilder: (_, index) =>
            _Game(shownAll[index], isForSeveral: isForSeveral(shownAll[index])),
      ),
      if (allButOne.isNotEmpty) ...[
        const SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.only(top: 20, bottom: 8),
            child: PageHeading('All but one of you have'),
          ),
        ),
        SliverList.builder(
          itemCount: allButOne.length,
          itemBuilder: (_, index) {
            final (:name, :missing) = shownAllButOne[index];
            return _Game(
              name,
              isForSeveral: isForSeveral(name),
              about: missing == _me
                  ? "You don't have it"
                  : "${_nameOf(missing)} doesn't have it",
            );
          },
        ),
      ],
      if (all.isNotEmpty || allButOne.isNotEmpty)
        const SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.only(top: 20),
            child: Muted(
              "Null9 can't tell whether a game works between stores, such as "
              'Steam and Epic Games. Check that first.',
            ),
          ),
        ),
    ];
  }
}

class _Game extends StatelessWidget {
  const _Game(this.name, {required this.isForSeveral, this.about});

  final String name;
  final bool isForSeveral;
  final String? about;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: MergeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(name, style: const TextStyle(fontSize: 16)),
          if (isForSeveral) const Muted('For several people'),
          if (about case final about?) Muted(about),
        ],
      ),
    ),
  );
}
