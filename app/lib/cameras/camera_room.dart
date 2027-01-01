import 'dart:math';

import 'package:material_ui/material_ui.dart';

const _gap = 6.0;

/// The tiles have the shape of a screen. On a phone they are higher, to leave room for a name
/// and a button that a finger can hit.
const _shape = 16 / 9, _shapeOnPhone = 8 / 7;

/// How many columns make [count] tiles in the shape of a screen the largest in [room], and
/// how wide each is then. They get no narrower than [least], and scroll instead.
@visibleForTesting
({int columns, double width}) fitCameras(
  int count,
  Size room, {
  required double least,
}) {
  double widthIn(int columns) => (room.width - _gap * (columns - 1)) / columns;
  final most = max(1, ((room.width + _gap) / (least + _gap)).floor());
  var best = (columns: 1, width: 0.0);
  for (var columns = 1; columns <= min(most, count); columns++) {
    final rows = (count / columns).ceil();
    final width = min(
      widthIn(columns),
      (room.height - _gap * (rows - 1)) / rows * _shape,
    );
    if (width > best.width) best = (columns: columns, width: width);
  }
  if (best.width >= least || best.width >= widthIn(best.columns)) return best;
  final columns = min(most, count);
  return (columns: columns, width: widthIn(columns));
}

/// Two beside each other, or three on a phone that is held sideways.
({int columns, double width}) _onPhone(int count, double room) {
  final columns = min(max(1, count), room < 500 ? 2 : 3);
  return (columns: columns, width: (room - _gap * (columns - 1)) / columns);
}

/// The people of a call where someone has a camera on, and whatever stands large beside them.
/// It builds only the tiles that are on screen, because the app receives no other cameras.
class CameraRoom extends StatelessWidget {
  const CameraRoom({
    super.key,
    required this.people,
    required this.large,
    required this.person,
    required this.below,
    this.above,
  });

  final int people;

  /// Shared screens, and a camera that this person made large.
  final List<Widget> large;
  final Widget Function(int index, {required bool isSmall}) person;
  final Widget below;
  final Widget? above;

  static const _smallWidth = 184.0;

  Widget _tile(
    int index,
    double width, {
    required double shape,
    bool isSmall = false,
  }) => SizedBox(
    width: width,
    height: width / shape,
    child: person(index, isSmall: isSmall),
  );

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final more = ConstrainedBox(
        constraints: BoxConstraints(maxHeight: box.maxHeight / 4),
        child: SingleChildScrollView(child: below),
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          if (above case final above?)
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: box.maxHeight / 2),
              child: SingleChildScrollView(child: above),
            ),
          Expanded(child: LayoutBuilder(builder: _build)),
          more,
        ],
      );
    },
  );

  Widget _build(BuildContext context, BoxConstraints box) {
    final room = box.biggest;
    if (large.isEmpty) return _tiles(context, room);
    final isPhone = _isPhone(context, room);
    final shape = isPhone ? _shapeOnPhone : _shape;
    final small = isPhone ? 96.0 : min(_smallWidth, room.width * 0.4);
    double sizeOf(double width, double height) =>
        min(width, max(0, height / large.length - 40) * _shape);
    final isBeside =
        sizeOf(room.width - small - 2 * _gap, room.height) >=
        sizeOf(room.width, room.height - small / shape - 2 * _gap);
    final screens = Expanded(
      child: Column(children: [for (final one in large) Expanded(child: one)]),
    );
    final row = SizedBox(
      width: isBeside ? small : null,
      height: isBeside ? null : small / shape,
      child: _Centred(
        length: people * small / (isBeside ? shape : 1),
        room: isBeside ? room.height : room.width,
        axis: isBeside ? Axis.vertical : Axis.horizontal,
        count: people,
        item: (index) => _tile(index, small, shape: shape, isSmall: true),
      ),
    );
    return isBeside
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 2 * _gap,
            children: [screens, row],
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 2 * _gap,
            children: [screens, row],
          );
  }

  static bool _isPhone(BuildContext context, Size room) =>
      Theme.of(context).platform == TargetPlatform.android && room.width < 900;

  Widget _tiles(BuildContext context, Size room) {
    final isPhone = _isPhone(context, room);
    final shape = isPhone ? _shapeOnPhone : _shape;
    final (:columns, :width) = isPhone
        ? _onPhone(people, room.width)
        : fitCameras(people, room, least: 220);
    // Rounding must not push the last one out.
    final tile = width.floorToDouble();
    final rows = (people / columns).ceil();
    return _Centred(
      length: rows * (tile / shape + _gap) - _gap,
      room: room.height,
      axis: Axis.vertical,
      count: rows,
      item: (row) => Padding(
        padding: EdgeInsets.only(bottom: row == rows - 1 ? 0 : _gap),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          spacing: _gap,
          children: [
            for (
              var index = row * columns;
              index < min(people, (row + 1) * columns);
              index++
            )
              _tile(index, tile, shape: shape),
          ],
        ),
      ),
    );
  }
}

/// A list that stands in the middle while all of it fits.
class _Centred extends StatelessWidget {
  const _Centred({
    required this.length,
    required this.room,
    required this.axis,
    required this.count,
    required this.item,
  });

  /// How long all items are together.
  final double length;
  final double room;
  final Axis axis;
  final int count;
  final Widget Function(int index) item;

  @override
  Widget build(BuildContext context) {
    final free = max(0.0, (room - length) / 2);
    return ListView.builder(
      scrollDirection: axis,
      // Whoever is out of sight must not be received.
      scrollCacheExtent: const ScrollCacheExtent.pixels(0),
      padding: axis == Axis.vertical
          ? EdgeInsets.symmetric(vertical: free)
          : EdgeInsets.symmetric(horizontal: free),
      itemCount: count,
      itemBuilder: (_, index) => Center(child: item(index)),
    );
  }
}
