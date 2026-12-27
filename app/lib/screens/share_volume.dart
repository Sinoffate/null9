import 'package:material_ui/material_ui.dart';

import '../call/watching.dart';
import '../state/call_volumes.dart';
import '../state/session.dart';
import '../stream_details/hover_panel.dart';
import '../theme/palette.dart';

/// Opens how loud the sound of a share is for this person alone.
class ShareVolumeButton extends StatefulWidget {
  const ShareVolumeButton({
    super.key,
    required this.session,
    required this.share,
    this.onHold,
  });

  final Session session;
  final WatchedShare share;

  /// Hears whether the panel is open.
  final ValueChanged<bool>? onHold;

  @override
  State<ShareVolumeButton> createState() => _ShareVolumeButtonState();
}

class _ShareVolumeButtonState extends State<ShareVolumeButton> {
  /// What it goes back to after being silenced here. It outlives the panel.
  double _before = 1;

  static String _inWords(double volume) => '${(volume * 100).round()}%';

  void _change(double volume) =>
      widget.session.calls.watching.setVolume(widget.share, volume);

  void _silence() {
    final now = widget.share.volume;
    if (now == 0) return _change(_before);
    _before = now;
    _change(0);
  }

  @override
  Widget build(BuildContext context) {
    final ShareVolumeButton(:session, :share) = widget;
    return ValueListenableBuilder(
      valueListenable: session.calls.state,
      builder: (context, call, _) {
        final isDeafened =
            call.isDeafened && session.callChannel?.id == share.channelId;
        final icon = isDeafened || share.volume == 0
            ? Icons.volume_off_outlined
            : Icons.volume_up_outlined;
        return HoverPanel(
          label: "Volume of ${share.name}'s screen",
          icon: icon,
          onOpen: widget.onHold,
          builder: (context) => Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 4,
            children: [
              IconButton(
                tooltip: share.volume == 0
                    ? 'Hear this share'
                    : 'Silence this share',
                onPressed: _silence,
                icon: Icon(icon),
              ),
              SizedBox(
                width: 200,
                child: MergeSemantics(
                  child: Semantics(
                    label: "Volume of ${share.name}'s screen, for you",
                    child: Slider(
                      value: share.volume,
                      max: CallVolumes.loudest,
                      divisions: 20,
                      label: _inWords(share.volume),
                      semanticFormatterCallback: _inWords,
                      onChanged: _change,
                    ),
                  ),
                ),
              ),
              Text(
                isDeafened
                    ? "You are deafened, so you don't hear it."
                    : _inWords(share.volume),
                style: TextStyle(fontSize: 14, color: context.palette.muted),
              ),
            ],
          ),
        );
      },
    );
  }
}
