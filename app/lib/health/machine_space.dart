import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../files/file_list.dart' show filesText, sizeText;
import '../permissions/parts.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';

/// How much files take on the whole machine, for whoever runs it. Never a name of a file.
class MachineSpaceView extends StatefulWidget {
  const MachineSpaceView({super.key, required this.session});

  final Session session;

  @override
  State<MachineSpaceView> createState() => _MachineSpaceViewState();
}

class _MachineSpaceViewState extends State<MachineSpaceView> {
  MachineSpace? _space;
  String? _problem;

  Null9Api get _api => widget.session.api;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final space = await _api.machineSpace();
      if (!mounted) return;
      setState(() {
        _space = space;
        _problem = null;
      });
    } on ApiException catch (error) {
      if (mounted) setState(() => _problem = error.message);
    }
  }

  Future<void> _free(MachineSpace space, String upTo) async {
    final servers = space.clearedServers;
    final isDone = await askFirst(
      context,
      widget.session,
      title: 'Free ${sizeText(space.cleared.size)} now?',
      text:
          '${filesText(space.cleared.files)} that people cleared on '
          '${servers == 1 ? '1 server' : '$servers servers'} can\'t be brought '
          'back after this.',
      action: 'Free it for good',
      onAction: () => _api.freeCleared(upTo),
    );
    if (!isDone || !mounted) return;
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final space = _space;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 16,
      children: [
        SectionTitle(
          space == null
              ? 'Files on this machine'
              : 'Files on this machine, ${sizeText(space.size)}',
        ),
        if (_problem case final problem?)
          Problem(problem)
        else if (space != null) ...[
          Muted('They may take ${sizeText(space.most)}.'),
          SizeBars([
            for (final (name, total) in space.servers) (name, total.size),
            if (space.private.files > 0) ('Private', space.private.size),
            if (space.cleared.files > 0) ('Cleared', space.cleared.size),
          ]),
          if (space.private.files > 0)
            const Muted(
              '"Private" are the files in private messages and their backups.',
            ),
          if (space.upTo case final upTo?)
            Align(
              alignment: Alignment.topLeft,
              child: OutlinedButton(
                onPressed: () => unawaited(_free(space, upTo)),
                child: Text('Free ${sizeText(space.cleared.size)} now…'),
              ),
            ),
        ],
      ],
    );
  }
}

/// Names with how much each takes, as bars beside each other. The largest comes first.
class SizeBars extends StatefulWidget {
  const SizeBars(this.bars, {super.key});

  final List<(String, int)> bars;

  @override
  State<SizeBars> createState() => _SizeBarsState();
}

class _SizeBarsState extends State<SizeBars> {
  static const _few = 8;
  bool _showsAll = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final bars = widget.bars;
    final shown = _showsAll ? bars : bars.take(_few).toList();
    final most = bars.fold(1, (most, bar) => bar.$2 > most ? bar.$2 : most);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, (name, size)) in shown.indexed)
          Semantics(
            label: '$name, ${sizeText(size)}, ${i + 1} of ${bars.length}',
            excludeSemantics: true,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 7),
              child: Row(
                spacing: 12,
                children: [
                  Expanded(
                    flex: 2,
                    child: Text(
                      name,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 16),
                    ),
                  ),
                  Expanded(
                    flex: 5,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: FractionallySizedBox(
                        widthFactor: (size / most).clamp(0.01, 1),
                        child: Container(
                          height: 10,
                          decoration: BoxDecoration(
                            color: palette.accent,
                            borderRadius: const BorderRadius.horizontal(
                              right: Radius.circular(3),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  SizedBox(
                    width: MediaQuery.textScalerOf(context).scale(64),
                    child: Text(
                      sizeText(size),
                      textAlign: TextAlign.end,
                      style: const TextStyle(fontSize: 16),
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (shown.length < bars.length)
          Align(
            alignment: Alignment.topLeft,
            child: TextButton(
              onPressed: () => setState(() => _showsAll = true),
              child: Text('Show all ${bars.length}'),
            ),
          ),
      ],
    );
  }
}
