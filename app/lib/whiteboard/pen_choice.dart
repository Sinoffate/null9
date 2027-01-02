import '../state/settings.dart';
import 'board.dart';

/// What this person draws with.
typedef PenChoice = ({BoardColour colour, BoardWidth width});

const _colour = 'board.color', _width = 'board.width';

/// What they used last on this device.
PenChoice penOf(Settings settings) => (
  colour:
      BoardColour.values.asNameMap()[settings.choice<String>(_colour)] ??
      BoardColour.white,
  width:
      BoardWidth.values.asNameMap()[settings.choice<String>(_width)] ??
      BoardWidth.medium,
);

void keepPen(Settings settings, PenChoice pen) => settings
  ..setChoice(_colour, pen.colour.name)
  ..setChoice(_width, pen.width.name);
