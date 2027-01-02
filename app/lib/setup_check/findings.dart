import 'package:flutter/foundation.dart';

/// From where this device reaches the server, as the server sees it.
enum Origin {
  outside,
  sameHouse,
  tailscale,

  /// The name of the server leads to an address that a provider gives to many customers.
  sharedAddress,
}

/// What the check looks at, in this order.
enum SetupPart {
  address,
  certificate,
  live,
  voice,
  secondWay,
  ownAddress,
  upload,
}

enum SetupState {
  waits('Waits'),
  checking('Checking'),
  fine('Fine'),
  worthALook('Worth a look'),
  broken('Broken'),
  notKnown('Not known');

  const SetupState(this.words);

  final String words;
}

/// How a test call went over one of the two ways for voice.
enum CallResult {
  through,

  /// The server took part, but nothing came through on this way.
  blocked,

  /// The part of the server for calls doesn't answer, whatever the way.
  noAnswer,

  /// The test call could not begin, so it says nothing about the way.
  notStarted,

  /// Someone else was in the room. Nothing goes out any more.
  notPrivate,
}

/// When a certificate began, and when it ends.
typedef Certificate = ({DateTime from, DateTime until});

/// One line of the result. [todo] and [guide], a place in the guide for hosts, are only
/// there when something can be done.
typedef SetupLine = ({
  SetupPart part,
  String title,
  SetupState state,
  String words,
  String? todo,
  String? guide,
});

/// What to do next, for the worst line only.
typedef SetupAdvice = ({
  SetupState state,
  String title,
  String text,
  String? guide,
});

/// What a check of the setup found out so far. Null is what it does not know.
@immutable
class SetupFindings {
  const SetupFindings({
    this.origin,
    this.hasFront = false,
    this.certificate,
    this.isLive,
    this.passesLive,
    this.voice,
    this.secondWay,
    this.findsOwnAddress,
    this.hasUpload = false,
    this.uploadMbps,
    this.leavesOutUpload = false,
  });

  final Origin? origin;

  /// Whether the web part of the server was asked for [certificate] and [passesLive].
  final bool hasFront;
  final Certificate? certificate;

  /// Whether this app hears of messages at once.
  final bool? isLive;

  /// Whether what is in front of Null9 passes on live connections. Null from a server that
  /// is too old to say.
  final bool? passesLive;

  /// Port 7882. In the same house, this is a test call over any way.
  final CallResult? voice;

  /// Port 7881.
  final CallResult? secondWay;

  /// Port 3478.
  final bool? findsOwnAddress;

  final bool hasUpload;

  /// What the server sent in a second, at the least.
  final double? uploadMbps;
  final bool leavesOutUpload;

  SetupFindings copyWith({
    Origin? origin,
    bool? hasFront,
    Certificate? certificate,
    bool? isLive,
    bool? passesLive,
    CallResult? voice,
    CallResult? secondWay,
    bool? findsOwnAddress,
    bool? hasUpload,
    double? uploadMbps,
    bool? leavesOutUpload,
  }) => SetupFindings(
    origin: origin ?? this.origin,
    hasFront: hasFront ?? this.hasFront,
    certificate: certificate ?? this.certificate,
    isLive: isLive ?? this.isLive,
    passesLive: passesLive ?? this.passesLive,
    voice: voice ?? this.voice,
    secondWay: secondWay ?? this.secondWay,
    findsOwnAddress: findsOwnAddress ?? this.findsOwnAddress,
    hasUpload: hasUpload ?? this.hasUpload,
    uploadMbps: uploadMbps ?? this.uploadMbps,
    leavesOutUpload: leavesOutUpload ?? this.leavesOutUpload,
  );

  /// Whether the router of the server is not on the way, so that nothing here says whether
  /// it lets others in.
  bool get isInside =>
      origin == Origin.sameHouse || origin == Origin.sharedAddress;

  /// What a stream with good settings uses, for each of its viewers.
  static const streamMbps = 8;

  int get viewers => (uploadMbps ?? 0) ~/ streamMbps;

  /// In the same house, the three ports are one line.
  List<SetupPart> get parts => [
    for (final part in SetupPart.values)
      if (!isInside ||
          part != SetupPart.secondWay && part != SetupPart.ownAddress)
        part,
  ];

