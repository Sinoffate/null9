import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../state/settings.dart';
import 'campfire/campfire_interface.dart';
import 'command_line_interface.dart';
import 'dive/dive_interface.dart';
import 'edge_bar_interface.dart';
import 'game/game_interface.dart';
import 'grim/grim_engine.dart';
import 'interface_host.dart';
import 'power/power_interface.dart';
import 'radio/radio_interface.dart';

/// Another way to lay out the whole app on a computer.
///
/// It draws what [InterfaceHost] has and calls what that offers. It never joins a call, opens
/// a microphone, marks messages as read or sends them in a way of its own. Mute, deafen and
/// leave stay one action away in it, with those words in what a screen reader says.
///
/// The app stands above it with the button for the normal view and with every warning, and
/// takes over if it can't be built.
class AppInterface {
  const AppInterface({
    required this.id,
    required this.name,
    required this.about,
    required this.picture,
    required this.build,
    this.showsPages = false,
    this.isEdgeBar = false,
    this.leastSize = const Size(1024, 640),
  });

  /// Saved on people's devices, so it stays as it is.
  final String id;
  final String name;

  /// One line for the settings.
  final String about;

  /// A small picture for the settings, which gives it a size.
  final WidgetBuilder picture;
  final Widget Function(BuildContext context, InterfaceHost host) build;

  /// Whether it finds a place for [InterfaceHost.middle] and [InterfaceHost.threadBeside].
  /// Otherwise the normal view opens for those, with a way back. Settings
  /// always open there.
  final bool showsPages;

  /// Whether it stands in a narrow window at the edge of the screen. It then has to show
  /// [InterfaceHost.bar] and [InterfaceHost.notices] itself, because they are too wide to
  /// stand above it, and has no [leastSize].
  final bool isEdgeBar;

  /// In a window smaller than this, the normal view is shown.
  final Size leastSize;
}

/// Every interface besides the normal view, in the order of the settings. Add one here to
/// offer it. `test/interfaces/every_interface_test.dart` then tests it too.
final interfaces = <AppInterface>[
  commandLineInterface,
  edgeBarInterface,
  radioInterface,
  diveInterface,
  campfireInterface,
  gameInterface,
  grimEngine,
  powerInterface,
];

/// Whether there is anything to choose from. A phone has its own layout.
bool get hasInterfaces =>
    interfaces.isNotEmpty &&
    (defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux);

/// Null for the normal view.
AppInterface? chosenInterface(Settings settings) => !hasInterfaces
    ? null
    : interfaces.where((one) => one.id == settings.interface).firstOrNull;
