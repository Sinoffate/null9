import 'package:material_ui/material_ui.dart';

import '../permissions/parts.dart';
import '../state/settings.dart';
import '../theme/palette.dart';

/// What others see of the person without them choosing it each time.
class StatusPage extends StatelessWidget {
  const StatusPage({super.key, required this.settings});

  final Settings settings;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topLeft,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 640),
      child: Material(
        type: MaterialType.transparency,
        child: ListView(
          padding: context.palette.page(top: 12),
          children: [
            Semantics(
              header: true,
              child: const Text(
                'What others see',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
            ),
            const SizedBox(height: 8),
            ListenableBuilder(
              listenable: settings,
              builder: (context, _) => SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Show when you are away'),
                subtitle: const Text(
                  'After 10 minutes in which you use none of your devices. '
                  'Others see that you are away, not since when. This is for '
                  'this device only, and a device that does not show it counts '
                  'as used while Null9 is open there.',
                ),
                value: settings.sharesIdle,
                onChanged: (isOn) => settings.sharesIdle = isOn,
              ),
            ),
            const Divider(height: 32),
            const Muted(
              'Others see "Do not disturb" when you choose it in the menu '
              'behind your picture. To be silent without showing it, use the '
              'switch under Notifications.',
            ),
          ],
        ),
      ),
    ),
  );
}
