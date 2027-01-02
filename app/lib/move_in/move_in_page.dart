import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../keep_light/waiting.dart';
import '../permissions/parts.dart' show Muted, SectionTitle, problemText;
import '../screens/call_places.dart';
import '../screens/parts.dart';
import '../screens/server_dialogs.dart' show InviteMaker;
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'choices.dart';
import 'discord.dart';
import 'plan.dart';
import 'preview.dart';
import 'teamspeak.dart';

/// Copies the channels and roles of a server on Discord or TeamSpeak, to a new server or to
/// the one on screen.
Future<void> showMoveIn(
  BuildContext context,
  Session session, {
  required bool toNewServer,
  Future<MovePlan> Function(String code)? readDiscord,
  TeamSpeakReader Function(TeamSpeakAddress address) readTeamSpeak =
      TeamSpeakReader.new,

  /// Takes the place of the window that is open.
  bool replaces = false,
}) => showCallWindow<void>(
  context,
  Builder(
    builder: (context) {
      final MediaQueryData(:size, :viewInsets) = MediaQuery.of(context);
      final page = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: _MoveIn(
              session: session,
              toNewServer: toNewServer,
              readDiscord: readDiscord ?? DiscordTemplates().read,
              readTeamSpeak: readTeamSpeak,
            ),
          ),
          // Reading a TeamSpeak server takes minutes.
          CallBarBelow(
            isTyping: viewInsets.bottom > 0,
            isLow: size.height < 500,
          ),
        ],
      );
      if (size.width < phoneWidth) {
        return Dialog.fullscreen(
          backgroundColor: context.palette.main,
          child: SafeArea(child: page),
        );
      }
      return Dialog(
        backgroundColor: context.palette.main,
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820, maxHeight: 760),
          child: page,
        ),
      );
    },
  ),
  replaces: replaces,
  // A tap beside it would throw away what was ticked.
  closesBeside: false,
);

class _MoveIn extends StatefulWidget {
  const _MoveIn({
    required this.session,
    required this.toNewServer,
    required this.readDiscord,
    required this.readTeamSpeak,
  });

  final Session session;
  final bool toNewServer;
  final Future<MovePlan> Function(String code) readDiscord;
  final TeamSpeakReader Function(TeamSpeakAddress address) readTeamSpeak;

  @override
  State<_MoveIn> createState() => _MoveInState();
}

class _MoveInState extends State<_MoveIn> {
  MoveSource _source = MoveSource.discord;
  final _link = TextEditingController();
  final _address = TextEditingController();
  final _key = TextEditingController();

  /// Reads a TeamSpeak server now.
  TeamSpeakReader? _reader;
  (int done, int all)? _progress;
  bool _isBusy = false;
  String? _problem;
  MoveChoices? _choices;

  /// Whether the last try may have worked, because no answer came.
  bool _isUnsure = false;

  /// What was made, once it is.
  String? _made;

  /// Where it goes. Someone can look at another server meanwhile on another device.
  late String? _serverId = widget.toNewServer ? null : widget.session.serverId;

  @override
  void dispose() {
    _reader?.close();
    _link.dispose();
    _address.dispose();
    _key.dispose();
    _choices?.dispose();
    super.dispose();
  }

