import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/host_info.dart';
import '../message_body/message_body.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';

/// What a server says about whoever runs it, as plain text: it is all in their words.
class HostPanel extends StatelessWidget {
  const HostPanel({
    super.key,
    required this.info,
    this.joining,
    this.isOnlyContact = false,
    this.openLink = openInBrowser,
  });

  final HostInfo info;

  /// The address, for someone who is about to make an account there.
  final String? joining;

  /// Leaves out the rest, such as the youngest age, where someone needs help. That could
  /// keep a younger person from asking for it.
  final bool isOnlyContact;
  final OpenLink openLink;

  Future<void> _copy(BuildContext context, String contact) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    await Clipboard.setData(ClipboardData(text: contact));
    messenger?.showSnackBar(const SnackBar(content: Text('Contact copied.')));
  }

  Future<void> _open(BuildContext context, Uri address) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    var isOpen = false;
    try {
      isOpen = await openLink(address);
    } on Exception {
      // The message below covers it.
    }
    if (!isOpen) {
      messenger?.showSnackBar(
        const SnackBar(content: Text('Could not open a browser.')),
      );
    }
  }

  List<Widget> _lines(BuildContext context) {
    if (isOnlyContact && info.name == null && info.contact == null) {
      return [const Text("This server doesn't say who runs it.")];
    }
    if (info.saysNothing) {
      return [
        Text(
          'This server does not say who runs it, or how old you must be.'
          '${joining == null ? '' : ' If you are not sure, ask the person who '
                    'invited you.'}',
        ),
      ];
    }
    final contact = info.contact;
    final isHidden = StreamerScope.hidesDetails(context);
    const hidden = 'hidden by streamer mode';
    final age = info.youngestAge;
    return [
      const Text('This server says:'),
      Text('Run by: ${info.name ?? 'not given'}'),
      if (contact == null)
        const Text('Contact: not given')
      else
        _Line(
          text: 'Contact: ${isHidden ? hidden : contact}',
          button: 'Copy',
          label: 'Copy the contact',
          onPressed: () => _copy(context, contact),
        ),
      if (!isOnlyContact) ...[
        if (info.privacy case final address?)
          _Line(
            text: 'Privacy notice: ${isHidden ? hidden : address}',
            button: 'Open',
            label: 'Open the privacy notice',
            onPressed: () => _open(context, address),
          ),
        if (age == null)
          const Text('This server does not give a youngest age.')
        else
          Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: 'You must be at least $age to use this server.',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                if (joining != null)
                  const TextSpan(
                    text: " If you are younger, please don't make an account.",
                  ),
              ],
            ),
          ),
        if (contact != null)
          const Text(
            'Questions, or want an account removed? Use the contact above.',
          ),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      container: true,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: palette.panel,
          border: Border.all(color: palette.line),
          borderRadius: palette.corners,
        ),
        child: DefaultTextStyle.merge(
          style: TextStyle(fontSize: 16, height: 1.4, color: palette.text),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 10,
            children: [
              if (joining case final address?)
                Text(
                  StreamerScope.hidesDetails(context)
                      ? 'You are joining a server'
                      : 'You are joining $address',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ..._lines(context),
            ],
          ),
        ),
      ),
    );
  }
}

/// Text that wraps, with a button after it.
class _Line extends StatelessWidget {
  const _Line({
    required this.text,
    required this.button,
    required this.label,
    required this.onPressed,
  });

  final String text;
  final String button;

  /// What the button is for, for a screen reader.
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Row(
    spacing: 8,
    children: [
      Expanded(child: Text(text)),
      OutlinedButton(
        onPressed: onPressed,
        child: Text(button, semanticsLabel: label),
      ),
    ],
  );
}
