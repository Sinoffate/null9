import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../call/call_service.dart';
import '../live_alerts/live_follows.dart';
import '../call/picture_sizes.dart';
import '../call/screen_part.dart';
import '../covering_apps/app_finder.dart';
import '../covering_apps/covering_line.dart';
import '../screen_part/part_choice.dart';
import '../state/settings.dart';
import '../call/share_support.dart';
import '../share_check/share_advice.dart';
import '../share_check/share_picks.dart';
import '../share_check/share_sizes.dart';
import '../share_check/upload_check.dart';

/// The name of [encoder] for people.
String encoderName(ShareEncoder encoder) => switch (encoder) {
  ShareEncoder.automatic => 'Automatic',
  ShareEncoder.nvenc => 'NVIDIA NVENC',
  ShareEncoder.card => 'AMD or Intel graphics',
  ShareEncoder.processor => 'Processor',
};

/// The name of [format] for people.
String formatName(ShareFormat format) => switch (format) {
  ShareFormat.h264 => 'H.264',
  ShareFormat.h265 => 'H.265',
  ShareFormat.av1 => 'AV1',
};

/// What encodes a share, and as what, for the one who shares.
String encodingInWords(ShareEncoder encoder, FormatInUse? format) => [
  'Encoder: ${encoderName(encoder)}',
  if (format != null)
    if (format.isForViewers)
      '. It sends H.264 while someone watches who cannot play '
          '${formatName(format.wish)}.'
    else if (encoder != ShareEncoder.processor)
      if (format.now == format.wish)
        ', ${formatName(format.now)}'
      else
        '. ${formatName(format.wish)} did not work, so it sends '
            '${formatName(format.now)}.',
].join();

class ShareChoice {
  const ShareChoice(
    this.source,
    this.frameRate,
    this.height, {
    this.width,
    this.maxKbps,
    this.withSound,
    this.encoder,
    this.picks,
    this.tellsFollowers = false,
    this.isPlanned = true,
    this.isInPart = false,
    this.part,
  });

  final ShareSource source;
  final int frameRate;

  /// The most lines to send. Null means full size.
  final int? height;

  /// The most columns to send. Null means as many as fit the height.
  final int? width;

  /// The most to send, in kilobits per second. Null when the person chose settings of
  /// their own.
  final int? maxKbps;

  /// Whether the sound goes along. Null when the person was not asked.
  final bool? withSound;

  /// What should encode it. Null when the person was not asked.
  final EncoderChoice? encoder;

  /// What to offer again next time. Null when the person was not asked.
  final SharePicks? picks;

  /// Whether people who follow this person should hear of it.
  final bool tellsFollowers;

  /// False if the person said that it is not the stream that they planned.
  final bool isPlanned;

  /// Whether viewers may see only a part of the screen.
  final bool isInPart;

  /// That part. Null where the person chooses it once the desktop has let Null9 see the
  /// screen.
  final ScreenPart? part;
}

/// What people can pick besides the listed sizes and frame rates.
enum _Pick {
  /// Follows the advice, also when that changes.
  recommended,

  /// Only for the size.
  full,

  /// What they type.
  other,
}

/// Asks what to share, how large, and at how many frames per second.
///
/// It checks the upload while it is open, and fills in what should
/// stay smooth. What the person picked or typed is never replaced.
class ShareDialog extends StatefulWidget {
  const ShareDialog({
    super.key,
    required this.calls,
    this.limits = const ShareLimits(),
    this.limitsInWords,
    this.channelName,
    this.startsWithSound,
    this.startsWithEncoder,
    this.startsWithPicks = const SharePicks(),
    this.maySpeak,
    this.maySendSound = true,
    this.offersStream = false,
    this.offersFormats = false,
    this.mayHaveLight = false,
    this.sendTest,
    this.title = 'Share your screen',
    this.button,
    this.header,
    this.whoSeesIt,
    this.tellsFollowers,
    this.aboutFollowers = '',
    this.makesWay = false,
    this.plannedFor,
    this.startsPlanned = true,
    this.onTerminal,
    this.offersPart = false,
    this.coveringIn,
    this.finder = const SystemAppFinder(),
  });

