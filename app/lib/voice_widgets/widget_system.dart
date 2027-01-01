import 'package:flutter/services.dart';

import '../api/models.dart';

/// A widget on the home screen of a phone, with the voice channels that the person chose.
class PlacedWidget {
  const PlacedWidget({
    required this.id,
    required this.serverId,
    required this.channelIds,
  });

  final int id;
  final String serverId;
  final List<String> channelIds;
}

/// What the person pressed on a widget.
sealed class WidgetPress {
  const WidgetPress();
}

class JoinFromWidget extends WidgetPress {
  const JoinFromWidget({required this.serverId, required this.channelId});

  final String serverId;
  final String channelId;
}

/// They want to turn on what keeps the widget up to date.
class OpenNotifications extends WidgetPress {
  const OpenNotifications();
}

/// What the phone tells about its widgets.
abstract interface class WidgetListener {
  /// Every widget, whenever that changed.
  void onPlaced(List<PlacedWidget> widgets);

  /// Whether the phone is unlocked with its screen on, so that someone may see a widget.
  void onInUse(bool isInUse);

  /// Whether the page where people choose channels is open. Android draws that page.
  void onChoosing(bool isChoosing);

  /// What that page has to offer.
  Future<Json> onChoices();

  void onShowsNumbers(bool showsNumbers);
  void onPress(WidgetPress press);
}

/// Draws the widgets.
abstract interface class WidgetSystem {
  /// Call once. Tells [listener] everything as it is now, and then what changes.
  Future<void> start(WidgetListener listener);

  /// Whether Android offers the widget. Taking the offer back removes those in use.
  Future<void> offer(bool isOffered);

  /// See [VoiceWidgets] for what is in [picture].
  Future<void> show(Json picture);
}

/// The other half is `WidgetChannel` in `android/app/src/main/kotlin`.
class AndroidWidgets implements WidgetSystem {
  static const _channel = MethodChannel('null9/widgets');

  @override
  Future<void> start(WidgetListener listener) {
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'placed':
          listener.onPlaced([
            for (final placed in (call.arguments as List).cast<Map>())
              PlacedWidget(
                id: placed['id'] as int,
                serverId: placed['server'] as String,
                channelIds: (placed['channels'] as List).cast<String>(),
              ),
          ]);
        case 'inUse':
          listener.onInUse(call.arguments as bool);
        case 'choosing':
          listener.onChoosing(call.arguments as bool);
        case 'choices':
          return listener.onChoices();
        case 'numbers':
          listener.onShowsNumbers(call.arguments as bool);
        case 'join':
          final [serverId, channelId] = (call.arguments as List).cast<String>();
          listener.onPress(
            JoinFromWidget(serverId: serverId, channelId: channelId),
          );
        case 'openNotifications':
          listener.onPress(const OpenNotifications());
      }
      return null;
    });
    return _channel.invokeMethod('start');
  }

  @override
  Future<void> offer(bool isOffered) =>
      _channel.invokeMethod('offer', isOffered);

  @override
  Future<void> show(Json picture) => _channel.invokeMethod('show', picture);
}
