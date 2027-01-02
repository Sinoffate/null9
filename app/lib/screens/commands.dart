import 'dart:async';

import '../api/models.dart';
import '../counters/counter_words.dart';
import '../call_signs/knocks.dart';
import '../call/call_service.dart';
import '../guests/passes.dart' show InvitingGuests;
import '../forms/channel_form.dart';
import '../game_shelf/shelf.dart' show ListedGame;
import '../game_shelf/shelves.dart' show GamesTab, ShelfPlace;
import '../short_commands/short_commands.dart';
import '../state/call_volumes.dart';
import '../state/command_names.dart';
import '../state/line_writer.dart';
import '../api/null9_api.dart';
import '../permissions/timeouts.dart' show minutesText;
import '../sleep_timer/sleep_timer.dart';
import '../state/session.dart';
import '../status/own_menu.dart' show statusProblem;
import '../status/person_status.dart';
import '../times/moment.dart';
import '../timer/call_timer.dart';

/// What came of a command, in words.
typedef Said = ({String words, bool isProblem});

Said _did(String words) => (words: words, isProblem: false);
Said _cannot(String words) => (words: words, isProblem: true);

/// One way to finish what someone types.
class Suggestion {
  const Suggestion(this.line, this.about, this.run, {String? shown})
    : shown = shown ?? line,
      cursor = null;

  /// Puts the text of [command] into the line, as a message that nobody sent yet.
  Suggestion.text(ShortCommand command, {bool isHidden = false})
    : line = command.written.text,
      cursor = command.written.cursor,
      shown = '/${command.word}',
      about = [
        isHidden ? hiddenText : command.summary,
        if (command.needsNewWord) needsNewWord,
      ].join('. '),
      run = null;

  /// The whole line. Ends in a space when more has to follow.
  final String line;

  /// The same with a word for what is still missing.
  final String shown;
  final String about;

  /// Null when more has to follow.
  final FutureOr<Said> Function()? run;

  /// Where in [line] the person goes on typing, if it is a text of their own.
  final int? cursor;
}

/// Something to do by typing its name after a slash.
class Command {
  const Command(
    this.name,
    this.about,
    FutureOr<Said> Function() this.run, {
    this.isOffered = true,
    this.options,
  }) : takes = '';

  /// Needs more words, which [options] finds for what was typed of them.
  const Command.about(
    this.name,
    this.takes,
    this.about,
    List<Suggestion> Function(String typed) this.options,
  ) : run = null,
      isOffered = true;

  final String name;

  /// What has to follow the name, in one word.
  final String takes;
  final String about;
  final FutureOr<Said> Function()? run;

  /// The ways to go on after the name. With [run], nothing has to follow.
  final List<Suggestion> Function(String typed)? options;

  /// Whether it is of use now. If not, only its whole name finds it, and then it says why.
  final bool isOffered;
}

/// What to say when nothing fits [text].
Said nothingFor(
  String text,
  List<Command> commands, {
  List<ShortCommand> own = const [],
}) {
  final [name, ...rest] = text.trimRight().split(' ');
  final isKnown = [
    for (final one in commands) one.name,
    for (final one in own) one.word,
  ].any((one) => '/$one' == name.toLowerCase());
  return _cannot(
    isKnown && rest.isNotEmpty
        ? 'Nothing fits "${rest.join(' ')}". Remove it to see what does.'
        : 'There is no command $name. Type / to see them all, or put a space in '
              'front to send it as a message.',
  );
}

/// The ways to finish [text]. The first one is what Enter does. The person's [own] short
/// commands come last, and only with their words if [hidesTexts].
List<Suggestion> suggestionsFor(
  String text,
  List<Command> commands, {
  List<ShortCommand> own = const [],
  bool hidesTexts = false,
}) => [
  ..._suggestionsFor(text, commands),
  if (shortCommandBefore(text.trimRight(), text.trimRight().length)
      case final begun?)
    for (final one in own)
      if (text.endsWith(' ')
          ? one.word == begun.name.toLowerCase()
          : one.word.startsWith(begun.name.toLowerCase()))
        Suggestion.text(one, isHidden: hidesTexts),
];

