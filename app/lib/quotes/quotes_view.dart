import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'add_quote.dart';
import 'models.dart';
import 'quote_book.dart';
import 'quote_card.dart';
import 'random_quote.dart';

/// The quote book of the server on screen, with what was said last on top.
class QuotesView extends StatefulWidget {
  const QuotesView({
    super.key,
    required this.session,
    required this.onShowMessage,
  });

  final Session session;
  final void Function(Message message) onShowMessage;

  @override
  State<QuotesView> createState() => _QuotesViewState();
}

class _QuotesViewState extends State<QuotesView> {
  static const _gap = 12.0;

  /// How many quotes are left when older ones load.
  static const _early = 16;

  final _scroll = ScrollController();
  late final Listenable _news = Listenable.merge([_session, _book]);
  bool _isBusy = false;
  String? _problem;

  /// The quote that the person came to see.
  String? _marked;
  final _markedCard = GlobalKey();

  Session get _session => widget.session;
  QuoteBook get _book => _session.quoteBook;

  @override
  void initState() {
    super.initState();
    _news.addListener(_onNews);
    _follow();
  }

  @override
  void dispose() {
    _news.removeListener(_onNews);
    _scroll.dispose();
    super.dispose();
  }

  void _onNews() {
    _follow();
    setState(() {});
  }

  void _follow() {
    final serverId = _session.serverId;
    if (serverId == null) return;
    // After a problem, the person decides when to try again.
    if (_book.isStale(serverId) && _book.problemOf(serverId) == null) {
      unawaited(_book.load(serverId));
    }
    if (_book.takeWanted() case final id?) {
      _marked = id;
      unawaited(_goTo(serverId, id));
    }
  }

  void _loadAgain() {
    unawaited(_book.load(_session.serverId!));
    setState(() {});
  }

  /// The place of the last quote that is on or near the screen.
  int _furthest = 0;

  /// Loads older quotes once the end is near. The length of the page does not tell, because
  /// it only follows new quotes when someone scrolls.
  void _look() {
    if (!mounted || _isBusy || _problem != null) return;
    final serverId = _session.serverId;
    if (serverId == null || !_book.hasMore(serverId)) return;
    if (_furthest + _early < _book.of(serverId)!.length) return;
    unawaited(_loadOlder(serverId));
  }

  void _lookSoon() =>
      WidgetsBinding.instance.addPostFrameCallback((_) => _look());

