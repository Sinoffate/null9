import 'package:material_ui/material_ui.dart';

import '../state/settings.dart';
import '../theme/palette.dart';
import 'streamer_mode.dart';

/// The page of the settings about streamer mode.
class StreamerPage extends StatelessWidget {
  const StreamerPage({super.key, required this.settings});

  final Settings settings;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: settings,
    builder: (context, _) {
      final muted = TextStyle(fontSize: 14, color: context.palette.muted);
      final isUsed = StreamerMode.useIn(settings) != StreamerModeUse.never;
      final isOn = StreamerScope.maybeOf(context)?.isOn ?? false;
      return Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Material(
            type: MaterialType.transparency,
            child: ListView(
              padding: context.palette.page(top: 12),
              children: [
                const Text(
                  'Streamer mode keeps private things off your screen while other '
                  'people can see it.',
                  style: TextStyle(fontSize: 16),
                ),
                const SizedBox(height: 4),
                Semantics(
                  liveRegion: true,
                  child: Text(isOn ? 'It is on now.' : 'It is off now.'),
                ),
                const SizedBox(height: 12),
                RadioGroup<StreamerModeUse>(
                  groupValue: StreamerMode.useIn(settings),
                  onChanged: (use) => StreamerMode.setUse(settings, use!),
                  child: Column(
                    children: [
                      for (final (use, title, text) in const [
                        (
                          StreamerModeUse.whileSharing,
                          'While I stream or share my screen',
                          'It turns on and off by itself.',
                        ),
                        (
                          StreamerModeUse.always,
                          'Always',
                          'For streaming to another site. Null9 does not notice '
                              'that by itself.',
                        ),
                        (StreamerModeUse.never, 'Never', null),
                      ])
                        RadioListTile(
                          contentPadding: EdgeInsets.zero,
                          value: use,
                          title: Text(title),
                          subtitle: text == null
                              ? null
                              : Text(text, style: muted),
                        ),
                    ],
                  ),
                ),
                Divider(color: context.palette.line),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Hide private details'),
                  subtitle: Text(
                    "The server's address and contact, your username in your account "
                    'and profile, invites, and the codes of two-factor sign-in. '
                    'Invites in messages too, but not in pictures or files. You '
                    'can still copy them.',
                    style: muted,
                  ),
                  value: StreamerMode.wantsHiding(settings),
                  onChanged: isUsed
                      ? (isOn) => StreamerMode.setHiding(settings, isOn: isOn)
                      : null,
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Hold back notifications'),
                  subtitle: Text(
                    'Messages wait as unread, and pokes until streamer mode is off. '
                    'You are still told when someone asks to watch your screen, or '
                    'when Null9 takes you out of a call. Those name nobody.',
                    style: muted,
                  ),
                  value: StreamerMode.wantsHolding(settings),
                  onChanged: isUsed
                      ? (isOn) => StreamerMode.setHolding(settings, isOn: isOn)
                      : null,
                ),
                if (settings.triesLater)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      'Still tell me about knocks and people going live',
                    ),
                    subtitle: Text(
                      'It never says who, where or what, because viewers may see it.',
                      style: muted,
                    ),
                    value: StreamerMode.tellsNews(settings),
                    onChanged: isUsed
                        ? (isOn) =>
                              StreamerMode.setTellingNews(settings, isOn: isOn)
                        : null,
                  ),
                const SizedBox(height: 12),
                Text(
                  'Warnings about encryption, recording and your microphone always '
                  'stay visible. So do names, channels and other messages.',
                  style: muted,
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}
