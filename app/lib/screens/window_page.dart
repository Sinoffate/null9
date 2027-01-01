import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../state/settings.dart';
import '../theme/palette.dart';
import '../ui/tray.dart';
import '../ui/window_frame.dart';

/// The page of the settings about how Null9 starts, and about its window.
class WindowPage extends StatefulWidget {
  const WindowPage({super.key, required this.settings, this.start});

  final Settings settings;

  /// Where Null9 starts. Null for who can't choose that.
  final Widget? start;

  @override
  State<WindowPage> createState() => _WindowPageState();
}

class _WindowPageState extends State<WindowPage> {
  late final Future<TraySupport>? _support = Tray.here?.support();

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _support,
    builder: (context, support) => ListenableBuilder(
      listenable: widget.settings,
      builder: (context, _) => Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Material(
            type: MaterialType.transparency,
            child: ListView(
              padding: context.palette.page(top: 12),
              children: [
                ?widget.start,
                if (Tray.here != null) ...[
                  if (widget.start != null) const Divider(height: 32),
                  ..._switches(support.data),
                ],
              ],
            ),
          ),
        ),
      ),
    ),
  );

  List<Widget> _switches(TraySupport? support) {
    final settings = widget.settings;
    // On Windows, the tray only lacks for a moment while the taskbar restarts.
    final isLinux = defaultTargetPlatform == TargetPlatform.linux;
    final hasNoTray = isLinux && support != null && !support.canClose;
    final cantMinimize = isLinux && support != null && !support.canMinimize;
    const noTray =
        'This desktop shows no tray icons. On GNOME, the extension '
        '"AppIndicator and KStatusNotifierItem Support" adds them.';
    return [
      _switch(
        title: 'Minimize to tray',
        text: hasNoTray
            ? noTray
            : cantMinimize
            ? 'Wayland does not tell apps when they are minimized, so this '
                  'needs an X11 session. "Close to tray" works here.'
            : 'Minimizing hides the window, and leaves only the icon beside the '
                  'clock. Click the icon to bring Null9 back.',
        value: Tray.minimizes(settings),
        onChanged: hasNoTray || cantMinimize
            ? null
            : (value) => Tray.setMinimizes(settings, value),
      ),
      _switch(
        title: 'Close to tray',
        text: hasNoTray
            ? noTray
            : 'Closing the window keeps Null9 running beside the clock, so you '
                  'stay in your call and still get notifications. To quit, '
                  'right click the icon.',
        value: Tray.closes(settings),
        onChanged: hasNoTray
            ? null
            : (value) => Tray.setCloses(settings, value),
      ),
      _switch(
        title: "Use the system's title bar",
        text:
            'Otherwise the title bar of the window has the colors of your '
            'theme, or the look of the interface you chose.',
        value: WindowFrame.usesSystemFrame(settings),
        onChanged: (value) => WindowFrame.setUsesSystemFrame(settings, value),
      ),
    ];
  }

  Widget _switch({
    required String title,
    required String text,
    required bool value,
    required ValueChanged<bool>? onChanged,
  }) => SwitchListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(title, style: const TextStyle(fontSize: 16)),
    subtitle: Text(
      text,
      style: TextStyle(fontSize: 14, color: context.palette.muted),
    ),
    value: value && onChanged != null,
    onChanged: onChanged,
  );
}
