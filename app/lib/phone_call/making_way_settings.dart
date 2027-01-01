import 'package:material_ui/material_ui.dart';

import 'making_way.dart';

/// What happens to a call when the phone of this person rings.
class MakingWaySettings extends StatelessWidget {
  const MakingWaySettings({super.key, required this.way});

  final MakingWay way;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: way,
    builder: (context, _) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        Semantics(
          header: true,
          child: Text(
            'When your phone rings',
            style: Theme.of(context).textTheme.titleSmall,
          ),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Make way for a phone call'),
          subtitle: const Text(
            'When your phone rings, Null9 mutes you and goes quiet. You stay in '
            'the call.',
          ),
          value: way.isOn,
          onChanged: (isOn) => way.isOn = isOn,
        ),
        if (way.isOn)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Unmute me afterwards'),
            subtitle: const Text(
              'Only if the phone call muted you, and not you or a moderator. '
              'People in the room with you may be heard.',
            ),
            value: way.unmutes,
            onChanged: (unmutes) => way.unmutes = unmutes,
          ),
      ],
    ),
  );
}
