import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../permissions/parts.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import 'badge_parts.dart';
import 'offered_badges.dart';

/// Who gave this person the badge of [offer], as a sentence.
String offerTitle(Session session, BadgeOffer offer) =>
    switch (offer.badge.givenByName) {
      _ when offer.badge.givenBy == session.account.id =>
        'You gave yourself a badge',
      final name? => '$name gave you a badge',
      null => 'You were given a badge',
    };

/// Asks about each badge that waits for an answer. Closes once there are none.
Future<void> showOffers(
  BuildContext context,
  Session session,
  OfferedBadges offers,
) => showDialog<void>(
  context: context,
  // It opens by itself, so a click that was meant for something else must not close it.
  barrierDismissible: false,
  builder: (_) => _OfferWindow(session: session, offers: offers),
);

class _OfferWindow extends StatefulWidget {
  const _OfferWindow({required this.session, required this.offers});

  final Session session;
  final OfferedBadges offers;

  @override
  State<_OfferWindow> createState() => _OfferWindowState();
}

class _OfferWindowState extends State<_OfferWindow> {
  // The last one stays while the window closes.
  late BadgeOffer _offer = widget.offers.all.first;
  bool _isBusy = false;
  String? _problem;

  @override
  void initState() {
    super.initState();
    widget.offers.addListener(_onChange);
  }

  @override
  void dispose() {
    widget.offers.removeListener(_onChange);
    super.dispose();
  }

  void _onChange() {
    final all = widget.offers.all;
    if (all.isEmpty) {
      // Another window can be on top of this one.
      if (ModalRoute.of(context) case final route? when route.isActive) {
        Navigator.of(context).removeRoute(route);
      }
      return;
    }
    // One that arrives must not take the place of the one that the person is about to answer.
    final now = all.where((one) => one.badge.id == _offer.badge.id).firstOrNull;
    setState(() {
      if (now == null) _problem = null;
      _offer = now ?? all.first;
    });
  }

  Future<void> _answer({required bool isShown}) async {
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      await widget.offers.answer(_offer, isShown: isShown);
    } on ApiException catch (error) {
      _problem = error.message;
    }
    if (mounted) setState(() => _isBusy = false);
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final (:serverId, :badge) = _offer;
    final server = session.servers
        .where((server) => server.id == serverId)
        .firstOrNull;
    return AlertDialog(
      scrollable: true,
      title: Row(
        spacing: 12,
        children: [
          const Icon(badgeIcon),
          Expanded(child: Text(offerTitle(session, _offer))),
          IconButton(
            tooltip: 'Decide later',
            onPressed: () => Navigator.pop(context),
            icon: const Icon(Icons.close),
          ),
        ],
      ),
      content: SizedBox(
        width: 420,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 16,
          children: [
            Muted(
              'It shows on your profile in ${server?.name ?? 'that server'} if '
              'you want it.',
              size: 16,
            ),
            BadgeCard(badge, own: session.emojiOf(serverId)),
            if (_problem case final problem?) Problem(problem),
          ],
        ),
      ),
      actions: [
        OutlinedButton(
          onPressed: _isBusy ? null : () => _answer(isShown: false),
          child: const Text('No, thanks'),
        ),
        FilledButton(
          onPressed: _isBusy ? null : () => _answer(isShown: true),
          child: const Text('Show it'),
        ),
      ],
    );
  }
}
