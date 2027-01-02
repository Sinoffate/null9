import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../permissions/parts.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'pet_card.dart';
import 'pet_drawing.dart';
import 'pet_picture.dart';

/// Whether [channel] can have a pet. A temporary channel is gone after a call, and in the away
/// channel nobody spends an evening.
bool canHavePet(Session session, Channel channel) =>
    session.triesLater &&
    channel.knowsPets &&
    channel.kind == ChannelKind.voice &&
    channel.temporary == null &&
    session.server?.away?.channelId != channel.id;

/// Lets the person choose a pet for [channel], and give it a name.
Future<void> showAddPet(
  BuildContext context,
  Session session,
  Channel channel,
) => showDialog<void>(
  context: context,
  builder: (_) => _AddPet(session: session, channel: channel),
);

class _AddPet extends StatefulWidget {
  const _AddPet({required this.session, required this.channel});

  final Session session;
  final Channel channel;

  @override
  State<_AddPet> createState() => _AddPetState();
}

class _AddPetState extends State<_AddPet> {
  final _name = TextEditingController();
  var _kind = PetKind.pebble;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final name = _name.text.trim();
    checkPetName(name);
    await widget.session.api.permissions.setPet(
      widget.channel.id,
      name: name,
      kind: _kind.name,
    );
    await widget.session.reload();
  }

  @override
  Widget build(BuildContext context) => ActionDialog(
    session: widget.session,
    title: 'Add a pet to ${widget.channel.name}',
    action: 'Add it',
    onAction: _name.text.trim().isEmpty ? null : _add,
    children: [
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 6,
        children: [
          const Text('Kind', style: TextStyle(fontSize: 15)),
          Row(
            spacing: 10,
            children: [
              for (final kind in PetKind.values)
                Expanded(
                  child: _KindCard(
                    kind: kind,
                    isPicked: kind == _kind,
                    onTap: () => setState(() => _kind = kind),
                  ),
                ),
            ],
          ),
        ],
      ),
      LabelledField(
        label: 'Name',
        controller: _name,
        onChanged: (_) => setState(() {}),
      ),
      const Muted(
        'It starts small, and grows with every game night: a call here with at '
        'least 3 people for 30 minutes. The server keeps its name, its kind and '
        'that number, and not who was there.',
      ),
    ],
  );
}

class _KindCard extends StatelessWidget {
  const _KindCard({
    required this.kind,
    required this.isPicked,
    required this.onTap,
  });

  final PetKind kind;
  final bool isPicked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: isPicked,
      label: kind.label,
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        type: MaterialType.transparency,
        shape: RoundedRectangleBorder(
          borderRadius: palette.corners,
          side: BorderSide(
            width: 2,
            color: isPicked ? palette.warning : palette.line,
          ),
        ),
        child: InkWell(
          borderRadius: palette.corners,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(6, 4, 6, 12),
            child: Column(
              spacing: 6,
              children: [
                // As it will look soon, because the first size shows little of it.
                PetPicture(
                  kind: kind,
                  stage: 3,
                  pose: PetPose.awake,
                  isLively: false,
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  spacing: 4,
                  children: [
                    if (isPicked) const Icon(Icons.check, size: 18),
                    Flexible(
                      child: Text(
                        kind.label,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: isPicked ? FontWeight.bold : null,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