  Future<void> _loadOlder(String serverId) async {
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      await _book.loadOlder(serverId);
    } on ApiException catch (error) {
      _problem = error.message;
    }
    if (!mounted) return;
    setState(() => _isBusy = false);
    // What came may not fill the page.
    _lookSoon();
  }

  /// Loads the book as far as the quote [id], and scrolls to it.
  Future<void> _goTo(String serverId, String id) async {
    try {
      await _book.reach(serverId, id);
    } on ApiException {
      // The page says so.
      return;
    }
    // Only what is near the screen has a height, so this goes page by page.
    while (mounted && _marked == id) {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || !_scroll.hasClients) return;
      if (_markedCard.currentContext case final card? when card.mounted) {
        return Scrollable.ensureVisible(card, alignment: 0.3);
      }
      final position = _scroll.position;
      if (position.extentAfter == 0) return;
      _scroll.jumpTo(
        (position.pixels + position.viewportDimension).clamp(
          0,
          position.maxScrollExtent,
        ),
      );
      WidgetsBinding.instance.scheduleFrame();
    }
  }

  Widget _instead({
    required IconData icon,
    required String title,
    required String text,
    Widget? action,
  }) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(
        border: Border.all(color: palette.line),
        borderRadius: palette.corners,
      ),
      child: Column(
        spacing: 12,
        children: [
          Icon(icon, size: 30),
          Text(title, textAlign: TextAlign.center, style: palette.heading(18)),
          Text(
            text,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 15, color: palette.muted),
          ),
          ?action,
        ],
      ),
    );
  }

  /// Every second one of [quotes], from the one at [first] on.
  Widget _column(List<Quote> quotes, {int first = 0, int of = 1}) =>
      SliverList.builder(
        itemCount: (quotes.length - first + of - 1) ~/ of,
        itemBuilder: (context, index) {
          final at = first + index * of;
          final quote = quotes[at];
          _furthest = max(_furthest, at);
          if (at + _early >= quotes.length) _lookSoon();
          final isMarked = quote.id == _marked;
          return Padding(
            key: ValueKey(quote.id),
            padding: const EdgeInsets.only(bottom: _gap),
            child: QuoteCard(
              key: isMarked ? _markedCard : null,
              session: _session,
              quote: quote,
              onShowMessage: widget.onShowMessage,
              isMarked: isMarked,
            ),
          );
        },
      );

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final serverId = _session.serverId;
    if (serverId == null) return const SizedBox.shrink();
    final quotes = _book.of(serverId);
    final problem = _book.problemOf(serverId);
    final again = OutlinedButton(
      onPressed: _loadAgain,
      child: const Text('Try again'),
    );
    if (quotes == null) {
      if (problem == null) {
        return const Center(child: Text('Loading the quotes…'));
      }
      return ListView(
        padding: palette.page(),
        children: [
          _instead(
            icon: Icons.warning_amber_rounded,
            title: 'The quotes could not be loaded',
            text: problem.message,
            action: again,
          ),
        ],
      );
    }
    return LayoutBuilder(
      builder: (context, box) {
        final isWide =
            box.maxWidth >= MediaQuery.textScalerOf(context).scale(720);
        final sides = EdgeInsets.symmetric(horizontal: palette.inset);
        Widget one(Widget child) => SliverPadding(
          padding: sides.copyWith(bottom: 16),
          sliver: SliverToBoxAdapter(child: child),
        );
        return CustomScrollView(
          key: PageStorageKey('quotes of $serverId'),
          controller: _scroll,
          slivers: [
            const SliverToBoxAdapter(child: SizedBox(height: 16)),
            if (problem != null)
              one(Note(text: problem.message, action: again)),
            if (quotes.isEmpty)
              one(
                _instead(
                  icon: Icons.format_quote,
                  title: 'No quotes yet',
                  text: _session.mayTypeQuotes
                      ? 'Save one from the menu of a message, or type what '
                            'someone said.'
                      : 'When someone saves a quote, it shows here.',
                  action: _session.mayTypeQuotes
                      ? FilledButton.icon(
                          onPressed: () =>
                              unawaited(showAddQuote(context, _session)),
                          icon: const Icon(Icons.add),
                          label: const Text('Add a quote'),
                        )
                      : null,
                ),
              )
            else
              SliverPadding(
                padding: sides,
                sliver: isWide
                    ? SliverCrossAxisGroup(
                        slivers: [
                          _column(quotes, of: 2),
                          const SliverConstrainedCrossAxis(
                            maxExtent: _gap,
                            sliver: SliverToBoxAdapter(
                              child: SizedBox(width: _gap),
                            ),
                          ),
                          _column(quotes, first: 1, of: 2),
                        ],
                      )
                    : _column(quotes),
              ),
            if (_problem case final text?)
              one(
                Note(
                  text: text,
                  action: OutlinedButton(
                    onPressed: () => unawaited(_loadOlder(serverId)),
                    child: const Text('Try again'),
                  ),
                ),
              )
            else if (_book.hasMore(serverId))
              one(const Center(child: Text('Loading older quotes…'))),
          ],
        );
      },
    );
  }
}

/// The buttons of the quote book: a random quote, and typing one.
class QuoteButtons extends StatelessWidget {
  const QuoteButtons({
    super.key,
    required this.session,
    required this.onShowMessage,
    this.isBar = false,
  });

  final Session session;
  final void Function(Message message) onShowMessage;

  /// Whether they are in a bar of their own below the quotes, instead of beside the title.
  final bool isBar;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([session, session.quoteBook]),
    builder: (context, _) {
      final serverId = session.serverId;
      final count = session.quoteBook.of(serverId ?? '')?.length ?? 0;
      final buttons = [
        if (count >= 2)
          OutlinedButton.icon(
            onPressed: () => unawaited(
              showRandomQuote(context, session, onShowMessage: onShowMessage),
            ),
            icon: const Icon(Icons.shuffle),
            label: const Text('Random one'),
          ),
        // An empty book has this button in the middle.
        if (count > 0 && session.mayTypeQuotes)
          FilledButton.icon(
            onPressed: () => unawaited(showAddQuote(context, session)),
            icon: const Icon(Icons.add),
            label: const Text('Add a quote'),
          ),
      ];
      if (buttons.isEmpty) return const SizedBox.shrink();
      if (!isBar) {
        return Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 10,
          children: buttons,
        );
      }
      final palette = context.palette;
      return Container(
        padding: EdgeInsets.symmetric(horizontal: palette.inset, vertical: 12),
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: palette.line)),
        ),
        child: hasLargeText(context)
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 8,
                children: buttons,
              )
            : Row(
                spacing: 10,
                children: [for (final one in buttons) Expanded(child: one)],
              ),
      );
    },
  );
}