  final CallService calls;
  final ShareLimits limits;

  /// Whether a phone covers what it shares when it rings.
  final bool makesWay;

  /// What the server allows. Null if it has no limit.
  final String? limitsInWords;

  /// Where the share goes. Null in a test call, where only those in it can watch.
  final String? channelName;

  /// Whether the sound is on at first. Null in a test call, which can't share it.
  final bool? startsWithSound;

  /// The encoder that is chosen at first. Null in a test call, which can't choose.
  final EncoderChoice? startsWithEncoder;

  /// What is picked at first.
  final SharePicks startsWithPicks;

  /// Whether the person may speak there. Null for the call that they are in.
  final bool? maySpeak;

  /// Whether they may send the sound of a share there. It takes both.
  final bool maySendSound;

  /// Whether to offer [ShareSource.obs] too.
  final bool offersStream;

  /// Whether someone can choose a newer format than H.264.
  final bool offersFormats;

  /// Whether a graphics card may send a smaller picture too.
  final bool mayHaveLight;

  /// Null where there is no Null9 server to test the upload with.
  final SendTest? sendTest;
  final String title;

  /// What the button that starts says. Null for "Share" and what is chosen.
  final String? button;

  /// Stands above the screens and windows.
  final Widget? header;

  /// Takes the place of what is said with [channelName].
  final String? whoSeesIt;

  /// Whether followers are told at first. Null where nobody can be told.
  final bool? tellsFollowers;

  /// The time of the stream that the person planned there about now, in words. Null if there
  /// is none.
  final String? plannedFor;

  /// Whether this is that one, at first.
  final bool startsPlanned;

  /// What it means to tell them.
  final String aboutFollowers;

  /// Opens a terminal in place of a screen or a window. Null where there is none.
  final VoidCallback? onTerminal;

  /// Whether someone can share only a part of a screen.
  final bool offersPart;

  /// Where the list of the apps that cover a shared screen is. Null before that is released.
  final Settings? coveringIn;
  final AppFinder finder;

  @override
  State<ShareDialog> createState() => _ShareDialogState();
}

class _ShareDialogState extends State<ShareDialog> {
  final _frameRate = TextEditingController();
  final _height = TextEditingController();
  List<ShareSource>? _sources;
  ShareSource? _source;
  late ShareAim _aim = widget.startsWithPicks.aim;

  /// A [_Pick] or a [PictureSize].
  Object _size = _Pick.recommended;

  /// A [_Pick] or a number.
  Object _rate = _Pick.recommended;

  /// The lines and frames per second that are picked on a phone. Null follows the advice.
  (int, int)? _onPhone;
  late bool _withSound = widget.startsWithSound ?? false;
  late bool _tellsFollowers = widget.tellsFollowers ?? false;
  late bool _isPlanned = widget.startsPlanned;
  String? _problem;
  bool _isTerminal = false;

  /// The part that viewers see. It is for the chosen source only, and never one from before.
  ScreenPart? _part;
  bool _isInPart = false;

  /// Those of the graphics card that work here.
  CardFormats _encoders = const {};
  late ShareEncoder _encoder =
      widget.startsWithEncoder?.encoder ?? ShareEncoder.automatic;
  late int _preset =
      widget.startsWithEncoder?.preset ?? EncoderChoice.bestPreset;

  /// Stays picked where it is not possible.
  late ShareFormat _format = widget.startsWithPicks.format;

  /// The check that is running.
  UploadCheck? _check;
  UploadSpeed? _upload;
  late ShareAdvice _advice;

