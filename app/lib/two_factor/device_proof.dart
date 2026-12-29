import 'package:material_ui/material_ui.dart';

import '../api/server_address.dart';
import '../certificates/card_dialog.dart';
import '../certificates/card_order.dart';
import '../certificates/card_reader.dart';
import '../security_keys/key_dialog.dart';
import '../security_keys/key_reader.dart';
import 'models.dart';

/// What someone can hold in place of a code.
enum ProofDevice {
  key('security key', Icons.key_outlined),
  card('smart card', Icons.badge_outlined);

  const ProofDevice(this.label, this.icon);

  final String label;
  final IconData icon;

  /// Whether this computer or phone can use one.
  bool get worksHere => switch (this) {
    key => KeyReader.here != null,
    card => CardReader.here != null,
  };
}

/// The kinds that the server takes and that work here.
List<ProofDevice> devicesFor(SecondStep? step) => [
  if (step?.key != null && ProofDevice.key.worksHere) ProofDevice.key,
  if (step?.card != null && ProofDevice.card.worksHere) ProofDevice.card,
];

/// Lets one of the person's devices answer the server. Null if they changed their mind, or
/// if the server takes none that works here. Throws a [FormatException] with a message for
/// them if none may answer.
Future<Proof?> proveWithDevice(
  BuildContext context,
  ServerAddress server,
  SecondStep step,
  CardPurpose purpose, {
  ProofDevice? device,
}) async {
  final devices = devicesFor(step);
  if (device == null && devices.length > 1) {
    device = await showDialog(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('What do you have with you?'),
        children: [
          for (final one in devices)
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 24),
              leading: Icon(one.icon),
              title: Text('My ${one.label}'),
              onTap: () => Navigator.pop(context, one),
            ),
        ],
      ),
    );
    if (device == null) return null;
  }
  return context.mounted
      ? _prove(context, server, step, purpose, device ?? devices.firstOrNull)
      : null;
}

Future<Proof?> _prove(
  BuildContext context,
  ServerAddress server,
  SecondStep step,
  CardPurpose purpose,
  ProofDevice? device,
) => switch (device) {
  ProofDevice.key => proveWithKey(context, server, step.key!),
  ProofDevice.card => proveWithCard(context, server, step.card!, purpose),
  null => Future.value(),
};
