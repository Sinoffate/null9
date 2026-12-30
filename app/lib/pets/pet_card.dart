import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../permissions/parts.dart';
import '../permissions/ranks.dart';
import '../screens/call_places.dart';
import '../state/session.dart';
import '../state/settings.dart';
import '../theme/palette.dart';
import '../ui/phone_sheet.dart';
import 'pet_drawing.dart';
import 'pet_picture.dart';

/// The most letters that a pet's name can have on the server.
const maxPetName = 30;

/// Such as "Pebble. 31 game nights". Without the kind if only a newer version knows it.
String petWords(Pet pet) => [
  ?PetKind.of(pet)?.label,
  switch (pet.gameNights) {
    0 => 'No game nights yet',
    1 => '1 game night',
    final nights => '$nights game nights',
  },
].join('. ');

/// Shows the pet of a channel, and what this person can do with it. On a phone it ends above
/// the call panel.
Future<void> showPetCard(
  BuildContext context,
  Session session,
  Settings settings,
  String channelId,
) {
  // The window closes before some of what it does.
  final messenger = ScaffoldMessenger.of(context);
  Widget card({required bool isPhone, required VoidCallback onClose}) =>
      _PetCard(
        session: session,
        settings: settings,
        channelId: channelId,
        messenger: messenger,
        isPhone: isPhone,
        onClose: onClose,
      );
  if (Theme.of(context).platform != TargetPlatform.android) {
    return showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: card(isPhone: false, onClose: () => Navigator.pop(context)),
        ),
      ),
    );
  }
  if (CallPlaces.maybeOf(context)?.sheet case final PhoneSheet sheet
      when sheet.hasPlace) {
    return sheet.show(card(isPhone: true, onClose: sheet.close));
  }
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: context.palette.panel,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (context) =>
        card(isPhone: true, onClose: () => Navigator.pop(context)),
  );
}

class _PetCard extends StatelessWidget {
  const _PetCard({
    required this.session,
    required this.settings,
    required this.channelId,
    required this.messenger,
    required this.isPhone,
    required this.onClose,
  });

  final Session session;
  final Settings settings;
  final String channelId;
  final ScaffoldMessengerState messenger;
  final bool isPhone;
  final VoidCallback onClose;

  void _hide() {
    onClose();
    settings.showsPets = false;
    messenger
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: const Text(
            'Pets are hidden for you. Bring them back in the settings, under '
            'Look.',
          ),
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () => settings.showsPets = true,
          ),
        ),
      );
  }

  Future<void> _rename(BuildContext context, Pet pet) => askName(
    context,
    session,
    title: 'Rename ${pet.name}',
    label: 'Name',
    action: 'Rename',
    initial: pet.name,
    onName: (name) async {
      checkPetName(name);
      await session.api.permissions.setPet(
        channelId,
        name: name,
        kind: pet.kind,
      );
      await session.reload();
    },
  );

  Future<void> _takeAway(BuildContext context, Pet pet) async {
    final isGone = await showDialog<bool>(
      context: context,
      builder: (_) => ActionDialog(
        session: session,
        title: 'Take ${pet.name} away?',
        action: 'Take it away',
        cancel: 'Keep it',
        isHarmful: true,
        onAction: () async {
          await session.api.permissions.removePet(channelId);
          await session.reload();
        },
        children: [
          Text(
            [
              if (pet.gameNights == 1) 'Its game night is gone too.',
              if (pet.gameNights > 1)
                'Its ${pet.gameNights} game nights are gone too.',
              'A new pet starts small.',
            ].join(' '),
            style: const TextStyle(fontSize: 16),
          ),
        ],
      ),
    );
    if (isGone == true && context.mounted) onClose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([session, settings]),
    builder: (context, _) {
      final palette = context.palette;
      final channel = session.channelOf(channelId);
      final pet = channel?.pet;
      if (channel == null || pet == null) {
        // Someone else took it away meanwhile.
        return const Padding(
          padding: EdgeInsets.all(24),
          child: Text('This pet is gone.', style: TextStyle(fontSize: 16)),
        );
      }
      final actions = [
        if (settings.showsPets)
          ('Hide pets for me', Icons.visibility_off_outlined, _hide),
        if (channel.may('manage_channels')) ...[
          (
            'Rename',
            Icons.edit_outlined,
            () => unawaited(_rename(context, pet)),
          ),
          (
            'Take it away',
            Icons.delete_outline,
            () => unawaited(_takeAway(context, pet)),
          ),
        ],
      ];
      return SingleChildScrollView(
        padding: isPhone
            ? const EdgeInsets.fromLTRB(8, 16, 8, 12)
            : const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: isPhone
                  ? const EdgeInsets.symmetric(horizontal: 16)
                  : EdgeInsets.zero,
              child: Row(
                spacing: 18,
                children: [
                  SizedBox(
                    width: 110,
                    child: PetPicture(
                      kind: PetKind.of(pet) ?? PetKind.pebble,
                      stage: petStage(pet.gameNights),
                      pose: PetPose.up,
                    ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 4,
                      children: [
                        Semantics(
                          header: true,
                          child: Text(pet.name, style: palette.heading(20)),
                        ),
                        Text(
                          petWords(pet),
                          style: TextStyle(fontSize: 15, color: palette.muted),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            if (isPhone)
              for (final (text, icon, act) in actions)
                ListTile(leading: Icon(icon), title: Text(text), onTap: act)
            else
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  for (final (n, (text, icon, act)) in actions.indexed)
                    if (text == 'Take it away')
                      TextButton(onPressed: act, child: Text(text))
                    else if (n == 0)
                      OutlinedButton.icon(
                        onPressed: act,
                        icon: Icon(icon),
                        label: Text(text),
                      )
                    else
                      OutlinedButton(onPressed: act, child: Text(text)),
                ],
              ),
          ],
        ),
      );
    },
  );
}

/// Throws a [FormatException] for a name that the server would not take.
void checkPetName(String name) {
  if (name.runes.length > maxPetName) {
    throw const FormatException(
      'A name can have at most $maxPetName characters.',
    );
  }
}
