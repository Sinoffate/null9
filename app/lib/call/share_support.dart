/// What this computer can share.
class ShareSupport {
  const ShareSupport({
    required this.screens,
    required this.windows,
    this.desktopAsks = false,
  });

  /// Works it out from the operating system and its environment variables.
  factory ShareSupport.detect({
    required String operatingSystem,
    required Map<String, String> environment,
  }) {
    bool has(String name) => environment[name]?.isNotEmpty ?? false;
    switch (operatingSystem) {
      case 'windows':
        return const ShareSupport(screens: true, windows: true);
      case 'linux':
        final isWayland =
            has('WAYLAND_DISPLAY') ||
            environment['XDG_SESSION_TYPE'] == 'wayland';
        // Listing windows under Wayland crashes the kit's screen capture.
        return ShareSupport(
          screens: isWayland || has('DISPLAY'),
          windows: !isWayland && has('DISPLAY'),
          desktopAsks: isWayland,
        );
      default:
        return const ShareSupport(screens: false, windows: false);
    }
  }

  final bool screens;
  final bool windows;

  /// Whether the desktop shows its own permission window before sharing.
  final bool desktopAsks;
}

/// Reads a typed frame rate, or returns null if it is not a whole number from 1
/// up. There is no upper limit.
int? parseFrameRate(String text) {
  final rate = int.tryParse(text.trim());
  return rate != null && rate > 0 ? rate : null;
}
