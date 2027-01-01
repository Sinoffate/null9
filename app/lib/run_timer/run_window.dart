import 'package:material_ui/material_ui.dart';

import '../stream_windows/stream_source.dart';
import '../theme/look.dart';
import '../theme/palette.dart';
import 'open_run.dart';
import 'run_clock.dart';
import 'run_splits.dart';

/// The run timer in a window of its own, for OBS. Its ground is one plain color, which OBS
/// can leave out.
class RunSource implements PlainSource {
  const RunSource(this._open);

  static const ground = ValueKey('ground');

  final OpenRun _open;

  @override
  Object get id => 'run timer';
  @override
  String get name => title;
  @override
  String get title => 'Null9 run timer';
  @override
  Listenable get changes => _open;
  @override
  String? get waiting => null;
  @override
  StreamEnd? get end => _open.timer == null ? const StreamEnd.now() : null;
  @override
  List<Widget> controls({ValueChanged<bool>? onHold}) => const [];
  @override
  Widget? side({required VoidCallback onClose}) => null;
  @override
  Widget picture() => _Picture(_open);
}

class _Picture extends StatelessWidget {
  const _Picture(this._open);

  final OpenRun _open;

  @override
  Widget build(BuildContext context) => ColoredBox(
    key: RunSource.ground,
    color: const Color(0xFF00B140),
    child: Padding(
      padding: const EdgeInsets.all(16),
      // Viewers see the same, whatever this person chose for their own eyes.
      child: MediaQuery.withNoTextScaling(
        child: Theme(
          data: Palette.of(Look.standard).theme,
          child: SizedBox.expand(
            child: FittedBox(
              child: ListenableBuilder(
                listenable: _open,
                builder: (context, _) => _panel(context),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  Widget _panel(BuildContext context) {
    final timer = _open.timer;
    if (timer == null) return const SizedBox.square(dimension: 1);
    return Container(
      width: 420,
      padding: const EdgeInsets.all(12),
      decoration: const BoxDecoration(
        color: Color(0xFF081E21),
        borderRadius: BorderRadius.all(Radius.circular(10)),
      ),
      child: DefaultTextStyle(
        style: Theme.of(context).textTheme.bodyLarge!
            .copyWith(color: context.palette.text),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (timer.run.splits.isNotEmpty) RunSplits(timer: timer, rows: 3),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: RunClock(
                timer: timer,
                builder: (_, time) => RunTime(time, size: 40),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