List<Suggestion> _suggestionsFor(String text, List<Command> commands) {
  assert(commands.every((one) => commandNames.contains(one.name)));
  if (!isCommand(text)) return const [];
  final typed = text.substring(1);
  final space = typed.indexOf(' ');
  final name = (space < 0 ? typed : typed.substring(0, space)).toLowerCase();
  if (space < 0) {
    return [
      for (final isExact in [true, false])
        for (final command in commands)
          if (isExact
              ? command.name == name
              : command.name != name &&
                    command.isOffered &&
                    command.name.startsWith(name))
            Suggestion(
              '/${command.name}${command.takes.isEmpty ? '' : ' '}',
              command.about,
              command.run,
              shown: '/${command.name} ${command.takes}'.trimRight(),
            ),
    ];
  }
  final rest = typed.substring(space + 1).trimLeft();
  for (final command in commands) {
    if (command.name != name) continue;
    if (command.options case final options?) return options(rest);
    return [if (rest.isEmpty) Suggestion('/$name', command.about, command.run)];
  }
  return const [];
}

/// Those of [all] whose name fits [typed], the closest first.
List<T> _called<T>(String typed, Iterable<T> all, String Function(T) nameOf) {
  final wanted = typed.trimRight().toLowerCase();
  final ranks = <List<T>>[[], [], []];
  for (final one in all) {
    final name = nameOf(one).toLowerCase();
    if (name == wanted) {
      ranks[0].add(one);
    } else if (name.startsWith(wanted)) {
      ranks[1].add(one);
    } else if (name.contains(wanted)) {
      ranks[2].add(one);
    }
  }
  return [for (final some in ranks) ...some];
}

/// What the commands do in the rest of the app. Null is what this person can't do now.
class CommandPlaces {
  const CommandPlaces({
    required this.join,
    required this.open,
    required this.split,
    required this.besideName,
    required this.close,
    required this.mute,
    required this.deafen,
    required this.camera,
    required this.stopCamera,
    required this.share,
    required this.stopSharing,
    this.cover,
    this.uncover,
    required this.check,
    this.terminal,
    required this.leave,
    required this.inviteGuest,
    required this.openCall,
    required this.time,
    required this.search,
    required this.threads,
    required this.streams,
    required this.events,
    required this.games,
    required this.people,
    required this.decisions,
    required this.counters,
    required this.soundboard,
    required this.sleepTimer,
    required this.whiteboard,
    required this.teams,
    required this.settings,
    required this.normal,
    this.fillIn,
    this.safeText = _asItIs,
  });

  static String _asItIs(String text) => text;

  /// Answers whether they went ahead.
  final Future<bool> Function(Channel channel) join;
  final void Function(Channel channel) open;

  /// Null where there is no room for a second channel.
  final void Function(Channel channel)? split;

  /// The channel beside the open one, or null.
  final String? besideName;
  final void Function() close;

  /// Each of these turns it on or off.
  final Future<void> Function()? mute;
  final Future<void> Function()? deafen;

  /// Shows the person their own camera first.
  final Future<void> Function()? camera;
  final Future<void> Function()? stopCamera;
  final Future<void> Function()? share;
  final Future<void> Function()? stopSharing;

  /// Puts the pause card up. Null if there is nothing to cover, or it is up already.
  final Future<void> Function()? cover;

  /// Takes it away. Null if it is not up.
  final Future<void> Function()? uncover;

  /// Finds out why a call sounds bad.
  final void Function() check;
  final Future<void> Function()? terminal;
  final Future<void> Function() leave;

  /// Makes a guest pass, for [channel] at first.
  final void Function(Channel channel) inviteGuest;
  final void Function() openCall;

  /// Adds a time of day to the message, or lets the person choose one if that is none.
  final void Function(String typed)? time;
  final void Function() search;
  final void Function() threads;
  final void Function() streams;
  final void Function() events;
  final void Function() games;
  final void Function() people;

