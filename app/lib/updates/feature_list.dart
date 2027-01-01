import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../message_body/message_body.dart' show OpenLink;

/// The public page with what is being built, what is planned, and new ideas. Installed apps
/// keep this address, so the page has to stay there.
const featureListPage = 'https://claude.ai/artifact/KhrCSRLh9sXuSbX3c865XX';

/// Leads to the feature list. Nothing is sent anywhere before the press.
class FeatureListLink extends StatefulWidget {
  const FeatureListLink({super.key, required this.openLink});

  final OpenLink openLink;

  @override
  State<FeatureListLink> createState() => _FeatureListLinkState();
}

class _FeatureListLinkState extends State<FeatureListLink> {
  bool _hasFailed = false;

  Future<void> _open() async {
    bool isOpen;
    try {
      isOpen = await widget.openLink(Uri.parse(featureListPage));
    } on PlatformException {
      isOpen = false;
    }
    if (mounted) setState(() => _hasFailed = !isOpen);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text('What comes next', style: theme.textTheme.titleLarge),
        ),
        const SizedBox(height: 8),
        const Text('See what is being built, what is planned, and new ideas.'),
        const SizedBox(height: 8),
        OutlinedButton(
          onPressed: _open,
          child: const Text('Open the feature list'),
        ),
        const SizedBox(height: 8),
        Text(
          'This opens a page on claude.ai in your browser. That website sees '
          'your internet address, as any website does.',
          style: theme.textTheme.bodySmall,
        ),
        if (_hasFailed)
          Semantics(
            liveRegion: true,
            child: Text(
              'Your browser did not open. The address is $featureListPage',
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
      ],
    );
  }
}
