import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../big_screen/big_interface.dart';
import '../state/settings.dart';
import '../theme/palette.dart';
import 'arcade/arcade_interface.dart';
import 'bridge/bridge_interface.dart';
import 'campfire/campfire_interface.dart';
import 'command_line_interface.dart';
import 'dive/dive_interface.dart';
import 'edge_bar_interface.dart';
import 'front_page/front_page_interface.dart';
import 'game/game_interface.dart';
import 'grim/grim_engine.dart';
import 'interface_host.dart';
import 'power/power_interface.dart';
import 'radio/radio_interface.dart';
import 'scene_fonts.dart';
import 'title_trims.dart';

/// Another way to lay out the whole app.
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
    this.phone,
    this.pages,
    this.hasOwnColours = true,
    this.dayAndNight,
    this.fonts = const [],
    this.trim,
    this.showsPages = false,
    this.isEdgeBar = false,
    this.isBigScreen = false,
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

  /// How it looks on Android. Null if it is only for computers.
  final PhoneInterface? phone;

  /// The look of the pages, menus and windows that the app opens from it, usually from a
  /// [PageLook]. Null for the person's own theme.
  final Palette Function(Settings settings)? pages;

  /// Whether the person's theme shows only in the normal view.
  final bool hasOwnColours;

  /// What it has for the day and for the night, such as "a morning and an evening paper".
  /// It follows [Settings.followedHalf]. Null if it always looks the same.
  final String? dayAndNight;

  /// What [pages] needs.
  final List<SceneFont> fonts;

  /// On the title bar of the window.
  final TitleTrim? trim;

  void loadFonts() {
    for (final font in fonts) {
      unawaited(font.load());
    }
  }

  /// Whether it finds a place for [InterfaceHost.middle] and [InterfaceHost.threadBeside].
  /// Otherwise the normal view opens for those, with a way back. Settings
  /// always open there.
  final bool showsPages;

  /// Whether it stands in a narrow window at the edge of the screen. It then has to show
  /// [InterfaceHost.bar] and [InterfaceHost.notices] itself, because they are too wide to
  /// stand above it, and has no [leastSize].
  final bool isEdgeBar;

  /// Whether it is made for a gamepad. It then shows [InterfaceHost.noticeList] itself, has a
  /// button of its own for the normal view, and says itself when a server can't be reached.
  final bool isBigScreen;

  /// In a window smaller than this, the normal view is shown.
  final Size leastSize;
}

/// An interface on a phone.
///
/// Its picture stands where the list of channels is in the normal view. A channel opens over
/// it as a page of the normal view, in the colours of [page], and "Back" leads back. The app
/// keeps its usual panel about the call, with the buttons, below all of that.
class PhoneInterface {
  const PhoneInterface({
    required this.build,
    required Palette Function(Settings settings) this.call,
    required Palette Function(Settings settings) this.page,
    this.showsText = false,
  }) : isStrip = false;

  /// One that stands at the right of every page of the normal view, with the buttons of the
  /// call, and is as wide as it likes. The colours stay the person's own, and the panel about
  /// the call keeps everything but those buttons.
  const PhoneInterface.strip({required this.build})
    : isStrip = true,
      showsText = false,
      call = null,
      page = null;

  final bool isStrip;

  /// It gets as much height as there is, which can be very little, so it has to scroll.
  final Widget Function(BuildContext context, InterfaceHost host) build;

  /// The colours of the panel about the call. Null for those of the person.
  final Palette Function(Settings settings)? call;

  /// The colours of an open channel. Null for those of the person.
  final Palette Function(Settings settings)? page;

  /// Whether it shows an open text channel itself, from [InterfaceHost.middle]. Then
  /// [InterfaceHost.isChannelOpen] says when, and "Back" closes the channel.
  final bool showsText;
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
  frontPageInterface,
  powerInterface,
  bridgeInterface,
  arcadeInterface,
  bigScreenInterface,
];

/// Whether interfaces are drawn by their [AppInterface.phone]. That holds on a tablet too,
/// where the keyboard on the screen would leave too little height for the other one.
bool get usesPhoneInterfaces => defaultTargetPlatform == TargetPlatform.android;

/// Those that this device can show.
List<AppInterface> offeredInterfaces(Settings settings) =>
    switch (defaultTargetPlatform) {
      TargetPlatform.windows || TargetPlatform.linux => [
        for (final one in interfaces)
          if (!one.isBigScreen || settings.triesLater) one,
      ],
      TargetPlatform.android => [
        for (final one in interfaces)
          if (one.phone != null ||
              one.isBigScreen && settings.isTv && settings.triesLater)
            one,
      ],
      _ => const [],
    };

/// Whether the chosen interface is drawn by its [AppInterface.phone]. A TV has Android too, and
/// the room of a computer.
bool showsPhoneInterface(Settings settings) =>
    switch (chosenInterface(settings)) {
      final chosen? => usesPhoneInterfaces && !chosen.isBigScreen,
      null => false,
    };

/// Null for the normal view.
AppInterface? chosenInterface(Settings settings) =>
    offeredInterfaces(settings)
        .where((one) => one.id == settings.interface)
        .firstOrNull;
