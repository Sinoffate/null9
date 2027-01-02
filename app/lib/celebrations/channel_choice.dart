import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../permissions/parts.dart';
import '../state/session.dart';
import 'celebration.dart';

/// Where the server on screen celebrates people's days, for the page with its settings.
class CelebrationsChannel extends StatelessWidget {
  const CelebrationsChannel({
    super.key,
    required this.session,
    required this.picked,
    required this.onPicked,
  });

  final Session session;

  /// What the person picked and did not save yet, with null for no channel. Null while they
  /// picked nothing.
  final (String?,)? picked;

  /// Hears null when they pick what is saved already.
  final ValueChanged<(String?,)?> onPicked;

  /// In place of the id of a channel that this person can't see.
  static const _hidden = '';

  @override
  Widget build(BuildContext context) {
    final server = session.server!;
    return Loaded<OwnCelebrations>(
      // Only this answer says which channel it is.
      load: () => session.api.celebrations.of(server.id),
      version: (server.id, server.seq),
      builder: (context, own, _) {
        final saved = own.isOn ? own.channelId ?? _hidden : null;
        final channels = [
          for (final channel in server.channels)
            if (channel.kind == ChannelKind.text) channel,
        ];
        final isKnown = channels.any((one) => one.id == saved);
        // What was picked can be deleted meanwhile.
        final chosen = switch (picked) {
          (final id,) when id == null || channels.any((one) => one.id == id) =>
            id,
          _ => saved,
        };
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            InputDecorator(
              decoration: const InputDecoration(
                labelText: "Celebrate people's days in",
              ),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String?>(
                  value: chosen,
                  isExpanded: true,
                  isDense: true,
                  items: [
                    const DropdownMenuItem(
                      value: null,
                      child: Text('No channel'),
                    ),
                    if (saved != null && !isKnown)
                      DropdownMenuItem(
                        value: saved,
                        child: const Text("A channel that you can't see"),
                      ),
                    for (final channel in channels)
                      DropdownMenuItem(
                        value: channel.id,
                        child: Text(
                          channel.name,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (id) => onPicked(id == saved ? null : (id,)),
                ),
              ),
            ),
            const Muted(
              'Once a day at 9:00, only if there is something to celebrate. '
              'Members add their days themselves.',
            ),
          ],
        );
      },
    );
  }
}
