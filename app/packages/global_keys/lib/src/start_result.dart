/// What happened when the app asked to watch a key.
sealed class StartResult {
  const StartResult();
}

/// The key is being watched.
class Watching extends StartResult {
  const Watching({this.chosenByDesktop});

  /// What the desktop calls the key, when the desktop decides. The person may have picked
  /// another key in its prompt, so show this one.
  final String? chosenByDesktop;
}

/// The desktop knows the shortcut but has no key for it.
///
/// KDE does this after its first prompt is interrupted, and never asks again. The person
/// has to choose a key in the desktop's settings.
class NoKeyChosen extends StartResult {
  const NoKeyChosen();
}

/// The person said no in the desktop's prompt.
class Refused extends StartResult {
  const Refused();
}

class CannotWatch extends StartResult {
  const CannotWatch(this.reason);

  final CannotWatchReason reason;
}

enum CannotWatchReason {
  /// The desktop has no shortcut service, as on many smaller Wayland desktops.
  noShortcutService,

  /// The desktop's shortcut service can't use this key or button.
  triggerNotSupported,

  /// The system refused or did not answer.
  systemError,

  /// Watching was stopped before it began.
  stopped,
}
