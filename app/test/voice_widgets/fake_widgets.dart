import 'package:null9/api/models.dart';
import 'package:null9/voice_widgets/widget_system.dart';

class FakeWidgets implements WidgetSystem {
  late WidgetListener listener;
  final offers = <bool>[];

  /// What was said last about anything but who is in the calls.
  Json picture = const {};

  /// Who was in the calls, each time that it was shown.
  final calls = <Json>[];

  @override
  Future<void> start(WidgetListener listener) async => this.listener = listener;

  @override
  Future<void> offer(bool isOffered) async => offers.add(isOffered);

  @override
  Future<void> show(Json picture) async => switch (picture['calls']) {
    final Json now => calls.add(now),
    _ => this.picture = picture,
  };
}
