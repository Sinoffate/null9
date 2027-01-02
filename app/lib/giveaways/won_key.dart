import 'package:material_ui/material_ui.dart';

import '../direct/direct_gifts.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'giveaway_view.dart';
import 'shown_key.dart';

/// A private message that brought a key, or that took one to a winner.
class WonKey extends StatelessWidget {
  const WonKey({
    super.key,
    required this.gift,
    required this.from,
    required this.to,
  });

  final GiftedKey gift;

  /// Who gave it away.
  final String from;

  /// Who won it, for whoever gave it away. Null for the winner.
  final String? to;

  @override
  Widget build(BuildContext context) {
    final channel = StreamerScope.safeText(context, gift.channel);
    final key = gift.key;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        GiveawayFrame(
          children: [
            GiveawaySign(to == null ? 'You won a key' : 'The key that $to won'),
            GameName(gift.game),
            if (key != null) ShownKey(key),
            QuietLine(
              icon: Icons.info_outline,
              text: key != null || to == null
                  ? 'From the giveaway in $channel.'
                  : 'From the giveaway in $channel. Your devices don\'t keep '
                        'the key.',
            ),
          ],
        ),
        Text(
          to == null
              ? "Sent by $from's Null9 after the draw"
              : 'Sent by your Null9 after the draw',
          style: TextStyle(fontSize: 14, color: context.palette.muted),
        ),
      ],
    );
  }
}
