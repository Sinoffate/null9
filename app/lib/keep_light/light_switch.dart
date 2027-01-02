import 'package:material_ui/material_ui.dart';

import '../state/settings.dart';
import '../theme/palette.dart';
import 'light_offer.dart';

/// The switch that lets nothing in the app move by itself.
class LightSwitch extends StatelessWidget {
  const LightSwitch({super.key, required this.settings});

  final Settings settings;

  @override
  Widget build(BuildContext context) {
    final isPhone = Theme.of(context).platform == TargetPlatform.android;
    // What the system asks for, without this switch.
    final isStillAnyway = View.of(context)
        .platformDispatcher
        .accessibilityFeatures
        .disableAnimations;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Keep it light'),
          subtitle: Text(
            'For a slow ${isPhone ? 'phone' : 'computer'}, or if you like it calm. '
            'Moving pictures, backdrops and floating reactions stand still. '
            'Everything still works.',
          ),
          value: settings.keepsLight,
          onChanged: (isOn) => settings.keepsLight = isOn,
        ),
        if (isStillAnyway)
          const _Line(
            icon: Icons.info_outline,
            text:
                'Your system asks for less motion, so most things stand still '
                'already.',
          ),
      ],
    );
  }
}

/// Below a choice that changes nothing while [Settings.keepsLight].
class StandsStill extends StatelessWidget {
  const StandsStill({super.key});

  @override
  Widget build(BuildContext context) => const _Line(
    icon: lightIcon,
    text: 'Stands still, because Null9 keeps it light',
  );
}

class _Line extends StatelessWidget {
  const _Line({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Row(
    spacing: 8,
    children: [
      Icon(icon, size: 16, color: context.palette.muted),
      Expanded(
        child: Text(
          text,
          style: TextStyle(fontSize: 14, color: context.palette.muted),
        ),
      ),
    ],
  );
}
