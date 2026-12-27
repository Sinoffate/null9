import 'package:material_ui/material_ui.dart';

import '../call/watching.dart';
import '../state/call_volumes.dart';
import '../state/session.dart';
import '../theme/palette.dart';

/// How loud the sound of a share is for this person alone.
class ShareVolume extends StatefulWidget {
  const ShareVolume({super.key, required this.session, required this.share});

  final Session session;
  final WatchedShare share;

  @override
  State<ShareVolume> createState() => _ShareVolumeState();
}

class _ShareVolumeState extends State<ShareVolume> {
  /// What it goes back to after being silenced here.
  double _before = 1;

  static String _inWords(double volume) => '${(volume * 100).round()}%';

  @override
  Widget build(BuildContext context) {
    final ShareVolume(:session, :share) = widget;
    final calls = session.calls;
    void change(double volume) => calls.watching.setVolume(share, volume);
    return ValueListenableBuilder(
      valueListenable: calls.state,
      builder: (context, call, _) {
        final isDeafened =
            call.isDeafened && session.callChannel?.id == share.channelId;
        final isSilent = isDeafened || share.volume == 0;
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 4,
            children: [
              IconButton(
                tooltip: share.volume == 0
                    ? 'Hear this share'
                    : 'Silence this share',
                onPressed: () {
                  if (share.volume == 0) return change(_before);
                  _before = share.volume;
                  change(0);
                },
                icon: Icon(
                  isSilent
                      ? Icons.volume_off_outlined
                      : Icons.volume_up_outlined,
                ),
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
                      onChanged: change,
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
