import 'package:material_ui/material_ui.dart';

import '../call/call_service.dart';
import '../call/share_support.dart';

class ShareChoice {
  const ShareChoice(this.source, this.frameRate, this.height);

  final ShareSource source;
  final int frameRate;

  /// The most lines to send. Null means full size.
  final int? height;
}

/// Asks what to share, how large, and at how many frames per second.
class ShareDialog extends StatefulWidget {
  const ShareDialog({super.key, required this.calls, this.limits});

  final CallService calls;

  /// What the server allows, in words. Null if it has no limit.
  final String? limits;

  @override
  State<ShareDialog> createState() => _ShareDialogState();
}

class _ShareDialogState extends State<ShareDialog> {
  final _frameRate = TextEditingController(text: '30');
  final _height = TextEditingController();
  List<ShareSource>? _sources;
  String? _problem;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _frameRate.dispose();
    _height.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final sources = await widget.calls.shareSources();
      if (mounted) setState(() => _sources = sources);
    } on CallException catch (error) {
      if (mounted) setState(() => _problem = error.message);
    }
  }

  void _pick(ShareSource source) {
    final frameRate = parseFrameRate(_frameRate.text);
    final (height, isHeightValid) = parseHeight(_height.text);
    if (frameRate == null || !isHeightValid) {
      final field = frameRate == null ? 'frames per second' : 'picture height';
      setState(() => _problem = 'For $field, enter a whole number from 1 up.');
      return;
    }
    Navigator.pop(context, ShareChoice(source, frameRate, height));
  }

  @override
  Widget build(BuildContext context) {
    final sources = _sources;
    return AlertDialog(
      title: const Text('Share your screen'),
      scrollable: true,
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.calls.shareSupport.desktopOffers)
              const Text(
                'Your desktop will ask which screen or window to share.',
              )
            else if (widget.calls.shareSupport.desktopAsks)
              const Text(
                'Your desktop will ask for permission, and may ask twice.',
              ),
            TextField(
              controller: _frameRate,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Frames per second'),
            ),
            TextField(
              controller: _height,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Picture height',
                helperText: 'Such as 1080 or 1440. Leave empty for full size.',
              ),
            ),
            if (widget.limits case final limits?) Text(limits),
            if (_problem case final problem?)
              Text(
                problem,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            const SizedBox(height: 12),
            if (sources == null && _problem == null)
              const Text('Looking for screens and windows…'),
            if (sources != null && sources.isEmpty)
              const Text('Nothing to share was found.'),
            for (final source in sources ?? const <ShareSource>[])
              ListTile(
                leading: Icon(
                  source.kind == ShareKind.screen
                      ? Icons.monitor
                      : Icons.web_asset,
                ),
                title: Text(source.name),
                onTap: () => _pick(source),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}