  Future<void> _read() async {
    if (_isBusy) return;
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      final plan = await switch (_source) {
        MoveSource.discord => widget.readDiscord(templateCode(_link.text)),
        MoveSource.teamspeak => _readTeamSpeak(),
      };
      if (!mounted) return;
      _choices = MoveChoices(
        plan,
        server: widget.toNewServer ? null : widget.session.server,
        canBeTogether: widget.session.account.movesInTogether,
      );
    } on MoveException catch (error) {
      _problem = error.message;
    } finally {
      _reader = null;
      _progress = null;
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<MovePlan> _readTeamSpeak() async {
    final reader = widget.readTeamSpeak(TeamSpeakAddress.parse(_address.text));
    _reader = reader;
    final plan = await reader.read(
      _key.text.trim(),
      choose: _chooseServer,
      onProgress: (done, all) {
        if (mounted) setState(() => _progress = (done, all));
      },
    );
    // It has done its work.
    if (mounted) _key.clear();
    return plan;
  }

  Future<TeamSpeakServer> _chooseServer(List<TeamSpeakServer> servers) async {
    final chosen = mounted
        ? await showDialog<TeamSpeakServer>(
            context: context,
            builder: (context) => SimpleDialog(
              title: const Text('Which server?'),
              children: [
                for (final server in servers)
                  SimpleDialogOption(
                    onPressed: () => Navigator.pop(context, server),
                    child: Text(server.name),
                  ),
              ],
            ),
          )
        : null;
    return chosen ?? (throw const MoveException('No server was chosen.'));
  }

  Future<void> _moveIn() async {
    final choices = _choices!;
    final session = widget.session;
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    // Only an error of the request itself says that nothing was made.
    final Future<void> Function() show;
    try {
      if (_serverId case final serverId?) {
        await session.api.moveIn(serverId, choices.toJson());
        show = () async {
          if (session.serverId == serverId) await session.reload();
        };
      } else {
        final made = await session.api.createServer(
          choices.plan.name,
          moveIn: choices.toJson(),
        );
        _serverId = made.id;
        show = () => session.openMade(made);
      }
    } on ApiException catch (error) {
      _isUnsure = switch (error.problem) {
        ApiProblem.offline || ApiProblem.notNull9 => true,
        _ => false,
      };
      _problem = _isUnsure
          ? 'The connection broke. Everything was made, or nothing. Look '
                'whether it is there before you try again.'
          : 'Nothing was made. ${problemText(session, error)}';
      if (mounted) setState(() => _isBusy = false);
      return;
    }
    _made = choices.inWords;
    if (mounted) setState(() => _isBusy = false);
    // It tries again by itself until it is loaded.
    await show();
  }

  Future<void> _look() async {
    setState(() => _isBusy = true);
    try {
      final session = widget.session;
      await (widget.toNewServer ? session.findNewServer() : session.reload());
      if (mounted) Navigator.pop(context);
    } on ApiException catch (error) {
      _problem = error.message;
    }
    if (mounted) setState(() => _isBusy = false);
  }

  void _back() => setState(() {
    _choices?.dispose();
    _choices = null;
    _problem = null;
    _isUnsure = false;
  });

  @override
  Widget build(BuildContext context) => Material(
    type: MaterialType.transparency,
    child: Padding(
      padding: const EdgeInsets.all(20),
      child: switch ((_made, _choices)) {
        (final made?, _) => ListenableBuilder(
          listenable: widget.session,
          builder: (context, _) => _after(made),
        ),
        (_, final choices?) => ListenableBuilder(
          listenable: choices,
          builder: (context, _) => _preview(choices),
        ),
        _ => _start(),
      },
    ),
  );

  Widget _page({
    required String title,
    required Widget body,
    required List<Widget> buttons,
    String? besideButtons,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      PageHeading(title, key: ValueKey(title), size: 26, takesFocus: true),
      const SizedBox(height: 12),
      Expanded(child: body),
      if (_problem case final problem?) ...[
        const SizedBox(height: 12),
        Note(text: problem, isError: true),
      ],
      const SizedBox(height: 12),
      OverflowBar(
        alignment: besideButtons == null
            ? MainAxisAlignment.end
            : MainAxisAlignment.spaceBetween,
        spacing: 10,
        overflowSpacing: 10,
        children: [
          if (besideButtons != null) Text(besideButtons),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 10,
            runSpacing: 10,
            children: buttons,
          ),
        ],
      ),
    ],
  );

