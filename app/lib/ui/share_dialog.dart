import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../call/call_service.dart';
import '../call/share_support.dart';
import '../share_check/share_advice.dart';
import '../share_check/upload_check.dart';

/// The name of [encoder] for people.
String encoderName(ShareEncoder encoder) => switch (encoder) {
  ShareEncoder.automatic => 'Automatic',
  ShareEncoder.nvenc => 'NVIDIA NVENC',
  ShareEncoder.card => 'AMD or Intel graphics',
  ShareEncoder.processor => 'Processor',
};

class ShareChoice {
  const ShareChoice(
    this.source,
    this.frameRate,
    this.height, {
    this.maxKbps,
    this.withSound,
    this.encoder,
  });

  final ShareSource source;
  final int frameRate;

  /// The most lines to send. Null means full size.
  final int? height;

  /// The most to send, in kilobits per second. Null when the person chose settings of
  /// their own.
  final int? maxKbps;

  /// Whether the sound goes along. Null when the person was not asked.
  final bool? withSound;

  /// What should encode it. Null when the person was not asked.
  final EncoderChoice? encoder;
}

/// Asks what to share, how large, and at how many frames per second.
///
/// It checks the upload while it is open, and at no other time, and fills in what should
/// stay smooth. What the person typed is never replaced.
class ShareDialog extends StatefulWidget {
  const ShareDialog({
    super.key,
    required this.calls,
    this.limits = const ShareLimits(),
    this.limitsInWords,
    this.channelName,
    this.startsWithSound,
    this.startsWithEncoder,
    this.encodesWithSound = true,
    this.maySpeak,
    this.offersStream = false,
    this.sendTest,
    this.title = 'Share your screen',
    this.button,
    this.header,
    this.whoSeesIt,
  });

  final CallService calls;
  final ShareLimits limits;

  /// What the server allows. Null if it has no limit.
  final String? limitsInWords;

  /// Where the share goes. Null in a test call, where only those in it can watch.
  final String? channelName;

  /// Whether the sound is on at first. Null in a test call, which can't share it.
  final bool? startsWithSound;

  /// The encoder that is chosen at first. Null in a test call, which can't choose.
  final EncoderChoice? startsWithEncoder;

  /// Whether the graphics card can encode what has sound.
  final bool encodesWithSound;

  /// Whether the person may send sound there. Null for the call that they are in.
  final bool? maySpeak;

  /// Whether to offer [ShareSource.obs] too.
  final bool offersStream;

  /// Null where there is no Null9 server to test the upload with.
  final SendTest? sendTest;
  final String title;

  /// What the button that starts says. Null for "Share" and what is chosen.
  final String? button;

  /// Stands above the screens and windows.
  final Widget? header;

  /// Takes the place of what is said with [channelName].
  final String? whoSeesIt;

  @override
  State<ShareDialog> createState() => _ShareDialogState();
}

class _ShareDialogState extends State<ShareDialog> {
  final _frameRate = TextEditingController();
  final _height = TextEditingController();
  List<ShareSource>? _sources;
  ShareSource? _source;
  ShareAim _aim = ShareAim.motion;
  bool _isByHand = false;
  late bool _withSound = widget.startsWithSound ?? false;
  String? _problem;

  /// Those of the graphics card that work here.
  List<ShareEncoder> _encoders = const [];
  late ShareEncoder _encoder =
      widget.startsWithEncoder?.encoder ?? ShareEncoder.automatic;
  late int _preset =
      widget.startsWithEncoder?.preset ?? EncoderChoice.bestPreset;

  /// The check that is running.
  UploadCheck? _check;
  UploadSpeed? _upload;
  late ShareAdvice _advice;

  @override
  void initState() {
    super.initState();
    widget.calls.state.addListener(_watchCall);
    _load();
    _loadEncoders();
    _checkUpload();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _advise();
  }

