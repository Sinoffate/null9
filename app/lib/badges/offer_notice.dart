import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../state/session.dart';
import '../theme/palette.dart';
import 'badge_parts.dart';
import 'offer_window.dart';
import 'offered_badges.dart';

/// Says that this person was given a badge, in a corner. It takes no focus and covers nothing
/// of a call, and goes away by itself.
class OfferNotice extends StatefulWidget {
  const OfferNotice({
    super.key,
    required this.session,
    required this.offers,
    required this.onOpen,
  });

  final Session session;
  final OfferedBadges offers;
  final void Function(BadgeOffer offer) onOpen;

  @override
  State<OfferNotice> createState() => _OfferNoticeState();
}

class _OfferNoticeState extends State<OfferNotice> with WidgetsBindingObserver {
  static const _time = Duration(seconds: 15);

  BadgeOffer? _offer;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.offers.addListener(_onChange);
    _offer = widget.offers.notice;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _count(isAgain: true);
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    widget.offers.removeListener(_onChange);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) =>
      _count(isAgain: true);

  void _onChange() {
    final old = _offer?.badge.id;
    setState(() => _offer = widget.offers.notice);
    _count(isAgain: _offer?.badge.id != old);
  }

  /// Only the time counts in which the person could see it.
  void _count({required bool isAgain}) {
    if (!isAgain) return;
    _timer?.cancel();
    final offer = _offer;
    final state = WidgetsBinding.instance.lifecycleState;
    if (offer == null ||
        !(ModalRoute.isCurrentOf(context) ?? true) ||
        (state != null && state != AppLifecycleState.resumed)) {
      return;
    }
    _timer = Timer(_time, () => widget.offers.miss(offer));
  }

  @override
  Widget build(BuildContext context) {
    final offer = _offer;
    final size = MediaQuery.sizeOf(context);
    // An edge bar has no room for it. The badge waits on the profile.
    if (offer == null || size.width < 300) return const SizedBox.shrink();
    final palette = context.palette;
    return SafeArea(
      child: Padding(
        // Below the row with the servers, far from the buttons of a call.
        padding: const EdgeInsets.fromLTRB(12, 56, 12, 12),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Material(
            color: palette.panel,
            elevation: 6,
            shape: RoundedRectangleBorder(
              borderRadius: palette.corners,
              side: BorderSide(color: palette.line),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
              child: Row(
                spacing: 8,
                children: [
                  const Icon(badgeIcon),
                  Expanded(
                    child: Text(
                      offerTitle(widget.session, offer),
                      style: const TextStyle(fontSize: 16),
                    ),
                  ),
                  TextButton(
                    onPressed: () => widget.onOpen(offer),
                    child: const Text('Look at it'),
                  ),
                  IconButton(
                    tooltip: 'Close this notice',
                    onPressed: () => widget.offers.see(offer),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