  Widget _start() {
    final progress = _progress;
    return _page(
      title: 'Move in from another app',
      body: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 16,
          children: [
            const Muted(
              'Null9 copies the channels, their order and topics, and the '
              'roles with what they may do. You see everything before anything '
              'is made.',
              size: 16,
            ),
            RadioGroup<MoveSource>(
              groupValue: _source,
              onChanged: (source) => setState(() {
                if (_isBusy || source == null) return;
                _source = source;
                _problem = null;
              }),
              child: Column(
                children: [
                  for (final (source, title, text) in const [
                    (
                      MoveSource.discord,
                      'Discord',
                      'With a link that Discord makes',
                    ),
                    (
                      MoveSource.teamspeak,
                      'TeamSpeak',
                      'With the address of the server and a key',
                    ),
                  ])
                    RadioListTile(
                      contentPadding: EdgeInsets.zero,
                      value: source,
                      enabled: !_isBusy,
                      title: Text(title),
                      subtitle: Text(text),
                    ),
                ],
              ),
            ),
            ...switch (_source) {
              MoveSource.discord => [
                const Text(
                  'In Discord, open Server Settings, then Server Template. You '
                  'need the right to manage that server. Press Generate '
                  'Template and copy the link.',
                ),
                LabelledField(
                  label: 'Link of the template',
                  hint: 'https://discord.new/an-example',
                  controller: _link,
                  isEnabled: !_isBusy,
                  onSubmitted: _read,
                ),
                const Muted(
                  'The template has channels, roles and permissions. It has no '
                  'people and no messages. Discord sees that this device asks '
                  'for it.',
                ),
              ],
              MoveSource.teamspeak => [
                LabelledField(
                  label: 'Address of the TeamSpeak server',
                  hint: '192.168.1.20',
                  controller: _address,
                  isSecret: StreamerScope.hidesDetails(context),
                  isEnabled: !_isBusy,
                ),
                LabelledField(
                  label: 'Key for its web query',
                  controller: _key,
                  isSecret: true,
                  isEnabled: !_isBusy,
                  onSubmitted: _read,
                ),
                const Muted(
                  'Whoever runs the TeamSpeak server turns on its web query and '
                  'makes the key there, with this command. The key runs out '
                  'after a day:',
                ),
                const SelectableText(
                  TeamSpeakReader.keyCommand,
                  style: TextStyle(fontFamily: Palette.codeFont),
                ),
                const Muted(
                  'It stays on this device, is never sent to a Null9 server, '
                  'and is gone once the preview is here.',
                ),
              ],
            },
            if (_isBusy) ...[
              WaitingBar(
                value: progress == null ? null : progress.$1 / progress.$2,
                semanticsLabel: 'Reading the old server',
              ),
              if (progress != null)
                Muted(
                  'Reading, ${progress.$1} of ${progress.$2}. TeamSpeak blocks '
                  'fast questions, so this takes about a second for each.',
                ),
            ],
          ],
        ),
      ),
      buttons: [
        OutlinedButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _isBusy ? null : _read,
          child: const Text('Show me what comes over'),
        ),
      ],
    );
  }

  Widget _preview(MoveChoices choices) {
    final isOwner =
        widget.toNewServer ||
        choices.server!.ownerId == widget.session.account.id;
    return _page(
      title: '${choices.plan.name} moves in',
      body: MovePreview(choices: choices, isOwner: isOwner),
      besideButtons: choices.inWords,
      buttons: [
        OutlinedButton(
          onPressed: _isBusy ? null : _back,
          child: const Text('Back'),
        ),
        if (_isUnsure) ...[
          OutlinedButton(
            onPressed: _isBusy ? null : _moveIn,
            child: const Text('Try again'),
          ),
          FilledButton(
            onPressed: _isBusy ? null : _look,
            child: Text(
              widget.toNewServer ? 'Look at the servers' : 'Look at the server',
            ),
          ),
        ] else
          FilledButton(
            onPressed: _isBusy || choices.problems.isNotEmpty ? null : _moveIn,
            child: const Text('Move in'),
          ),
      ],
    );
  }

  Widget _after(String made) {
    final session = widget.session;
    final mayInvite =
        session.serverId == _serverId &&
        (session.server?.permissions.contains('create_invites') ?? false);
    return _page(
      title: 'You have moved in',
      body: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 16,
          children: [
            Text(
              '$made came over. Nobody has the '
              'roles yet.',
            ),
            if (mayInvite) ...[
              const SectionTitle('Now bring the people'),
              const Muted(
                'Make an invite that gives a role, and post it in the old place.',
              ),
              InviteMaker(session: session),
            ],
          ],
        ),
      ),
      buttons: [
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Open the server'),
        ),
      ],
    );
  }
}
