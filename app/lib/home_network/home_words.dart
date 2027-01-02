import 'package:material_ui/material_ui.dart';

/// Such as "Mar 12, 2027", in the person's own way.
String dayText(BuildContext context, DateTime at) =>
    MaterialLocalizations.of(context).formatShortDate(at.toLocal());

/// Shows what doesn't work without internet.
Future<void> showWhatNeedsInternet(BuildContext context) => showDialog<void>(
  context: context,
  builder: (context) => AlertDialog(
    title: const Text('Without internet'),
    scrollable: true,
    content: SizedBox(
      width: 480,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          const Text(
            'This waits until the internet is back:',
            style: TextStyle(fontSize: 16),
          ),
          for (final one in [
            'People who are not here. They see that the server does not answer.',
            'Invites by link, and previews of links.',
            'Plex from outside.',
            'Updates, and news of games.',
            'Signing in with a login service that stands elsewhere.',
          ])
            _Point(one),
        ],
      ),
    ),
    actions: [
      FilledButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Close'),
      ),
    ],
  ),
);

class _Point extends StatelessWidget {
  const _Point(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 10,
      children: [
        const ExcludeSemantics(
          child: Text('•', style: TextStyle(fontSize: 16)),
        ),
        Expanded(child: Text(text, style: const TextStyle(fontSize: 16))),
      ],
    ),
  );
}
