import '../call/call_key_link.dart';
import '../call/call_service.dart';
import '../state/code_checks.dart';
import 'call_places.dart';

/// What is wrong with [person]'s device, whom others see as [name]. Empty if nothing is.
List<Object> trustWarning(
  CodeChecks checks,
  CallPerson person, {
  required String name,
}) {
  final before = checks.verifiedInstead(person)?.name ?? 'someone else';
  return switch (checks.trustOf(person)) {
    DeviceTrust.wrongPerson => [
      Strong('$name is using a device that you verified as $before.'),
      " Don't trust either name until you have asked $before. $name can't be "
          'verified on it.',
    ],
    DeviceTrust.removed => [
      Strong('$name is using a device that you removed.'),
      ' You took it off your verified people. Verify it again only if you are '
          'sure who has it now.',
    ],
    DeviceTrust.otherDevice => [
      Strong("This is not the device of $name's that you verified."),
      ' $name may have signed in again, or someone else may be using the name.',
    ],
    DeviceTrust.sameName => [
      Strong('This may not be $before.'),
      ' The name $name looks like $before, whom you verified, but it is a '
          'different account.',
    ],
    _ => const [],
  };
}