  /// How many of the [parts] have a result.
  int get done => parts.where((part) => resultOf(part) != null).length;

  /// Null while it is not known yet. [host] is the name of the server, and [dateText]
  /// writes a day as the person's system does.
  SetupLine? resultOf(
    SetupPart part, {
    String host = '',
    String Function(DateTime day)? dateText,
    DateTime? now,
  }) {
    final found = switch (part) {
      SetupPart.address => _address,
      SetupPart.certificate => _certificate(
        now ?? DateTime.now(),
        dateText ?? (_) => '',
      ),
      SetupPart.live => _live(host),
      SetupPart.voice => isInside ? _voiceInside : _voice,
      SetupPart.secondWay => _secondWay,
      SetupPart.ownAddress => _ownAddress,
      SetupPart.upload => _upload,
    };
    if (found == null) return null;
    final (state, words, todo, guide) = found;
    return (
      part: part,
      title: titleOf(part, host),
      state: state,
      words: words,
      todo: todo,
      guide: guide,
    );
  }

  String titleOf(SetupPart part, String host) => switch (part) {
    SetupPart.address => 'The address $host',
    SetupPart.certificate => 'The certificate',
    SetupPart.live => 'Messages and live news',
    SetupPart.voice when isInside => 'Voice and video',
    SetupPart.voice => 'Voice and video, port 7882, UDP',
    SetupPart.secondWay => 'The second way for voice, port 7881, TCP',
    SetupPart.ownAddress => "Finding one's own address, port 3478, UDP",
    SetupPart.upload => 'Upload',
  };

  _Found? get _address => switch (origin) {
    null => null,
    Origin.outside => _fine('Null9 reaches it from outside'),
    Origin.sameHouse => _unknown(
      'It answers here. From outside, nobody knows yet',
    ),
    Origin.tailscale => _fine(
      "Over Tailscale. The ports of your router don't matter then",
    ),
    Origin.sharedAddress => (
      SetupState.broken,
      'Your internet provider shares your address with others',
      'Ask for a public IPv4 address, or use Tailscale.',
      _tailscale,
    ),
  };

