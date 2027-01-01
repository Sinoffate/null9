import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../files/file_saver.dart';
import '../permissions/parts.dart' show Muted;
import '../screens/parts.dart';
import '../stand_ins/stand_in_parts.dart' show Fact;
import '../state/session.dart';
import '../streamer_mode/covered.dart';
import '../theme/palette.dart';
import 'letter.dart';
import 'machine_health.dart';

/// A page to print, for whoever has to keep the machine going without this person. Nothing of
/// it is stored in the app or sent anywhere.
class LetterPage extends StatefulWidget {
  const LetterPage({
    super.key,
    required this.session,
    this.saver = const SystemFileSaver(),
  });

  final Session session;
  final FileSaver saver;

  @override
  State<LetterPage> createState() => _LetterPageState();
}

class _LetterPageState extends State<LetterPage> {
  MachineHealth? _health;
  bool _isLoading = true;
  bool _isSaving = false;
  bool _isSaved = false;
  String? _problem;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      _health = await widget.session.api.machineHealth();
    } on ApiException {
      // The page is of use without the line about the backups too.
    }
    if (mounted) setState(() => _isLoading = false);
  }

  Letter get _letter => Letter(
    address: '${widget.session.address}',
    servers: [for (final server in widget.session.servers) server.name],
    day: DateTime.now(),
    health: _health,
  );

  Future<void> _save() async {
    setState(() {
      _isSaving = true;
      _isSaved = false;
      _problem = null;
    });
    final page = _letter.toHtml();
    try {
      _isSaved = await widget.saver.save(
        "null9-if-i-cant-look-after-it.html",
        (file) => file.writeAsString(page, flush: true),
      );
    } on FileSystemException {
      _problem = 'The page could not be saved. Pick another folder.';
    }
    if (mounted) setState(() => _isSaving = false);
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) return const Text('Loading…');
    final about = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 16,
      children: [
        const Muted(
          'A letter for a drawer, for whoever has to keep the machine going '
          'without you. Fill the gaps by hand.',
          size: 16,
        ),
        const Fact(
          Icons.lock_outline,
          'Write no password on it. Say where someone finds it.',
        ),
        const Fact(
          Icons.visibility_off_outlined,
          'Null9 keeps nothing of this page and sends it nowhere.',
        ),
        if (_problem case final problem?) Problem(problem),
        FilledButton.icon(
          onPressed: _isSaving ? null : _save,
          icon: const Icon(Icons.print_outlined),
          label: Text(
            _problem == null ? 'Save the page to print…' : 'Save it again…',
          ),
        ),
        Semantics(
          liveRegion: true,
          child: Muted(
            _isSaved
                ? 'Saved. Open it in your browser and print it from there.'
                : 'It is saved on this device as a page for your browser. Print '
                      'it from there, and delete it if you like.',
          ),
        ),
      ],
    );
    final sheet = Covered(what: 'The page', child: _Sheet(_letter));
    return LayoutBuilder(
      builder: (context, box) => box.maxWidth < 760
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 24,
              children: [about, sheet],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 28,
              children: [
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: (box.maxWidth - 328).clamp(0, 600),
                  ),
                  child: sheet,
                ),
                SizedBox(width: 300, child: about),
              ],
            ),
    );
  }
}

/// How the page looks on paper: black on white with every theme.
class _Sheet extends StatelessWidget {
  const _Sheet(this.letter);

  final Letter letter;

  static const _ink = Color(0xFF101A1A);

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(28),
    decoration: BoxDecoration(
      color: const Color(0xFFFFFFFF),
      borderRadius: context.palette.corners,
    ),
    child: DefaultTextStyle.merge(
      style: const TextStyle(color: _ink, fontSize: 14, height: 1.4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          _heading(Letter.title, 20),
          Text(letter.about),
          for (final (heading, text, gaps) in letter.parts) ...[
            _heading(heading, 16),
            if (text != null) Text(text),
            _gaps(gaps),
          ],
          _heading('First steps on the machine, in the folder of Null9', 16),
          for (final (index, (command, what)) in Letter.steps.indexed)
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: '${index + 1}  '),
                  TextSpan(
                    text: command,
                    style: const TextStyle(
                      fontFamily: 'Atkinson Hyperlegible Mono',
                    ),
                  ),
                  TextSpan(text: '  $what'),
                ],
              ),
            ),
          _heading('Who can help', 16),
          _gaps(Letter.helpers),
          const Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: '${Letter.warning} ',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                TextSpan(text: Letter.guide),
              ],
            ),
          ),
        ],
      ),
    ),
  );

  static Widget _heading(String text, double size) => Semantics(
    header: true,
    child: Text(
      text,
      style: TextStyle(fontSize: size, fontWeight: FontWeight.bold),
    ),
  );

  static Widget _gaps(List<String> labels) => Row(
    spacing: 16,
    children: [
      for (final label in labels)
        Expanded(
          child: Container(
            padding: const EdgeInsets.only(bottom: 26),
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: _ink)),
            ),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12),
            ),
          ),
        ),
    ],
  );
}