  @override
  void initState() {
    super.initState();
    _usePicks(widget.startsWithPicks);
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

  void _usePicks(SharePicks picks) {
    if (_isPhone) {
      _onPhone = _phonePictures
          .where((one) => one == (picks.size?.height, picks.frameRate))
          .where((one) => _allowsHeight(one.$1) && _allowsRate(one.$2))
          .firstOrNull;
      return;
    }
    if (picks.size case final size?) {
      final listed = shareSizes.values
          .expand((sizes) => sizes)
          .where((one) => one == size);
      _size = size == fullSize ? _Pick.full : listed.firstOrNull ?? _Pick.other;
      if (_size == _Pick.other) _height.text = '${size.height ?? ''}';
    }
    if (picks.frameRate case final rate?) {
      _rate = shareFrameRates.contains(rate) ? rate : _Pick.other;
      if (_rate == _Pick.other) _frameRate.text = '$rate';
    }
  }

  /// Another server may have allowed what was picked last time.
  Object get _chosenSize => switch (_size) {
    final PictureSize size when !_allowsHeight(size.height) =>
      _Pick.recommended,
    final size => size,
  };

  Object get _chosenRate => switch (_rate) {
    final int rate when !_allowsRate(rate) => _Pick.recommended,
    final rate => rate,
  };

  bool _allowsHeight(int height) =>
      height <= (widget.limits.maxHeight ?? height);

  bool _allowsRate(int rate) => rate <= (widget.limits.maxFrameRate ?? rate);

  Future<void> _load() async {
    try {
      final sources = await widget.calls.shareSources();
      if (!mounted) return;
      setState(() {
        _sources = sources;
        // Android asks what to show, and only once this window is closed.
        if (_isPhone) _source = sources.first;
      });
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

  bool get _isPhone => widget.calls.shareSupport.isPhone;

  /// The chosen encoder can be missing, for example without the card that had it.
  ShareEncoder get _chosenEncoder =>
      _encoder == ShareEncoder.processor || _encoders.containsKey(_encoder)
      ? _encoder
      : ShareEncoder.automatic;

  /// What will encode the share if all goes well.
  ShareEncoder get _expectedEncoder => switch (_chosenEncoder) {
    ShareEncoder.automatic =>
      _encoders.keys.firstOrNull ?? ShareEncoder.processor,
    final chosen => chosen,
  };

  /// The newer formats to choose from. If the best encoder can't make one, another does.
  Set<ShareFormat> get _formats => switch (_chosenEncoder) {
    _ when !widget.offersFormats => const {},
    ShareEncoder.automatic => {
      for (final formats in _encoders.values) ...formats,
    },
    final chosen => _encoders[chosen] ?? const {},
  };

  ShareFormat get _chosenFormat =>
      _formats.contains(_format) ? _format : ShareFormat.h264;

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
  }

  /// Whether the upload has room for a smaller picture next to one of [kbps]. If nobody
  /// knows, the share part finds out.
  bool _hasLight(int kbps) =>
      widget.mayHaveLight &&
      _chosenFormat != ShareFormat.h265 &&
      _expectedEncoder != ShareEncoder.processor &&
      switch (_upload) {
        final upload? => ShareAdvice.fits(
          kbps + LightSize.kbps,
          uploadKbps: upload.kbps,
        ),
        null => true,
      };

  /// Nothing tells the size of a window, or which screen is which. It is at most that of
  /// the tallest screen, and a share is never made larger than it is.
  Size? _sizeOfSource() {
    if (_part case final part?) {
      return Size(part.width.toDouble(), part.height.toDouble());
    }
    Size? tallest;
    for (final display in View.of(context).platformDispatcher.displays) {
      if (display.size.height > (tallest?.height ?? 0)) tallest = display.size;
    }
    if (tallest != null && _isPhone) {
      return Size(tallest.longestSide, tallest.shortestSide);
    }
    return tallest;
  }

  void _choose(ShareSource source) => setState(() {
    if (source != _source) _forgetPart();
    _source = source;
    _advise();
  });

  void _forgetPart() {
    _isInPart = false;
    _part = null;
  }

  /// Why this computer can only share all of a screen. Null if it can share a part.
  String? get _whyNoPart {
    final support = widget.calls.shareSupport;
    if (support.desktopOffers) return null;
    if (!support.encodesOnCard) {
      return 'This computer can only share all of it.';
    }
    return _expectedEncoder == ShareEncoder.processor
        ? 'A part needs a graphics card that encodes the picture. Share a '
              'single window instead.'
        : null;
  }

  void _useAdvice() {
    _size = _Pick.recommended;
    _rate = _Pick.recommended;
  }

  /// Whether Null9 looks whose window it is. Another press would share a second time.
  var _isAsking = false;

  Future<void> _askAndShare(ShareSource source) async {
    final settings = widget.coveringIn;
    if (settings == null) return _share(source);
    if (_isAsking) return;
    _isAsking = true;
    final bool may;
    try {
      may = await mayShareWindow(context, source, settings, widget.finder);
    } finally {
      _isAsking = false;
    }
    if (may && mounted) _share(source);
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
          tellsFollowers: _tellsFollowers,
          isPlanned: widget.plannedFor == null || _isPlanned,
        ),
      );
    }
    final frameRate = switch (_chosenRate) {
      _ when _isPhone => _onPhone?.$2 ?? _advice.frameRate,
      final int rate => rate,
      _Pick.other => parseFrameRate(_frameRate.text),
      _ => _advice.frameRate,
    };
    final (width, (height, isHeightValid)) = switch (_chosenSize) {
      _ when _isPhone => (null, (_onPhone?.$1 ?? _advice.height, true)),
      final PictureSize size => (size.width, (size.height, true)),
      _Pick.full => (null, (null, true)),
      _Pick.other => (null, parseHeight(_height.text)),
      _ => (null, (_advice.height, true)),
    };
    if (frameRate == null || !isHeightValid) {
      final field = frameRate == null ? 'frames per second' : 'picture height';
      setState(() => _problem = 'For $field, enter a whole number from 1 up.');
      return;
    }
    final isAdvice = frameRate == _advice.frameRate && height == _advice.height;
    final maxKbps = isAdvice ? _advice.kbps : null;
    Navigator.pop(
      context,
      ShareChoice(
        source,
        frameRate,
        height,
        width: width,
        maxKbps: maxKbps,
        withSound: _offersSound ? _withSound : null,
        tellsFollowers: _tellsFollowers,
        isPlanned: widget.plannedFor == null || _isPlanned,
        isInPart: _isInPart,
        part: _part,
        encoder: _encoders.isEmpty
            ? null
            : EncoderChoice(
                _chosenEncoder,
                _preset,
                _chosenFormat,
                _hasLight(
                  widget.limits
                          .apply(
                            frameRate: frameRate,
                            sourceHeight: _sizeOfSource()?.height.round(),
                            height: height,
                            mostKbps: maxKbps,
                          )
                          .bitrate ~/
                      1000,
                ),
              ),
        picks: SharePicks(
          aim: _aim,
          size: switch (_size) {
            _ when _isPhone => switch (_onPhone) {
              (final height, _) => (width: null, height: height),
              null => null,
            },
            final PictureSize size => size,
            _Pick.recommended => null,
            _ => (width: null, height: height),
          },
          frameRate: switch (_rate) {
            _ when _isPhone => _onPhone?.$2,
            final int rate => rate,
            _Pick.recommended => null,
            _ => frameRate,
          },
          format: _format,
        ),
      ),
    );
  }

  Widget _resolutions() => DropdownButtonFormField<Object>(
    isExpanded: true,
    initialValue: _chosenSize,
    decoration: const InputDecoration(
      labelText: 'Resolution',
      helperText: 'Made smaller to fit, but never stretched or larger.',
      helperMaxLines: 2,
    ),
    items: [
      _item(_Pick.recommended, 'Recommended (${_advice.height} lines)'),
      _item(_Pick.full, 'Full size'),
      for (final MapEntry(key: shape, value: sizes) in shareSizes.entries) ...[
        DropdownMenuItem(
          value: shape,
          enabled: false,
          child: Text(
            shape,
            style: TextStyle(
              fontWeight: FontWeight.bold,
              color: Theme.of(context).colorScheme.primary,
            ),
          ),
        ),
        for (final size in sizes)
          _item(
            size,
            '${size.width} × ${size.height}',
            isAllowed: _allowsHeight(size.height),
          ),
      ],
      _item(_Pick.other, 'Other…'),
    ],
    onChanged: (size) => setState(() {
      if (size == _Pick.other) _height.text = '${_heightNow ?? ''}';
      _size = size!;
    }),
  );

  static const _phonePictures = [
    (1080, 60),
    (1080, 30),
    (720, 60),
    (720, 30),
    (480, 30),
  ];

  /// Resolution and frame rate in one list, because a phone has little room.
  Widget _phonePicture() => DropdownButtonFormField<Object>(
    isExpanded: true,
    initialValue: _onPhone ?? _Pick.recommended,
    decoration: const InputDecoration(labelText: 'Picture'),
    items: [
      _item(
        _Pick.recommended,
        'Recommended: ${_advice.height}p, ${_advice.frameRate} fps',
      ),
      for (final (height, rate) in _phonePictures)
        _item(
          (height, rate),
          '${height}p, $rate fps',
          isAllowed: _allowsHeight(height) && _allowsRate(rate),
        ),
    ],
    onChanged: (picked) =>
        setState(() => _onPhone = picked is (int, int) ? picked : null),
  );

  /// What someone should know before Android asks its own question. It comes every time.
  List<Widget> _forPhone() {
    final canShareApp = _sources?.any((one) => one.kind == ShareKind.window);
    return [
      _Warning(
        icon: Icons.notifications_none,
        title: 'Notifications can show in the picture',
        text: canShareApp ?? false
            ? 'Share a single app to keep them out. For the whole screen, turn on '
                  "your phone's own do not disturb first."
            : "Turn on your phone's own do not disturb first.",
      ),
      const SizedBox(height: 12),
      const _Warning(
        icon: Icons.visibility_off_outlined,
        title: 'Keep passwords and your bank closed',
        text: 'Some apps hide themselves from sharing, but most do not.',
      ),
      if (widget.makesWay) ...[
        const SizedBox(height: 12),
        const _Warning(
          icon: Icons.phone_outlined,
          title: 'A phone call can show for a moment',
          text:
              'Null9 covers your screen once your phone rings. Viewers may see '
              'who is calling just before that.',
        ),
      ],
      const SizedBox(height: 20),
      _phonePicture(),
      if (_onPhone == null) ...[const SizedBox(height: 8), Text(_aboutAdvice)],
      const SizedBox(height: 16),
      const Text(
        'The sound of your apps is not shared. Android asks next what to share. '
        'The share ends when the screen turns off.',
      ),
    ];
  }

  /// The height that is picked. Null for full size.
  int? get _heightNow => switch (_chosenSize) {
    final PictureSize size => size.height,
    _Pick.full => null,
    _Pick.other => parseHeight(_height.text).$1,
    _ => _advice.height,
  };

  Widget _frameRates() => DropdownButtonFormField<Object>(
    isExpanded: true,
    initialValue: _chosenRate,
    decoration: const InputDecoration(labelText: 'Frames per second'),
    items: [
      _item(_Pick.recommended, 'Recommended (${_advice.frameRate})'),
      for (final rate in shareFrameRates)
        _item(rate, '$rate', isAllowed: _allowsRate(rate)),
      _item(_Pick.other, 'Other…'),
    ],
    onChanged: (rate) => setState(() {
      if (rate == _Pick.other) {
        final now = _chosenRate;
        _frameRate.text = '${now is int ? now : _advice.frameRate}';
      }
      _rate = rate!;
    }),
  );

  DropdownMenuItem<Object> _item(
    Object value,
    String text, {
    bool isAllowed = true,
  }) => DropdownMenuItem(
    value: value,
    enabled: isAllowed,
    child: Text(
      isAllowed ? text : '$text, more than this server allows',
      overflow: TextOverflow.ellipsis,
      style: isAllowed
          ? null
          : TextStyle(color: Theme.of(context).disabledColor),
    ),
  );

  bool get _offersSound =>
      widget.startsWithSound != null &&
      widget.calls.shareSupport.sound &&
      widget.maySendSound &&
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
              'You see everyone who watches. The share is under Streams too, with a '
              'chat for everyone who can see $name.',
        null => null,
      };

  String get _aboutAdvice => [
    _hasLight(_advice.kbps)
        ? 'It sends up to ${_mbps(_advice.kbps + LightSize.kbps)}. A part of '
              'that is a smaller picture for viewers with a slow connection.'
        : 'It sends up to ${_mbps(_advice.kbps)}.',
    if (widget.sendTest != null) _aboutUpload,
    ?switch (_advice.bound) {
      ShareBound.server => 'This server allows no more.',
      ShareBound.upload => 'More would not leave your upload room to spare.',
      ShareBound.computer =>
        'Null9 cannot measure your ${_isPhone ? 'phone' : 'computer'} yet. If it '
            'is fast, try more.',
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
    final tabs = widget.onTerminal == null
        ? null
        : Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: SegmentedButton<bool>(
              expandedInsets: EdgeInsets.zero,
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(
                  value: false,
                  icon: Icon(Icons.monitor),
                  label: Text('Screen or window'),
                ),
                ButtonSegment(
                  value: true,
                  icon: Icon(Icons.terminal),
                  label: Text('Terminal'),
                ),
              ],
              selected: {_isTerminal},
              onSelectionChanged: (chosen) =>
                  setState(() => _isTerminal = chosen.single),
            ),
          );
    if (_isTerminal) {
      return AlertDialog(
        title: const Text('Share'),
        scrollable: true,
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [?tabs, const _AboutTerminal()],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton.icon(
            onPressed: () {
              Navigator.pop(context);
              widget.onTerminal!();
            },
            icon: const Icon(Icons.terminal, size: 18),
            label: const Text('Open a terminal'),
          ),
        ],
      );
    }
    return AlertDialog(
      title: Text(tabs == null ? widget.title : 'Share'),
      scrollable: true,
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ?widget.header,
            ?tabs,
            if (_isPhone)
              ..._forPhone()
            else if (widget.calls.shareSupport.desktopOffers)
              const Text(
                'Your desktop will ask which screen or window to share.',
              )
            else if (widget.calls.shareSupport.desktopAsks)
              const Text(
                'Your desktop will ask for permission, and may ask twice.',
              ),
            if (sources == null && _problem == null && !_isPhone)
              const Text('Looking for screens and windows…'),
            if (sources != null && sources.isEmpty)
              const Text('Nothing to share was found.'),
            // A long list must not push the settings out of the window.
            if (!_isPhone)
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
                          onTap: () => _choose(other),
                        ),
                    ],
                  ),
                ),
              ),
            if (widget.offersPart && source?.kind == ShareKind.screen)
              PartChoice(
                calls: widget.calls,
                source: source!,
                whyNot: _whyNoPart,
                isInPart: _isInPart,
                part: _part,
                onChanged: (isInPart, part) => setState(() {
                  _isInPart = isInPart;
                  _part = part;
                  _advise();
                }),
              ),
            if (widget.coveringIn case final settings?
                when (isStream || source?.kind == ShareKind.screen) &&
                    !_isPhone)
              CoveringLine(
                settings: settings,
                calls: widget.calls,
                isFromObs: isStream,
                finder: widget.finder,
              ),
            if (_offersSound && !isStream)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                secondary: const Icon(Icons.volume_up_outlined),
                title: const Text('Share sound too'),
                subtitle: Text(_aboutSound),
                value: _withSound,
                onChanged: (isOn) => setState(() => _withSound = isOn),
              ),
            if (widget.plannedFor case final time?)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                secondary: const Icon(Icons.event_outlined),
                title: Text('This is the stream I planned for $time'),
                subtitle: const Text(
                  'People who asked are told once that it has started.',
                ),
                value: _isPlanned,
                onChanged: (isOn) => setState(() => _isPlanned = isOn),
              ),
            if (widget.tellsFollowers != null)
              TellFollowers(
                isOn: _tellsFollowers,
                about: widget.aboutFollowers,
                onChanged: (tells) => setState(() => _tellsFollowers = tells),
              ),
            if (!isStream && !_isPhone) ...[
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
              _resolutions(),
              if (_size == _Pick.other) ...[
                const SizedBox(height: 16),
                TextField(
                  controller: _height,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Picture height',
                    helperText:
                        'Such as 1200 or 1600. Leave empty for full size.',
                  ),
                ),
              ],
              const SizedBox(height: 16),
              _frameRates(),
              if (_rate == _Pick.other) ...[
                const SizedBox(height: 16),
                TextField(
                  controller: _frameRate,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Your own frame rate',
                    helperText: 'Such as 50 or 75.',
                  ),
                ),
              ],
              if (_encoders.isNotEmpty) ...[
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
                      ..._encoders.keys,
                      ShareEncoder.processor,
                    ])
                      DropdownMenuItem(
                        value: one,
                        child: Text(
                          one == ShareEncoder.automatic
                              ? 'Automatic (${encoderName(_encoders.keys.first)})'
                              : encoderName(one),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (encoder) => setState(() {
                    _encoder = encoder!;
                    if (_whyNoPart != null) _forgetPart();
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
                if (_formats.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  DropdownButtonFormField<ShareFormat>(
                    // The list depends on the encoder.
                    key: ValueKey(_chosenEncoder),
                    isExpanded: true,
                    initialValue: _chosenFormat,
                    decoration: const InputDecoration(
                      labelText: 'Format',
                      helperText:
                          'Newer formats look better at the same bitrate. It sends '
                          'H.264 while someone watches who cannot play the one you '
                          'chose.',
                      helperMaxLines: 3,
                    ),
                    items: [
                      for (final one in [ShareFormat.h264, ..._formats])
                        DropdownMenuItem(
                          value: one,
                          child: Text(
                            one == ShareFormat.h264
                                ? 'H.264, plays everywhere'
                                : formatName(one),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (format) => setState(() => _format = format!),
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
            if (!isStream && !_isPhone) ...[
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
                  if (_chosenSize != _Pick.recommended ||
                      _chosenRate != _Pick.recommended)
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
          onPressed: source == null
              ? null
              : () => unawaited(_askAndShare(source)),
          child: Text(
            widget.button ??
                switch (source) {
                  _ when _isPhone => 'Go on',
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

/// Something to think of before a share, with an icon.
class _Warning extends StatelessWidget {
  const _Warning({required this.icon, required this.title, required this.text});

  final IconData icon;
  final String title;
  final String text;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 14,
      children: [
        Icon(icon, size: 22),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
              Text(text),
            ],
          ),
        ),
      ],
    ),
  );
}

class _AboutTerminal extends StatelessWidget {
  const _AboutTerminal();

  @override
  Widget build(BuildContext context) => Column(
    children: [
      for (final (icon, title, text) in const [
        (
          Icons.terminal,
          'Null9 opens a new terminal for you',
          "A normal one, with all your files. It can't show one that is open already.",
        ),
        (
          Icons.visibility_off_outlined,
          'Nobody sees it yet',
          'Go to your folder and clear up first. You show it when you are ready.',
        ),
        (
          Icons.people_outline,
          'Others can read, enlarge and copy',
          'They can never type into it.',
        ),
      ])
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(icon),
          title: Text(title),
          subtitle: Text(text),
        ),
    ],
  );
}