  _Found? _certificate(DateTime now, String Function(DateTime day) dateText) {
    if (!hasFront) return null;
    final certificate = this.certificate;
    if (certificate == null) {
      return _unknown('This address is used without one');
    }
    final (:from, :until) = certificate;
    final left = until.difference(now);
    // It is renewed when a third of its time is left.
    final isLate =
        left < const Duration(days: 7) && left < until.difference(from) ~/ 6;
    if (!isLate) {
      // One that lasts longer was bought, or made by hand.
      final renews = until.difference(from) < const Duration(days: 100);
      return _fine(
        'Lasts until ${dateText(until)}${renews ? ', and renews itself' : ''}',
      );
    }
    return (
      SetupState.worthALook,
      'It ends in ${switch (left.inDays) {
        < 1 => 'less than a day',
        1 => '1 day',
        final days => '$days days',
      }}, and should have been renewed',
      'Port 80, TCP, has to be open for that.',
      _needs,
    );
  }

  _Found? _live(String host) {
    if (isLive == null) return null;
    if (isLive!) return _fine('They come through at once');
    if (passesLive == false) {
      return (
        SetupState.broken,
        "The proxy in front doesn't pass on live connections",
        'Turn on WebSockets for $host in your proxy.',
        _proxy,
      );
    }
    return (
      SetupState.worthALook,
      'They don\'t come through at the moment',
      'Check again in a minute.',
      null,
    );
  }

  _Found? get _voiceInside => switch (voice) {
    null => null,
    CallResult.through => _unknown('A test call works within this house'),
    CallResult.blocked => (
      SetupState.worthALook,
      "A call from this house doesn't come back through your router",
      'Check from outside before you change anything.',
      _needs,
    ),
    _ => _noCall(voice!),
  };

  /// What to say when the test call tells nothing about the port.
  static _Found _noCall(CallResult result) => result == CallResult.noAnswer
      ? (
          SetupState.broken,
          "The part of your server for calls doesn't answer",
          'Run ./check.sh in the deploy folder on its machine.',
          _check,
        )
      : _unknown('The test call could not start');

  /// Whether both ways for voice are closed.
  bool get isNobodyHeard =>
      !isInside &&
      voice == CallResult.blocked &&
      secondWay == CallResult.blocked;

  _Found? get _voice {
    switch (voice) {
      case null:
        return null;
      case CallResult.through:
        return _fine('A test call got through');
      case CallResult.blocked:
        break;
      case final other:
        return _noCall(other);
    }
    // What is wrong depends on the other two ways.
    if (secondWay == null || findsOwnAddress == null) return null;
    final mayBeThisNetwork =
        !findsOwnAddress! && secondWay == CallResult.through;
    return mayBeThisNetwork
        ? (
            SetupState.worthALook,
            'This network may block it. Offices and hotels often do',
            'Check again from another network before you change anything.',
            _needs,
          )
        : (
            SetupState.broken,
            'The test call did not get through',
            _open('7882, UDP,'),
            _needs,
          );
  }

  _Found? get _secondWay => switch (secondWay) {
    null => null,
    CallResult.through => _fine('For networks that block the first one'),
    CallResult.blocked => (
      isNobodyHeard ? SetupState.broken : SetupState.worthALook,
      "People whose network blocks UDP can't talk",
      _open('7881, TCP,'),
      _needs,
    ),
    _ => _unknown('The test call could not start'),
  };

  _Found? get _ownAddress => switch (findsOwnAddress) {
    null => null,
    true => _fine('So that no outside company is asked'),
    false => (
      SetupState.worthALook,
      'Some people need longer until they are in a call',
      _open('3478, UDP,'),
      _needs,
    ),
  };

  /// Over Tailscale, no router has to let anything through.
  String _open(String port) => origin == Origin.tailscale
      ? 'Allow port $port in the firewall of the machine that runs Null9.'
      : 'Forward port $port in your router to the machine that runs Null9.';

  _Found? get _upload {
    if (leavesOutUpload) return _unknown('Left out, as you chose');
    if (!hasUpload) return null;
    if (isInside) {
      return _unknown("From within this house, it can't be measured");
    }
    final mbps = uploadMbps;
    if (mbps == null) return _unknown('It could not be measured');
    final speed = 'At least ${mbpsText(mbps)}';
    return switch (viewers) {
      0 => (
        SetupState.worthALook,
        '$speed. Enough for voice, and for no viewer of a stream with '
            '$streamMbps Mbit/s',
        "This device's own connection can be the limit too.",
        _speed,
      ),
      final viewers => _fine(
        '$speed. Enough for $viewers ${viewers == 1 ? 'viewer' : 'viewers'} of '
        'a stream with $streamMbps Mbit/s',
      ),
    };
  }

  static String mbpsText(double mbps) =>
      '${mbps < 10 ? (mbps * 10).floor() / 10 : mbps.floor()} Mbit/s'
          .replaceFirst('.0 ', ' ');

  /// The one thing to say on top once all is done.
  SetupAdvice adviceFor(String host) {
    if (origin == Origin.sameHouse && !_isAny(SetupState.broken, host)) {
      return (
        state: SetupState.notKnown,
        title: 'You are in the same house as your server',
        text: '',
        guide: null,
      );
    }
    if (isNobodyHeard) {
      return (
        state: SetupState.broken,
        title: 'Nobody can talk from outside',
        text: origin == Origin.tailscale
            ? 'Neither port for voice gets through. Allow 7882, UDP, and 7881, '
                  'TCP, in the firewall of the machine that runs Null9.'
            : 'Neither port for voice gets through. Forward 7882, UDP, and 7881, '
                  'TCP, in your router to the machine that runs Null9.',
        guide: _needs,
      );
    }
    for (final state in [SetupState.broken, SetupState.worthALook]) {
      for (final part in parts) {
        final line = resultOf(part, host: host);
        if (line?.state == state) return _adviceOn(line!);
      }
    }
    if (_isAny(SetupState.notKnown, host, except: leavesOutUpload)) {
      return (
        state: SetupState.notKnown,
        title: 'Nothing wrong so far',
        text: 'Some of it could not be checked. Check again in a minute.',
        guide: null,
      );
    }
    return (
      state: SetupState.fine,
      title: 'Everything gets through',
      text: origin == Origin.tailscale
          ? 'People in your Tailscale network can reach your server. Now you can '
                'invite them.'
          : 'People can reach your server from outside. Now you can invite them.',
      guide: null,
    );
  }

  bool _isAny(SetupState state, String host, {bool except = false}) =>
      parts.any(
        (part) =>
            !(except && part == SetupPart.upload) &&
            resultOf(part, host: host)?.state == state,
      );

  SetupAdvice _adviceOn(SetupLine line) {
    final isBroken = line.state == SetupState.broken;
    final title = switch (line.part) {
      SetupPart.address => 'Nobody can reach your server from outside',
      SetupPart.certificate => 'The certificate ends soon',
      SetupPart.live =>
        isBroken ? 'Messages come late' : 'Live news is not there right now',
      SetupPart.voice when voice == CallResult.noAnswer =>
        'Nobody can start a call',
      SetupPart.voice when isInside => 'Calls at home may not work',
      SetupPart.voice when isBroken => "Voice doesn't get through on port 7882",
      SetupPart.voice => 'This network may block voice',
      SetupPart.secondWay => 'The second way for voice is closed',
      SetupPart.ownAddress => 'Calls can take longer to start',
      SetupPart.upload => 'Your upload may be too slow for streams',
    };
    // While the second way is open, calls still work.
    final more =
        line.part == SetupPart.voice &&
            !isInside &&
            isBroken &&
            secondWay == CallResult.through
        ? ' Until then, calls take the slower second way.'
        : '';
    final words = switch (line.part) {
      SetupPart.voice when isBroken && voice == CallResult.blocked => '',
      _ => '${line.words}. ',
    };
    return (
      state: line.state,
      title: title,
      text: '$words${line.todo ?? ''}$more'.trim(),
      guide: line.guide,
    );
  }

  /// For whoever helps the host. It holds no names, addresses or keys, only words and numbers
  /// from here.
  String copied({
    required String app,
    required String? server,
    required DateTime now,
  }) {
    String call(CallResult? result) => switch (result) {
      null => 'not checked',
      CallResult.through => isInside ? 'works at home' : 'fine',
      CallResult.blocked => 'broken, no answer',
      CallResult.noAnswer => 'broken, no part for calls',
      CallResult.notStarted => 'not known, no test call',
      CallResult.notPrivate => 'stopped, someone else was in the room',
    };
    final days = certificate?.until.difference(now).inDays;
    return [
      'Null9 $app, server ${server ?? 'not known'}, ${switch (origin) {
        null => 'place not known',
        Origin.outside => 'from outside',
        Origin.sameHouse => 'from the same house',
        Origin.tailscale => 'over Tailscale',
        Origin.sharedAddress => 'from the same house, with a shared address',
      }}',
      'Address: ${switch (origin) {
        null => 'not checked',
        Origin.sameHouse => 'not known',
        Origin.sharedAddress => 'broken, shared by the provider',
        _ => 'fine',
      }}',
      'Certificate: ${!hasFront
          ? 'not checked'
          : days == null
          ? 'none'
          : '${days < 7 ? 'worth a look' : 'fine'}, $days days'}',
      'Live news: ${switch ((isLive, passesLive)) {
        (null, _) => 'not checked',
        (true, _) => 'fine',
        (false, false) => 'broken, stopped by a proxy',
        (false, _) => 'not there',
      }}',
      if (isInside)
        'Voice: ${call(voice)}'
      else ...[
        '7882 UDP: ${call(voice)}',
        '7881 TCP: ${call(secondWay)}',
        '3478 UDP: ${switch (findsOwnAddress) {
          null => 'not checked',
          true => 'fine',
          false => 'broken, no answer',
        }}',
      ],
      'Upload: ${switch (uploadMbps) {
        final mbps? => 'at least ${mbpsText(mbps)}',
        null when leavesOutUpload => 'left out',
        null => 'not measured',
      }}',
    ].join('\n');
  }

  // Places in the guide for hosts.
  static const _needs = 'what-you-need';
  static const _proxy = 'if-the-machine-already-has-a-web-proxy';
  static const _tailscale = 'reach-it-over-tailscale';
  static const _check = 'check-your-setup';
  static const _speed = 'how-much-upload-speed-you-need';
}

typedef _Found = (SetupState state, String words, String? todo, String? guide);

_Found _fine(String words) => (SetupState.fine, words, null, null);
_Found _unknown(String words) => (SetupState.notKnown, words, null, null);