  /// Null where nothing of decisions is shown.
  final void Function()? decisions;

  /// Null where nothing can be counted.
  final void Function()? counters;
  final void Function()? soundboard;

  /// Null without the switch for what comes after 0.5.0.
  final SleepTimer? sleepTimer;

  /// Opens the whiteboard of the call, or says why it can't. Null where there is none.
  final ({String? whyNot, void Function() open})? whiteboard;

  /// Opens the window that splits the call into teams, or says why not.
  final ({String? whyNot, void Function() open})? teams;
  final void Function() settings;

  /// Goes back to the normal view.
  final void Function() normal;

  /// What someone wrote, as it may be on screen now.
  final String Function(String text) safeText;

  /// Opens a form of the channel on screen. Null if it has none.
  final void Function(FormTitle form)? fillIn;
}

/// Everything that can be typed now.
List<Command> commandsFor(
  Session session,
  CallVolumes volumes,
  CommandPlaces to,
) {
  final channels = session.server?.channels ?? const <Channel>[];
  final callChannel = session.callChannel;
  final isIn = callChannel != null;

  String who(Channel channel) => switch ([
    for (final id in session.callers(channel.id).keys)
      id == session.account.id ? 'You' : session.nameInWords(id),
  ]) {
    [] => 'Empty',
    final names => names.join(', '),
  };
  String news(Channel channel) => channel.kind == ChannelKind.voice
      ? who(channel)
      : channel.unread == 0
      ? 'Nothing new'
      : '${channel.unread} new'
            '${channel.mentions > 0 ? ', ${channel.mentions} for you' : ''}';

  List<Suggestion> toChannel(
    String command,
    String typed,
    Iterable<Channel> all,
    String Function(Channel) about,
    FutureOr<Said> Function(Channel) run,
  ) => [
    for (final channel in _called(typed, all, (one) => one.name))
      Suggestion(
        '/$command ${channel.name}',
        about(channel),
        () => run(channel),
      ),
  ];

  const outside = 'You are not in a call. Type /join to see the channels.';
  Future<Said> inCall(
    Future<void> Function()? action,
    String Function() then,
  ) async {
    if (!isIn) return _cannot(outside);
    if (action == null) {
      return _cannot('That does not work until the call is connected.');
    }
    await action();
    return _did(then());
  }

  Future<Said> setMuted({required bool isMuted}) async {
    final before = session.calls.state.value;
    if (isIn && !isMuted && to.mute == null && before.phase != CallPhase.idle) {
      return _cannot(session.muteReason(callChannel));
    }
    if (isIn && before.isMuted == isMuted) {
      return _cannot(isMuted ? 'You are muted already.' : 'You are not muted.');
    }
    return inCall(
      to.mute,
      () => session.calls.state.value.isMuted
          ? 'You are muted.'
          : 'You are not muted any more.',
    );
  }

  Future<Said> setDeafened({required bool isDeafened}) async {
    if (isIn && session.calls.state.value.isDeafened == isDeafened) {
      return _cannot(
        isDeafened ? 'You are deafened already.' : 'You are not deafened.',
      );
    }
    return inCall(
      to.deafen,
      () => session.calls.state.value.isDeafened
          ? 'You hear nobody, and nobody hears you.'
          : 'You hear the call again.',
    );
  }

  final state = session.calls.state.value;
  final others = [
    for (final id in session.callersInCall.keys)
      if (id != session.account.id) id,
  ];
  String nameOf(String id) =>
      session.nameOf(id, serverId: session.callServerId);
  String percent(double volume) => '${(volume * 100).round()}%';

  List<Suggestion> volume(String typed) {
    final people = [
      for (final id in _called(typed, others, nameOf))
        Suggestion(
          '/volume ${nameOf(id)} ',
          [
            '${percent(volumes.of(id))} now',
            ?session.guestSignOf(id)?.inText,
          ].join(', '),
          null,
        ),
    ];
    // A name can hold spaces and end in a number, so this is not all there is to it.
    final parts = RegExp(r'^(.*\S)\s+(\d{0,3})%?\s*$').firstMatch(typed);
    if (parts == null) return people;
    final [name, digits] = [parts[1]!.toLowerCase(), parts[2]!];
    final most = (CallVolumes.loudest * 100).round();
    final levels = {
      if (digits.isNotEmpty) int.parse(digits).clamp(0, most),
      for (final level in [25, 50, 75, 100, 150, 200])
        if ('$level'.startsWith(digits)) level,
    };
    return [
      for (final id in others)
        if (nameOf(id).toLowerCase() == name)
          for (final level in levels)
            Suggestion(
              '/volume ${nameOf(id)} $level',
              '$level% for you alone',
              () {
                volumes
                  ..change(id, level / 100)
                  ..keep(id);
                final name = session.nameInWords(
                  id,
                  serverId: session.callServerId,
                );
                return _did('$name is at $level% for you.');
              },
            ),
      ...people,
    ];
  }

  List<Suggestion> sleep(SleepTimer timer, String typed) {
    final digits = typed.trimRight();
    Said set(int minutes) {
      if (!isIn) return _cannot(outside);
      if (state.phase != CallPhase.inCall) {
        return _cannot('That does not work until the call is connected.');
      }
      timer.set(SleepPlan.after(minutes));
      return _did('You leave the call in ${minutesText(minutes)}.');
    }

    final typedMinutes = RegExp(r'^\d{1,4}$').hasMatch(digits)
        ? int.parse(digits)
        : null;
    return [
      if (timer.plan != null && 'off'.startsWith(digits.toLowerCase()))
        Suggestion('/sleep off', 'Turn the sleep timer off', () {
          timer.turnOff();
          return _did('The sleep timer is off.');
        }),
      for (final minutes in {
        if (typedMinutes != null && typedMinutes > 0 && typedMinutes < 24 * 60)
          typedMinutes,
        for (final one in [30, 60, 120])
          if ('$one'.startsWith(digits)) one,
      })
        Suggestion(
          '/sleep $minutes',
          'Leave in ${minutesText(minutes)}',
          () => set(minutes),
        ),
    ];
  }

  Said go(void Function() open, String words) {
    open();
    return _did(words);
  }

  Future<Said> setStatus(Future<void> Function() how, String words) async {
    try {
      await how();
      return _did(words);
    } on ApiException catch (error) {
      return _cannot(statusProblem(error));
    }
  }

  Future<Said> roll(String dice) async {
    try {
      await session.timeline!.roll(dice);
      return _did('Rolled in ${session.channel!.name}.');
    } on ApiException catch (error) {
      return _cannot(error.message);
    }
  }

  final own = session.account.status;
  Command status(String name, Availability one, String about, String words) =>
      Command(
        name,
        about,
        () => own.availability == one
            ? _cannot('That is your status already.')
            : setStatus(() => session.setAvailability(one), words),
        isOffered: own.availability != one,
      );
  List<Suggestion> words(String typed) {
    final text = typed.trim();
    if (text.isEmpty) {
      return [
        if (own.line.isEmpty)
          Suggestion(
            '/status ',
            'You have no words that others see',
            () => _cannot('Type your words after /status.'),
          )
        else
          Suggestion(
            '/status ',
            'Remove "${own.line}"',
            () => setStatus(
              () => session.setStatus(
                PersonStatus(availability: own.availability),
              ),
              'Your words are gone.',
            ),
          ),
      ];
    }
    final tooMany =
        PersonStatus.charactersIn(text) - PersonStatus.mostCharacters;
    if (tooMany > 0) {
      return [Suggestion('/status $typed', 'Too long by $tooMany', null)];
    }
    return [
      Suggestion(
        '/status $typed',
        'Others see this for an hour',
        () => setStatus(
          () => session.setStatus(
            PersonStatus(
              availability: own.availability,
              words: text,
              endsAt: DateTime.now().add(const Duration(hours: 1)),
            ),
          ),
          'Others see "$text" for an hour.',
        ),
      ),
    ];
  }

  final rounds = session.rounds;
  Future<Said> ready() async {
    if (rounds.isWaitingForMe) {
      final problem = await rounds.say(isReady: true);
      return problem == null ? _did('You are ready.') : _cannot(problem);
    }
    if (rounds.isOpen && rounds.isReady) {
      return _did('You are ready already. ${rounds.waitingInWords}.');
    }
    if (rounds.whyNotStart case final reason?) return _cannot('$reason.');
    final problem = await rounds.start();
    return problem == null
        ? _did('You asked everyone whether they are ready.')
        : _cannot(problem);
  }

  Future<Said> openCamera() async {
    if (!isIn) return _cannot(outside);
    if (to.stopCamera != null) {
      return _cannot('Your camera is on already. Type /camera off.');
    }
    final camera = to.camera;
    if (camera == null) {
      return _cannot(
        '${session.cameraRefusal ?? 'That does not work until the call is connected'}.',
      );
    }
    await camera();
    return _did('');
  }

  Future<Said> stopCamera() async {
    final stop = to.stopCamera;
    if (stop == null) return _cannot('Your camera is not on.');
    await stop();
    return _did('Your camera is off.');
  }

  final signs = session.signs;
  Future<Said> sign(
    Future<void> Function() change,
    String Function() then,
  ) async {
    await change();
    return switch (signs.problem) {
      final problem? => _cannot(problem.endsWith('.') ? problem : '$problem.'),
      null => _did(then()),
    };
  }

  final timers = session.timer;
  Future<Said> startTimer(int minutes) async {
    if (timers.isRunning) {
      return _cannot(
        timers.isMine
            ? 'Your timer is still running.'
            : "${timers.starter}'s timer is still running.",
      );
    }
    final plan = TimerPlan(round: Duration(minutes: minutes));
    final problem = await timers.start(plan);
    return problem == null
        ? _did('You started a timer, ${minutesText(minutes)}.')
        : _cannot(problem);
  }

  List<Suggestion> timerLengths(String typed) {
    final digits = typed.trim();
    final number = int.tryParse(digits);
    if (digits.isNotEmpty && number == null) return const [];
    final least = TimerPlan.shortestRound.inMinutes;
    final most = TimerPlan.longestRound.inMinutes;
    if (number != null && (number < least || number > most)) {
      return [
        Suggestion(
          '/timer $digits',
          'It can take $least to $most minutes',
          null,
        ),
      ];
    }
    return [
      for (final minutes in number == null ? const [15, 5, 25, 45] : [number])
        Suggestion(
          '/timer $minutes',
          '${minutesText(minutes)}, for everyone in the call',
          () => startTimer(minutes),
        ),
    ];
  }

  final countable = [
    for (final channel in {?session.channel, ?callChannel})
      if (session.hasCountersIn(channel.id) && mayCount(channel))
        for (final counter in session.counters.of(channel.id) ?? const [])
          (counter: counter as Counter, channel: channel),
  ];
  Future<Said> count(Counter counter) async {
    if (!session.liveStatus.value.isConnected) {
      return _cannot('There is no connection, so nothing was counted.');
    }
    try {
      await session.counters.count(counter.id, CounterStep.more);
      return _did('One more for ${to.safeText(counter.name)}.');
    } on ApiException catch (error) {
      return _cannot(counterProblem(error, what: 'Not counted'));
    }
  }

  /// Its page then says how it goes on, and has the button to join.
  Future<Said> knock(Channel channel) async {
    final knocks = session.knocks;
    final problem = session.callers(channel.id).isEmpty
        ? 'Nobody is in there. You can knock when someone is.'
        : switch (knocks.ownAt(channel.id)?.phase) {
            KnockPhase.waiting => 'You knocked there already.',
            KnockPhase.letIn => 'Someone let you in already.',
            KnockPhase.unanswered =>
              'Nobody could let you in just now. Try again later.',
            _ => null,
          };
    if (problem == null) await knocks.knock(channel, '');
    to.open(channel);
    return switch (problem ?? knocks.problemAt(channel.id)) {
      final problem? => _cannot(problem),
      null => _did(
        'You knocked on ${channel.name}. The people inside can let you in for '
        'the next 2 minutes.',
      ),
    };
  }

  final doors = [
    for (final channel in channels)
      if (session.knocks.reasonAt(channel) != null) channel,
  ];
  final isSharing = to.stopSharing != null;
  final forms = switch (session.channel) {
    final channel? => session.formsOf(channel),
    null => const <FormTitle>[],
  };
  return [
    Command.about(
      'join',
      'channel',
      'Go to a voice channel',
      (typed) => toChannel(
        'join',
        typed,
        channels.where(
          (one) => session.canJoin(one) || one.id == callChannel?.id,
        ),
        who,
        (channel) async => channel.id == callChannel?.id
            ? _cannot('You are in ${channel.name} already.')
            : await to.join(channel)
            ? _did('Joining ${channel.name}.')
            : _did('You stay where you are.'),
      ),
    ),
    if (doors.isNotEmpty)
      Command.about(
        'knock',
        'channel',
        "Ask to be let in where you can't just join",
        (typed) => toChannel('knock', typed, doors, who, knock),
      ),
    Command.about(
      'open',
      'channel',
      'Read a channel, without joining its call',
      (typed) => toChannel('open', typed, channels, news, (channel) {
        to.open(channel);
        return _did('This is ${channel.name}.');
      }),
    ),
    if (to.split case final split?)
      Command.about(
        'split',
        'channel',
        'Put a second channel beside this one',
        (typed) => toChannel(
          'split',
          typed,
          channels.where((one) => one.id != session.channel?.id),
          news,
          (channel) {
            split(channel);
            return _did('Type /close to put ${channel.name} away.');
          },
        ),
      ),

    if (to.fillIn case final fillIn? when forms.length == 1)
      Command(
        'form',
        'Fill in the form of this channel',
        () => go(() => fillIn(forms.single), ''),
      )
    else if (to.fillIn case final fillIn? when forms.isNotEmpty)
      Command.about(
        'form',
        'name',
        'Fill in a form of this channel',
        (typed) => [
          for (final form in _called(typed, forms, (one) => one.name))
            Suggestion(
              '/form ${form.name}',
              'Fill it in',
              () => go(() => fillIn(form), ''),
            ),
        ],
      ),
    Command('close', 'Close the second channel', () {
      final name = to.besideName;
      if (name == null) return _cannot('There is no second channel.');
      to.close();
      return _did('Closed $name.');
    }, isOffered: to.besideName != null),
    Command(
      'mute',
      'Turn your microphone off',
      () => setMuted(isMuted: true),
      isOffered: isIn && !state.isMuted,
    ),
    Command(
      'unmute',
      'Turn your microphone on',
      () => setMuted(isMuted: false),
      isOffered: isIn && state.isMuted && to.mute != null,
    ),
    Command(
      'deafen',
      'Hear nobody, and be muted',
      () => setDeafened(isDeafened: true),
      isOffered: isIn && !state.isDeafened,
    ),
    Command(
      'undeafen',
      'Hear the call again',
      () => setDeafened(isDeafened: false),
      isOffered: isIn && state.isDeafened,
    ),
    if (others.isNotEmpty)
      Command.about(
        'volume',
        'person',
        'Set how loud someone is for you',
        volume,
      ),
    if (session.signs.isOffered) ...[
      Command(
        'hand',
        signs.isHandUp ? 'Lower your hand' : 'Raise your hand',
        () => sign(
          signs.toggleHand,
          () => signs.isHandUp ? 'Your hand is up.' : 'Your hand is down.',
        ),
      ),
      Command(
        'brb',
        signs.isAway
            ? 'Say that you are back, and stay muted'
            : 'Mute yourself, and show that you are back soon',
        () => sign(
          signs.toggleBreak,
          () => signs.isAway
              ? 'You are muted. Others see that you are back soon.'
              : 'You are back, and still muted. Type /unmute to be heard.',
        ),
      ),
    ],
    if (session.callCameraLimits != null)
      Command(
        'camera',
        'Look at your camera, and turn it on',
        openCamera,
        isOffered: to.camera != null || to.stopCamera != null,
        options: (typed) => [
          if (typed.isEmpty)
            Suggestion(
              '/camera',
              'Look at your camera, and turn it on',
              openCamera,
            ),
          if ('off'.startsWith(typed.trimRight().toLowerCase()))
            Suggestion('/camera off', 'Turn your camera off', stopCamera),
        ],
      ),
    Command('share', 'Choose a screen or window to share', () async {
      if (!isIn) return _cannot(outside);
      if (isSharing) return _cannot('You are sharing already. Type /stop.');
      final share = to.share;
      if (share == null) return _cannot("You can't share a screen now.");
      await share();
      return _did('');
    }, isOffered: to.share != null),
    Command(
      'terminal',
      'Open a terminal that you can show to the call',
      () async {
        final open = to.terminal;
        if (open == null) {
          return _cannot('You have a terminal open, or are not in a call.');
        }
        await open();
        return _did('Only you see it until you show it.');
      },
      isOffered: to.terminal != null,
    ),
    Command('stop', 'Stop sharing your screen', () async {
      final stop = to.stopSharing;
      if (stop == null) return _cannot('You are not sharing a screen.');
      await stop();
      return _did('You stopped sharing.');
    }, isOffered: isSharing),
    if (to.cover case final cover?)
      Command('cover', 'Cover what you share with the pause card', () async {
        await cover();
        return _did('The pause card is coming. The call shows when it is up.');
      }),
    if (to.uncover case final uncover?)
      Command('uncover', 'Show what you share again', () async {
        await uncover();
        return _did('Viewers see your screen again.');
      }),
    Command('check', 'Find out why a call sounds bad', () => go(to.check, '')),
    if (to.sleepTimer case final timer?)
      Command.about(
        'sleep',
        'minutes',
        'Leave the call after so many minutes',
        (typed) => sleep(timer, typed),
      ),
    if (to.whiteboard case final board?)
      Command(
        'board',
        'Draw on a whiteboard with everyone in the call',
        () => switch (board.whyNot) {
          final reason? => _cannot('$reason.'),
          null => go(board.open, ''),
        },
      ),
    Command('leave', 'Leave the call', () async {
      // Also while it is still on its way.
      if (!isIn) return _cannot(outside);
      await to.leave();
      return _did('You left the call.');
    }, isOffered: isIn),
    Command('call', 'Show your call', () {
      if (!isIn) return _cannot(outside);
      return go(to.openCall, 'This is your call.');
    }, isOffered: isIn),
    if (rounds.isOffered)
      Command(
        'ready',
        rounds.isWaitingForMe
            ? 'Say that you are ready'
            : 'Ask everyone in the call whether they are ready',
        ready,
        isOffered: isIn,
      ),
    if (session.channelsForGuests case [final first, ...] && final open)
      Command(
        'guest',
        'Invite a guest into a call',
        () => go(
          () => to.inviteGuest(
            open.firstWhere(
              (one) => one.id == callChannel?.id,
              orElse: () => first,
            ),
          ),
          '',
        ),
      ),
    if (timers.isOffered)
      Command.about(
        'timer',
        'minutes',
        'Start a timer that everyone in the call sees',
        timerLengths,
      ),
    if (to.soundboard case final soundboard?)
      Command(
        'soundboard',
        'Open or close your soundboard',
        () => isIn ? go(soundboard, '') : _cannot(outside),
        isOffered: isIn,
      ),
    if (session.rollsInText &&
        session.timeline != null &&
        (session.channel?.may('send_messages') ?? false))
      Command.about(
        'roll',
        'dice',
        'Roll dice for everyone in the channel, such as 2d6+3',
        (typed) => [
          Suggestion(
            '/roll $typed',
            typed.isEmpty ? 'Such as /roll 2d6+3' : 'Roll $typed',
            () => typed.isEmpty
                ? _cannot('Type the dice after /roll, such as 2d6+3.')
                : roll(typed.trim()),
          ),
        ],
      ),
    if (to.teams case (:final whyNot, :final open)?)
      Command(
        'teams',
        'Split the call into teams',
        () => whyNot == null ? go(open, '') : _cannot('$whyNot.'),
        isOffered: whyNot == null,
      ),
    if (session.showsStatuses) ...[
      status(
        'online',
        Availability.online,
        'Get notifications as usual',
        'You are online.',
      ),
      status(
        'away',
        Availability.away,
        'Show others that you are away',
        'Others see that you are away.',
      ),
      status(
        'dnd',
        Availability.doNotDisturb,
        'Get no notifications on any device',
        'Nothing disturbs you now, and others see that.',
      ),
      Command.about(
        'status',
        'words',
        'Tell others something in a few words',
        words,
      ),
    ],
    if (to.time case final time?)
      Command.about(
        'time',
        'time',
        'Add a time that everyone reads in their own time zone',
        (typed) => [
          Suggestion(
            '/time $typed',
            nextAt(typed, DateTime.now()) == null
                ? 'Choose a day and a time'
                : 'Add this time',
            () => go(() => time(typed), ''),
          ),
        ],
      ),
    Command('search', 'Search for a message', () => go(to.search, '')),
    Command('threads', 'See the threads you follow', () => go(to.threads, '')),
    Command('streams', 'See who is streaming', () => go(to.streams, '')),
    if (session.hasEventsPage)
      Command('events', 'See what is planned', () {
        session.tournaments.isOnTab = false;
        return go(to.events, '');
      }),
    if (session.hasGameServers)
      Command('servers', 'See the game servers of this group', () {
        session.shelves.tab = GamesTab.servers;
        return go(to.games, '');
      }),
    if (session.showsTournaments)
      Command('tournaments', 'See who plays whom', () {
        session.tournaments.isOnTab = true;
        return go(to.events, '');
      }),
    if (session.gamesPage != null)
      Command(
        'games',
        'See the games of this server',
        () {
          final shelves = session.shelves;
          if (shelves.isThereOn(session.serverId)) {
            shelves.open(session.serverId!, null);
          }
          return go(to.games, '');
        },
        options: (typed) => [
          for (final game in _called(
            typed,
            session.shelves.of(session.serverId)?.games ?? const <ListedGame>[],
            (one) => one.name,
          ))
            Suggestion('/games ${game.name}', 'Open it', () {
              session.shelves.open(session.serverId!, ShelfPlace(game.id));
              return go(to.games, '');
            }),
        ],
      ),
    Command('people', 'See who is on this server', () => go(to.people, '')),
    if (to.decisions case final decisions?)
      Command(
        'decisions',
        'See what was decided here',
        () => go(decisions, ''),
      ),
    if (to.counters case final counters?)
      Command('counters', 'See what is counted here', () => go(counters, '')),
    if (countable.isNotEmpty)
      Command.about(
        'count',
        'name',
        'Count one more',
        (typed) => [
          for (final one in _called(
            typed,
            countable,
            (one) => to.safeText(one.counter.name),
          ))
            Suggestion(
              '/count ${to.safeText(one.counter.name)}',
              '${one.counter.number} now, in ${one.channel.name}',
              () => count(one.counter),
            ),
        ],
      ),
    if (session.servers.length > 1)
      Command.about(
        'server',
        'name',
        'Go to another server',
        (typed) => [
          for (final server in _called(
            typed,
            session.servers.where((one) => one.id != session.serverId),
            (one) => one.name,
          ))
            Suggestion(
              '/server ${server.name}',
              session.hasUnread(server.id) ? 'Something new' : 'Nothing new',
              () => go(
                () => session.selectServer(server.id),
                'This is ${server.name}.',
              ),
            ),
        ],
      ),
    Command(
      'settings',
      'Open the settings of Null9',
      () => go(to.settings, ''),
    ),
    Command('normal', 'Go back to the normal view', () => go(to.normal, '')),
  ];
}
