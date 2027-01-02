import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../files/file_settings.dart';
import '../files/file_source.dart';
import '../keep_light/waiting.dart';
import '../theme/palette.dart';
import 'pack_window.dart';
import 'sound_pack.dart';
import 'sound_packs.dart';

/// A sound pack that someone shared: a card in a chat, or a row in a list.
class PackCard extends StatefulWidget {
  const PackCard({
    super.key,
    required this.packs,
    required this.api,
    required this.id,
    required this.read,
    required this.name,
    this.from,
    this.sharedBy,
    this.save,
    this.remove,
    this.onUsed,
  });

  final SoundPacks packs;
  final FileSource api;

  /// Under which [loadPack] keeps it.
  final String id;
  final Future<Uint8List> Function() read;

  /// What it is called until it is here.
  final String name;

  /// The name of whoever shared it.
  final String? from;

  /// Makes it a row, with this below the name. Rows load only when someone listens, because
  /// a list of them could take 50 MB.
  final String? sharedBy;

  /// Not there for a file that Null9 can't use.
  final Widget? save;
  final Widget? remove;

  /// Once the person uses it.
  final VoidCallback? onUsed;

  @override
  State<PackCard> createState() => _PackCardState();
}

class _PackCardState extends State<PackCard> {
  late SoundPack? _pack = loadedPack(widget.api, widget.id);
  bool _isAsked = false;
  bool _isLoading = false;
  bool _hasFailed = false;

  /// Why Null9 can't use it.
  String? _refusal;

  bool get _isPhone => widget.packs.player == null;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_isAsked ||
        _pack != null ||
        _isPhone ||
        widget.sharedBy != null ||
        !FileSettings.loadsPictures(context)) {
      return;
    }
    _isAsked = true;
    unawaited(_load());
  }

  Future<SoundPack?> _load() async {
    setState(() {
      _isLoading = true;
      _hasFailed = false;
    });
    try {
      _pack = await loadPack(widget.api, widget.id, widget.read);
    } on ApiException {
      _hasFailed = true;
    } on SoundPackException catch (problem) {
      _refusal = [?problem.title, problem.message].join('. ');
    }
    if (!mounted) return null;
    setState(() => _isLoading = false);
    return _pack;
  }

  Future<void> _listen() async {
    final pack = _pack ?? await _load();
    if (pack == null || !mounted) return;
    final isUsed = await showPack(
      context,
      widget.packs,
      pack,
      from: widget.from,
      source: widget.id,
    );
    if (isUsed && mounted) widget.onUsed?.call();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.packs.voice,
    builder: (context, _) => _build(context),
  );

  Widget _build(BuildContext context) {
    final palette = context.palette;
    final muted = TextStyle(fontSize: 14, color: palette.muted);
    final pack = _pack;
    final isRow = widget.sharedBy != null;
    final isUsed = pack == null
        ? widget.packs.usesFrom(widget.id)
        : widget.packs.uses(pack.ids);
    final count = pack == null ? null : soundsInWords(pack.sounds.length);
    final about =
        _refusal ??
        (isRow
            ? [widget.sharedBy, ?count].join('. ')
            : ['Sound pack', ?count].join(', '));
    final head = Row(
      spacing: 12,
      children: [
        Icon(Icons.music_note_outlined, color: palette.muted),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _refusal != null
                    ? "A sound pack that Null9 can't use"
                    : pack?.name ?? widget.name,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Text(about, style: muted),
            ],
          ),
        ),
      ],
    );
    final isFilled = !isRow && !isUsed;
    final actions = <Widget>[
      if (_refusal != null || _isPhone)
        ...<Widget>[]
      else if (_isLoading) ...[
        const SizedBox.square(
          dimension: 18,
          child: WaitingRing(strokeWidth: 2),
        ),
        Text('Loading', style: muted),
      ] else ...[
        if (_hasFailed)
          Text('It did not load.', style: muted)
        else if (isUsed) ...[
          Icon(Icons.check, size: 18, color: palette.text),
          const Text('In use'),
        ],
        if (_hasFailed)
          OutlinedButton(
            // The person who pressed "Listen" gets there with one more press.
            onPressed: () => unawaited(isRow ? _listen() : _load()),
            child: const Text('Try again'),
          )
        else if (isFilled)
          FilledButton.icon(
            onPressed: () => unawaited(_listen()),
            icon: const Icon(Icons.play_arrow),
            label: const Text('Listen'),
          )
        else
          OutlinedButton.icon(
            onPressed: () => unawaited(_listen()),
            icon: const Icon(Icons.play_arrow),
            label: const Text('Listen'),
          ),
      ],
    ];
    final last = [if (_refusal == null) ?widget.save, ?widget.remove];
    final buttons = Wrap(
      spacing: 8,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: actions,
    );
    if (isRow) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: MediaQuery.sizeOf(context).width >= 600
            ? Row(
                spacing: 12,
                children: [
                  Expanded(child: head),
                  buttons,
                  ...last,
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 8,
                children: [
                  head,
                  Row(
                    children: [
                      Expanded(child: buttons),
                      ...last,
                    ],
                  ),
                ],
              ),
      );
    }
    return Container(
      width: 340,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: palette.panel,
        border: Border.all(color: palette.line),
        borderRadius: palette.corners,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          head,
          if (_isPhone && _refusal == null)
            Text(
              'You can listen to it and use it on a computer. Null9 does not play these '
              'sounds on phones.',
              style: muted,
            ),
          if (actions.isNotEmpty || last.isNotEmpty)
            Row(
              children: [
                Expanded(child: buttons),
                ...last,
              ],
            ),
        ],
      ),
    );
  }
}
