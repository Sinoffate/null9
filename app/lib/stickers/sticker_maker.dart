import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../files/file_picker.dart';
import '../files/image_check.dart';
import '../gifs/gifs_page.dart' show problemWithGifName;
import '../permissions/navigation.dart';
import '../permissions/parts.dart';
import '../profiles/make_picture.dart' show PictureProblem;
import '../profiles/person_picture.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'cut_area.dart';
import 'make_sticker.dart';
import 'sticker_box.dart';
import 'sticker_plan.dart';

/// Has the person make a sticker for a server from a picture in one of its channels.
Future<void> makeStickerFrom(
  BuildContext context,
  Session session,
  String serverId,
  Message message,
  SharedFile file,
) => _open(
  context,
  session,
  serverId,
  read: () => session.api.readFile(file.id, limit: maxImageBytes),
  madeFrom: file.id,
  poster: message.authorId == session.account.id
      ? null
      : session.nameOf(message.authorId),
);

/// The same from a file on this device, which the person picks first.
Future<void> makeStickerFromFile(
  BuildContext context,
  Session session,
  String serverId, {
  FilePicker picker = const SystemFilePicker(),
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final Uint8List? picked;
  try {
    picked = await _pick(picker);
  } on PictureProblem catch (problem) {
    messenger.showSnackBar(SnackBar(content: Text(problem.message)));
    return;
  }
  if (picked == null || !context.mounted) return;
  final bytes = picked;
  await _open(context, session, serverId, read: () async => bytes);
}

Future<Uint8List?> _pick(FilePicker picker) async {
  try {
    final file = (await picker.pick()).firstOrNull;
    if (file == null) return null;
    if (file.size > maxImageBytes) throw PictureProblem.tooLarge;
    final bytes = BytesBuilder(copy: false);
    await file.read(null).forEach(bytes.add);
    return bytes.takeBytes();
  } on FileSystemException {
    throw const PictureProblem('That file could not be read.');
  }
}

Future<void> _open(
  BuildContext context,
  Session session,
  String serverId, {
  required Future<Uint8List> Function() read,
  String? madeFrom,
  String? poster,
}) {
  final navigation = ServerNavigation.maybeOf(context);
  return showDialog<void>(
    context: context,
    builder: (_) => StickerMaker(
      session: session,
      serverId: serverId,
      read: read,
      madeFrom: madeFrom,
      poster: poster,
      onShowStickers: navigation == null || session.serverId != serverId
          ? null
          : () => navigation(const EmojiPlace(showsStickers: true)),
    ),
  );
}

/// The window where someone makes a sticker.
class StickerMaker extends StatefulWidget {
  const StickerMaker({
    super.key,
    required this.session,
    required this.serverId,
    required this.read,
    required this.madeFrom,
    required this.poster,
    required this.onShowStickers,
  });

  final Session session;
  final String serverId;

  /// Gets the file of the picture.
  final Future<Uint8List> Function() read;

  /// The id of the file in a channel. Null for one of this device.
  final String? madeFrom;

  /// The name of whoever posted the picture. Null if nobody else did.
  final String? poster;

  /// Opens the stickers in the settings. Null where nothing leads there.
  final VoidCallback? onShowStickers;

  @override
  State<StickerMaker> createState() => _StickerMakerState();
}

/// What stands in the way, with what can be done about it.
typedef _Trouble = ({String title, String text, String? action});

class _StickerMakerState extends State<StickerMaker> {
  StickerSource? _source;
  CutChoice? _choice;
  _Trouble? _trouble;

  /// Something that the person has to do first.
  String? _missing;
  bool _hasOutline = true;
  final _words = TextEditingController();
  final _name = TextEditingController();
  final _nameFocus = FocusNode();
  final _shapeFocus = FocusNode();

  /// Until the person writes a name, it is what stands on the sticker.
  bool _isOwnName = false;

  /// Whether they asked to make it, so that a missing name is worth a word.
  bool _hasTried = false;
  bool _isBusy = false;

  /// On a phone, the words and the name are on a page of their own.
  bool _isSecondPage = false;

  Session get _session => widget.session;
  StickerList? get _list => _session.stickersOf(widget.serverId);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _source?.dispose();
    _choice?.dispose();
    _words.dispose();
    _name.dispose();
    _nameFocus.dispose();
    _shapeFocus.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _trouble = null);
    try {
      final source = await StickerSource.open(await widget.read());
      if (!mounted) return source.dispose();
      setState(() {
        _source = source;
        _choice = CutChoice(source.size);
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _shapeFocus.requestFocus();
      });
    } on PictureProblem catch (problem) {
      _fail('This picture can’t be used', problem.message);
    } on ApiException catch (error) {
      if (error.problem case ApiProblem.gone || ApiProblem.notFound) {
        _failGone();
      } else {
        _fail('The picture did not load', error.message, 'Try again');
      }
    }
  }

  void _fail(String title, String text, [String? action]) {
    if (!mounted) return;
    setState(() => _trouble = (title: title, text: text, action: action));
  }

  void _failGone() => _fail(
    'The picture is gone',
    'It was deleted, so no sticker can be made from it.',
  );

  String get _nameNow => _name.text.trim();

  /// What is wrong with the name. Null if nothing is.
  String? get _nameProblem {
    if (_nameNow.isEmpty && !_hasTried) return null;
    if (problemWithGifName(_nameNow) case final problem?) return problem;
    return _list?.called(_nameNow) == null
        ? null
        : 'There is a sticker "$_nameNow" already.';
  }

  void _onWords(String words) => setState(() {
    if (!_isOwnName) _name.text = words.trim();
  });

  StickerPlan _plan(CutChoice choice) =>
      choice.plan(hasOutline: _hasOutline, words: _words.text.trim());

  bool _checkShape() {
    final choice = _choice!;
    setState(() {
      _missing = choice.isReady
          ? null
          : choice.hasLine
          ? 'Bring the line back to its start first.'
          : 'Draw a line around what you want to keep first.';
    });
    return choice.isReady;
  }

  Future<void> _make() async {
    setState(() => _hasTried = true);
    if (!_checkShape()) return;
    if (_nameProblem != null) return _nameFocus.requestFocus();
    final messenger = ScaffoldMessenger.of(context);
    final name = _nameNow;
    setState(() {
      _isBusy = true;
      _trouble = null;
    });
    try {
      final picture = await _source!.make(_plan(_choice!));
      await _session.stickers.change(
        widget.serverId,
        (api) => api.addSticker(
          widget.serverId,
          name,
          picture,
          madeFrom: widget.madeFrom,
        ),
      );
      if (!mounted) return;
      _mayClose = true;
      Navigator.pop(context);
      messenger.showSnackBar(
        SnackBar(content: Text('The sticker "$name" is made.')),
      );
      return;
    } on StickerTooLarge catch (problem) {
      _fail('This one is too large', problem.message);
    } on PictureProblem catch (problem) {
      _fail('The sticker was not made', problem.message);
    } on ApiException catch (error) {
      await _onRefused(error);
    }
    if (mounted) setState(() => _isBusy = false);
  }

  Future<void> _onRefused(ApiException error) async {
    switch (error.problem) {
      case ApiProblem.gone:
        _failGone();
      case ApiProblem.offline || ApiProblem.notNull9 || ApiProblem.notReady:
        _fail(
          'The sticker was not made',
          'Check your connection. Your cut is still here.',
          'Try again',
        );
      case ApiProblem.conflict:
        // Someone else may have taken the name or the last place.
        await _session.stickers.load(widget.serverId);
        if (!mounted || _nameProblem != null || (_list?.isFull ?? false)) {
          return;
        }
        _fail('The sticker was not made', error.message);
      case _:
        _fail('The sticker was not made', problemText(_session, error));
    }
  }

  bool _mayClose = false;

  Future<void> _close() async {
    final hasLine = _choice?.hasLine ?? false;
    if (!_mayClose &&
        (hasLine || _nameNow.isNotEmpty || _words.text.isNotEmpty)) {
      final isSure = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Close without making it?'),
          content: Text(
            hasLine ? 'Your cut is lost then.' : 'What you wrote is lost then.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Go on'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Close it'),
            ),
          ],
        ),
      );
      if (isSure != true) return;
    }
    if (!mounted) return;
    setState(() => _mayClose = true);
    Navigator.pop(context);
  }

  // What the window is made of.

  Widget _label(String text) =>
      Text(text, style: const TextStyle(fontSize: 15));

  Widget _shapes(CutChoice choice) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 6,
    children: [
      _label('Shape'),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final shape in StickerShape.values)
            ChoiceChip(
              focusNode: shape == StickerShape.values.first
                  ? _shapeFocus
                  : null,
              label: Text(shape.label),
              selected: choice.shape == shape,
              onSelected: (_) {
                _missing = null;
                choice.shape = shape;
              },
            ),
        ],
      ),
    ],
  );

  Widget _zoom(CutChoice choice) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _label('Zoom'),
      Row(
        children: [
          Expanded(
            child: Slider(
              padding: const EdgeInsets.symmetric(vertical: 12),
              min: 1,
              max: CutChoice.mostZoom,
              value: choice.zoom,
              label: 'Zoom',
              semanticFormatterCallback: (zoom) => '${(zoom * 100).round()}%',
              onChanged: (zoom) => choice.zoom = zoom,
            ),
          ),
          SizedBox(
            width: MediaQuery.textScalerOf(context).scale(52),
            child: Text(
              '${(choice.zoom * 100).round()}%',
              textAlign: TextAlign.end,
              style: TextStyle(fontSize: 15, color: context.palette.muted),
            ),
          ),
        ],
      ),
    ],
  );

  Widget _howToCut(CutChoice choice, {required bool isTouch}) {
    final cuts = choice.shape == StickerShape.cut;
    final text = switch ((cuts, isTouch)) {
      (true, false) => 'Draw a line around what you want to keep. Hold Shift to move the picture.',
      (true, true) =>
        'Draw around it with your finger. Two fingers move and zoom.',
      (false, false) => 'Pull the picture to move it.',
      (false, true) => 'Pull to move the picture. Two fingers zoom.',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        Text(
          text,
          style: TextStyle(fontSize: 15, color: context.palette.muted),
        ),
        if (cuts)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton.icon(
              onPressed: choice.hasLine ? choice.startAgain : null,
              icon: const Icon(Icons.undo),
              label: const Text('Start the line again'),
            ),
          ),
        if (_missing case final missing? when !choice.isReady) Problem(missing),
      ],
    );
  }

  Widget _fields() {
    final muted = TextStyle(fontSize: 14, color: context.palette.muted);
    final problem = _nameProblem;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 14,
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('White outline'),
          subtitle: Text('So that it stands out on every theme.', style: muted),
          value: _hasOutline,
          onChanged: (has) => setState(() => _hasOutline = has),
        ),
        LabelledField(
          label: 'A few words on it',
          controller: _words,
          longest: longestStickerWords,
          onChanged: _onWords,
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 4,
          children: [
            Focus(
              focusNode: _nameFocus,
              skipTraversal: true,
              child: LabelledField(
                label: 'Name',
                controller: _name,
                help: 'People search for it, and a screen reader says it.',
                onChanged: (_) => setState(() => _isOwnName = true),
                onSubmitted: _isBusy ? null : _make,
              ),
            ),
            if (problem != null) Problem(problem),
          ],
        ),
      ],
    );
  }

  Widget _preview(CutChoice choice) {
    final palette = context.palette;
    final layout = choice.isReady ? _plan(choice).layout(320) : null;
    final sticker = ConstrainedBox(
      constraints: BoxConstraints.loose(stickerBox(context)),
      child: layout == null
          ? SizedBox.fromSize(size: stickerBox(context))
          : FittedBox(
              child: CustomPaint(
                size: layout.size,
                painter: _StickerPainter(layout, _source!),
              ),
            ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [
        _label('In the chat'),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: palette.main,
            border: Border.all(color: palette.line),
            borderRadius: palette.corners,
          ),
          child: Semantics(
            label: 'What it looks like in the chat',
            image: true,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 12,
              children: [
                ExcludeSemantics(
                  child: PersonPicture(
                    id: _session.account.id,
                    name: _session.account.displayName,
                    size: 32,
                  ),
                ),
                Flexible(child: sticker),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget? _toldNote() => switch (widget.poster) {
    final poster? => Row(
      spacing: 10,
      children: [
        Icon(Icons.people_outline, size: 20, color: context.palette.muted),
        Expanded(
          child: Text(
            '$poster posted this picture, is told about the sticker, and can '
            'take it back.',
            style: TextStyle(fontSize: 15, color: context.palette.muted),
          ),
        ),
      ],
    ),
    null => null,
  };

  Widget? _troubleNote() {
    if (_list?.isFull ?? false) {
      return Note(
        icon: Icons.info_outline,
        title: 'There is no room for more stickers.',
        text: 'Take one out first.',
        isBelow: true,
        action: switch (widget.onShowStickers) {
          final show? => Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton(
              onPressed: () {
                _mayClose = true;
                Navigator.pop(context);
                show();
              },
              child: const Text('Show the stickers'),
            ),
          ),
          null => null,
        },
      );
    }
    final trouble = _trouble;
    if (trouble == null) return null;
    return Note(
      title: '${trouble.title}.',
      text: trouble.text,
      isBelow: true,
      action: switch (trouble.action) {
        final action? => Align(
          alignment: AlignmentDirectional.centerStart,
          child: FilledButton(
            onPressed: _isBusy
                ? null
                : () => unawaited(_source == null ? _load() : _make()),
            child: Text(action),
          ),
        ),
        null => null,
      },
    );
  }

  Widget _cut(CutChoice choice, double height) => SizedBox(
    height: height,
    child: CutArea(choice: choice, picture: _source!.first),
  );

  Widget _wide(CutChoice choice) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 24,
    children: [
      Expanded(
        flex: 6,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 14,
          children: [
            _cut(choice, 300),
            _zoom(choice),
            _howToCut(choice, isTouch: false),
          ],
        ),
      ),
      Expanded(
        flex: 5,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 14,
          children: [_shapes(choice), _fields(), _preview(choice)],
        ),
      ),
    ],
  );

  List<Widget> _narrow(CutChoice choice) {
    final isTouch = Theme.of(context).platform == TargetPlatform.android;
    return _isSecondPage
        ? [_preview(choice), _fields(), ?_toldNote()]
        : [
            _cut(
              choice,
              (MediaQuery.sizeOf(context).height * 0.4).clamp(200, 360),
            ),
            _shapes(choice),
            _zoom(choice),
            _howToCut(choice, isTouch: isTouch),
          ];
  }

  Widget _head() => Row(
    children: [
      Expanded(
        child: Semantics(
          header: true,
          child: Text('Make a sticker', style: windowTitle(context)),
        ),
      ),
      IconButton(
        tooltip: 'Close',
        icon: const Icon(Icons.close),
        onPressed: () => unawaited(_close()),
      ),
    ],
  );

  List<Widget> _buttons({required bool isWide}) {
    final isReady = _source != null && !(_list?.isFull ?? false);
    final isFirst = !isWide && !_isSecondPage;
    return [
      OutlinedButton(
        onPressed: !isWide && _isSecondPage
            ? () => setState(() => _isSecondPage = false)
            : () => unawaited(_close()),
        child: Text(!isWide && _isSecondPage ? 'Back' : 'Cancel'),
      ),
      FilledButton(
        onPressed: !isReady || _isBusy
            ? null
            : isFirst
            ? () {
                if (_checkShape()) setState(() => _isSecondPage = true);
              }
            : () => unawaited(_make()),
        child: Text(
          isFirst
              ? 'Next'
              : _isBusy
              ? 'Making it…'
              : 'Make it',
        ),
      ),
    ];
  }

  Widget _content(CutChoice? choice, {required bool isWide}) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 16,
    children: [
      ?_troubleNote(),
      if (choice != null)
        if (isWide) _wide(choice) else ..._narrow(choice)
      else if (_trouble == null)
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 40),
          child: Center(child: Text('Loading…')),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final choice = _choice;
    final palette = context.palette;
    return PopScope(
      canPop: _mayClose || choice == null,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_isSecondPage) {
          setState(() => _isSecondPage = false);
        } else {
          unawaited(_close());
        }
      },
      child: ListenableBuilder(
        listenable: Listenable.merge([choice, _session]),
        builder: (context, _) {
          if (MediaQuery.sizeOf(context).width >= phoneWidth) {
            return Dialog(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 860),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 16, 16, 20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 12,
                    children: [
                      _head(),
                      Flexible(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.only(right: 8),
                          child: _content(choice, isWide: true),
                        ),
                      ),
                      Divider(height: 1, color: palette.line),
                      Row(
                        spacing: 10,
                        children: [
                          Expanded(child: _toldNote() ?? const SizedBox()),
                          ..._buttons(isWide: true),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          }
          return Dialog.fullscreen(
            backgroundColor: palette.main,
            child: SafeArea(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
                    child: _head(),
                  ),
                  Expanded(
                    child: SingleChildScrollView(
                      // Each page starts at its top.
                      key: ValueKey(_isSecondPage),
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                      child: _content(choice, isWide: false),
                    ),
                  ),
                  Divider(height: 1, color: palette.line),
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      spacing: 10,
                      children: [
                        for (final button in _buttons(isWide: false))
                          Expanded(child: button),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _StickerPainter extends CustomPainter {
  const _StickerPainter(this._layout, this._source);

  final StickerLayout _layout;
  final StickerSource _source;

  @override
  void paint(Canvas canvas, Size size) =>
      _layout.paint(canvas, _source.first, _source.size);

  // Made anew with every change.
  @override
  bool shouldRepaint(_StickerPainter old) => old._layout != _layout;
}