  @override
  void dispose() {
    widget.calls.state.removeListener(_watchCall);
    _check?.stop();
    _frameRate.dispose();
    _height.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final sources = await widget.calls.shareSources();
      if (mounted) setState(() => _sources = sources);
    } on CallException catch (error) {
      if (mounted) setState(() => _problem = error.message);
    }
  }

  Future<void> _loadEncoders() async {
    if (widget.startsWithEncoder == null) return;
    final encoders = await widget.calls.shareEncoders();
    if (!mounted) return;
    setState(() {
      _encoders = encoders;
      _advise();
    });
  }

  /// The chosen encoder can be missing, for example without the card that had it.
  ShareEncoder get _chosenEncoder =>
      _encoder == ShareEncoder.processor || _encoders.contains(_encoder)
      ? _encoder
      : ShareEncoder.automatic;

  /// Whether the processor has to do it, because the sound goes along.
  bool get _soundRulesOutCard =>
      !widget.encodesWithSound && _offersSound && _withSound;

  /// What will encode the share if all goes well.
  ShareEncoder get _expectedEncoder => switch (_chosenEncoder) {
    _ when _soundRulesOutCard => ShareEncoder.processor,
    ShareEncoder.automatic => _encoders.firstOrNull ?? ShareEncoder.processor,
    final chosen => chosen,
  };

  static String _presetName(int preset) => switch (preset) {
    1 => 'P1, the least work',
    EncoderChoice.bestPreset =>
      'P$preset, the best picture (same as P6 and P7)',
    _ => 'P$preset',
  };

  /// A call in trouble needs the connection for itself.
  void _watchCall() {
    if (widget.calls.state.value.phase != CallPhase.inCall) _check?.stop();
    // A moderator can take the right to speak away meanwhile.
    setState(() {});
  }

  Future<void> _checkUpload() async {
    final sendTest = widget.sendTest;
    if (sendTest == null) return;
    final check = _check = UploadCheck(sendTest);
    final upload = await check.run();
    if (!mounted) return;
    setState(() {
      _check = null;
      _upload = upload;
      _advise();
    });
  }

  void _advise() {
    _advice = ShareAdvice.work(
      aim: _aim,
      limits: widget.limits,
      source: _sizeOfSource(),
      uploadKbps: _upload?.kbps,
      pixelsPerSecond: _expectedEncoder == ShareEncoder.processor
          ? null
          : ShareAdvice.pixelsOnCard,
    );
    if (!_isByHand) _useAdvice();
  }

  /// Nothing tells the size of a window, or which screen is which. It is at most that of
  /// the tallest screen, and a share is never made larger than it is.
  Size? _sizeOfSource() {
    Size? tallest;
    for (final display in View.of(context).platformDispatcher.displays) {
      if (display.size.height > (tallest?.height ?? 0)) tallest = display.size;
    }
    return tallest;
  }

  void _useAdvice() {
    _isByHand = false;
    _frameRate.text = '${_advice.frameRate}';
    _height.text = '${_advice.height}';
  }

  void _share(ShareSource source) {
    if (source == ShareSource.obs) {
      return Navigator.pop(
        context,
        ShareChoice(
          source,
          _advice.frameRate,
          null,
          maxKbps: _upload == null ? null : _advice.kbps,
        ),
      );
    }
    final frameRate = parseFrameRate(_frameRate.text);
    final (height, isHeightValid) = parseHeight(_height.text);
    if (frameRate == null || !isHeightValid) {
      final field = frameRate == null ? 'frames per second' : 'picture height';
      setState(() => _problem = 'For $field, enter a whole number from 1 up.');
      return;
    }
    final isAdvice = frameRate == _advice.frameRate && height == _advice.height;
    Navigator.pop(
      context,
      ShareChoice(
        source,
        frameRate,
        height,
        maxKbps: isAdvice ? _advice.kbps : null,
        withSound: _offersSound ? _withSound : null,
        encoder: _encoders.isEmpty
            ? null
            : EncoderChoice(_chosenEncoder, _preset),
      ),
    );
  }

  /// The server lets nobody send sound who may not speak.
  bool get _offersSound =>
      widget.startsWithSound != null &&
      widget.calls.shareSupport.sound &&
      (widget.maySpeak ?? widget.calls.state.value.maySpeak);

  String get _aboutSound {
    final onlyProgram =
        !widget.calls.shareSupport.desktopOffers &&
        _source?.kind == ShareKind.window;
    return onlyProgram
        ? 'Viewers hear what the program of this window plays, and nothing else.'
        : 'Viewers hear everything that this computer plays, also from other '
              'programs. Null9 itself and the voices in the call are left out.';
  }

  String get _aboutUpload {
    if (_check != null) return 'Checking your upload speed…';
    final upload = _upload;
    if (upload == null) return 'Your upload speed could not be checked.';
    final speed = upload.isAtLeast ? 'at least' : 'about';
    return 'Your upload is $speed ${_mbps(upload.kbps)}.';
  }

  String? get _whoSeesIt =>
      widget.whoSeesIt ??
      switch (widget.channelName) {
        final name? =>
          'Anyone who may join $name can watch, also without joining voice. '
              'You see everyone who watches.',
        null => null,
      };

  String get _aboutAdvice => [
    'It sends up to ${_mbps(_advice.kbps)}.',
    if (widget.sendTest != null) _aboutUpload,
    ?switch (_advice.bound) {
      ShareBound.server => 'This server allows no more.',
      ShareBound.upload => 'More would not leave your upload room to spare.',
      ShareBound.computer =>
        'Null9 cannot measure your computer yet. If it is fast, try more.',
      null => null,
    },
  ].join(' ');

  static String _mbps(int kbps) => kbps < 10000
      ? '${(kbps / 1000).toStringAsFixed(1)} Mbps'
      : '${(kbps / 1000).round()} Mbps';

  @override
  Widget build(BuildContext context) {
    final sources = _sources;
    final source = _source;
    final isStream = source == ShareSource.obs;
    return AlertDialog(
      title: Text(widget.title),
      scrollable: true,
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ?widget.header,
            if (widget.calls.shareSupport.desktopOffers)
              const Text(
                'Your desktop will ask which screen or window to share.',
              )
            else if (widget.calls.shareSupport.desktopAsks)
              const Text(
                'Your desktop will ask for permission, and may ask twice.',
              ),
            if (sources == null && _problem == null)
              const Text('Looking for screens and windows…'),
            if (sources != null && sources.isEmpty)
              const Text('Nothing to share was found.'),
            // A long list must not push the settings out of the window.
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 240),
              child: SingleChildScrollView(
                child: Column(
                  children: [
                    for (final other in [
                      ...?sources,
                      if (widget.offersStream) ShareSource.obs,
                    ])
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(switch (other.kind) {
                          ShareKind.screen => Icons.monitor,
                          ShareKind.window => Icons.web_asset,
                          ShareKind.stream => Icons.cast,
                        }),
                        title: Text(other.name),
                        subtitle: other == ShareSource.obs
                            ? const Text(
                                'Picture and sound as OBS on this computer '
                                'makes them',
                              )
                            : null,
                        selected: other == source,
                        trailing: other == source
                            ? const Icon(Icons.check)
                            : null,
                        onTap: () => setState(() => _source = other),
                      ),
                  ],
                ),
              ),
            ),
            if (_offersSound && !isStream)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                secondary: const Icon(Icons.volume_up_outlined),
                title: const Text('Share sound too'),
                subtitle: Text(_aboutSound),
                value: _withSound,
                onChanged: (isOn) => setState(() {
                  _withSound = isOn;
                  _advise();
                }),
              ),
            if (!isStream) ...[
              const SizedBox(height: 12),
              RadioGroup<ShareAim>(
                groupValue: _aim,
                onChanged: (aim) => setState(() {
                  _aim = aim!;
                  _advise();
                }),
                child: const Column(
                  children: [
                    RadioListTile(
                      contentPadding: EdgeInsets.zero,
                      value: ShareAim.detail,
                      title: Text('Sharp text, for code and documents'),
                    ),
                    RadioListTile(
                      contentPadding: EdgeInsets.zero,
                      value: ShareAim.motion,
                      title: Text('Smooth motion, for games and video'),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _frameRate,
                keyboardType: TextInputType.number,
                onChanged: (_) => setState(() => _isByHand = true),
                decoration: const InputDecoration(
                  labelText: 'Frames per second',
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _height,
                keyboardType: TextInputType.number,
                onChanged: (_) => setState(() => _isByHand = true),
                decoration: const InputDecoration(
                  labelText: 'Picture height',
                  helperText:
                      'Such as 1080 or 1440. Leave empty for full size.',
                ),
              ),
              if (_encoders.isNotEmpty && _soundRulesOutCard) ...[
                const SizedBox(height: 16),
                const Text(
                  'With sound, the processor encodes a stream. The graphics card '
                  'can only do it without sound for now.',
                ),
              ] else if (_encoders.isNotEmpty) ...[
                const SizedBox(height: 16),
                DropdownButtonFormField<ShareEncoder>(
                  isExpanded: true,
                  initialValue: _chosenEncoder,
                  decoration: const InputDecoration(
                    labelText: 'Encoder',
                    helperText:
                        'A graphics card makes smooth shares with little work '
                        'for the processor.',
                    helperMaxLines: 2,
                  ),
                  items: [
                    for (final one in [
                      ShareEncoder.automatic,
                      ..._encoders,
                      ShareEncoder.processor,
                    ])
                      DropdownMenuItem(
                        value: one,
                        child: Text(
                          one == ShareEncoder.automatic
                              ? 'Automatic (${encoderName(_encoders.first)})'
                              : encoderName(one),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (encoder) => setState(() {
                    _encoder = encoder!;
                    _advise();
                  }),
                ),
                if (_expectedEncoder == ShareEncoder.nvenc) ...[
                  const SizedBox(height: 16),
                  DropdownButtonFormField<int>(
                    isExpanded: true,
                    initialValue: _preset,
                    decoration: const InputDecoration(
                      labelText: 'NVENC preset',
                    ),
                    items: [
                      for (
                        var preset = 1;
                        preset <= EncoderChoice.bestPreset;
                        preset++
                      )
                        DropdownMenuItem(
                          value: preset,
                          child: Text(
                            _presetName(preset),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (preset) => setState(() => _preset = preset!),
                  ),
                ],
              ],
            ],
            if (widget.limitsInWords case final limits?) Text(limits),
            if (_problem case final problem?)
              Text(
                problem,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            if (_whoSeesIt case final who?) ...[
              const SizedBox(height: 16),
              Row(
                spacing: 10,
                children: [
                  const Icon(Icons.visibility_outlined, size: 20),
                  Expanded(child: Text(who)),
                ],
              ),
            ],
            if (!isStream) ...[
              const SizedBox(height: 12),
              Semantics(
                container: true,
                liveRegion: true,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Recommended: ${_advice.height} lines at '
                      '${_advice.frameRate} frames per second',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    Text(_aboutAdvice),
                  ],
                ),
              ),
              Wrap(
                spacing: 8,
                children: [
                  if (_isByHand)
                    TextButton(
                      onPressed: () => setState(_useAdvice),
                      child: const Text('Use recommended'),
                    ),
                  if (widget.sendTest != null)
                    TextButton(
                      onPressed: _check == null
                          ? () => setState(() => unawaited(_checkUpload()))
                          : null,
                      child: const Text('Check again'),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: source == null ? null : () => _share(source),
          child: Text(
            widget.button ??
                switch (source) {
                  null => 'Share',
                  ShareSource.obs => 'Continue',
                  _ => 'Share ${source.name}',
                },
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}
