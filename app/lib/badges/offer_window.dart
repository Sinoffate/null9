import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../permissions/parts.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import 'badge_api.dart';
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

/// The name of the server where it was given.
String serverOfOffer(Session session, BadgeOffer offer) =>
    session.servers
        .where((server) => server.id == offer.serverId)
        .firstOrNull
        ?.name ??
    'that server';

/// Asks whether the person wants the badge of [offer] on their profile. Closes once it is
/// answered, also on another device, and when streamer mode holds it back.
Future<void> showOffer(
  BuildContext context,
  Session session,
  OfferedBadges offers,
  BadgeOffer offer,
) => showDialog<void>(
  context: context,
  builder: (_) => _OfferWindow(session: session, offers: offers, offer: offer),
);

/// Asks before a badge goes for good. True once it does. [onOpen] gets the route of the question.
Future<bool> askToRefuse(
  BuildContext context,
  Session session,
  GivenBadge badge,
  Future<void> Function() refuse, {
  void Function(Route<Object?>? route)? onOpen,
}) async {
  final isWaiting = badge.state == BadgeState.waiting;
  return await showDialog<bool>(
        context: context,
        builder: (context) {
          onOpen?.call(ModalRoute.of(context));
          return ActionDialog(
            session: session,
            title: isWaiting
                ? 'Refuse "${badge.name}"?'
                : 'Give "${badge.name}" back?',
            cancel: 'Keep it',
            action: isWaiting ? 'Refuse it' : 'Give it back',
            isHarmful: true,
            onAction: refuse,
            children: [
              Text(
                [
                  'It leaves your profile for good.',
                  if (badge.givenByName case final name?
                      when badge.givenBy != session.account.id)
                    '$name is not told.',
                ].join(' '),
                style: const TextStyle(fontSize: 16),
              ),
            ],
          );
        },
      ) ??
      false;
}

class _OfferWindow extends StatefulWidget {
  const _OfferWindow({
    required this.session,
    required this.offers,
    required this.offer,
  });

  final Session session;
  final OfferedBadges offers;
  final BadgeOffer offer;

  @override
  State<_OfferWindow> createState() => _OfferWindowState();
}

class _OfferWindowState extends State<_OfferWindow> {
  bool _isBusy = false;
  String? _problem;

  /// The question before a refusal, on top of this window.
  Route<Object?>? _refusal;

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
    final isHeldBack = widget.offers.isHeldBack;
    if (widget.offers.isWaiting(widget.offer) && !isHeldBack) return;
    // Another window can be on top of this one. After an answer the refusal closes by itself.
    for (final route in [if (isHeldBack) _refusal, ModalRoute.of(context)]) {
      if (route != null && route.isActive) {
        Navigator.of(context).removeRoute(route);
      }
    }
  }

  Future<void> _show() async {
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      await widget.offers.answer(widget.offer, isShown: true);
    } on ApiException catch (error) {
      _problem = error.message;
    }
    if (mounted) setState(() => _isBusy = false);
  }

  @override
  Widget build(BuildContext context) {
    final OfferedBadges offers = widget.offers;
    final session = widget.session;
    final (:serverId, :badge) = widget.offer;
    return AlertDialog(
      scrollable: true,
      title: Row(
        spacing: 12,
        children: [
          const Icon(badgeIcon),
          Expanded(child: Text(offerTitle(session, widget.offer))),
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
              'It shows on your profile in ${serverOfOffer(session, widget.offer)} '
              'if you want it.',
              size: 16,
            ),
            BadgeCard(badge, own: session.emojiOf(serverId)),
            if (_problem case final problem?) Problem(problem),
          ],
        ),
      ),
      actions: [
        OutlinedButton(
          onPressed: _isBusy
              ? null
              : () => unawaited(
                  askToRefuse(
                    context,
                    session,
                    badge,
                    () => offers.answer(widget.offer, isShown: false),
                    onOpen: (route) => _refusal = route,
                  ),
                ),
          child: const Text('No, thanks…'),
        ),
        FilledButton(
          onPressed: _isBusy ? null : _show,
          child: const Text('Show it'),
        ),
      ],
    );
  }
}
