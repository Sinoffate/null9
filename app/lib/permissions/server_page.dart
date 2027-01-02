import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../celebrations/channel_choice.dart';
import '../move_in/move_in_page.dart';
import '../message_body/message_body.dart' show openInBrowser;
import '../requests/seerr_address.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import 'limits.dart';
import '../streamer_mode/covered.dart';
import 'models.dart';
import 'navigation.dart';
import 'parts.dart';
import 'ranks.dart';
import 'timeouts.dart' show minutesText;

/// How whoever runs a server reads the reports that go only to them. Never taken from the
/// network.
final hostReportsGuide = Uri.https(
  'github.com',
  '/Sinoffate/null9/blob/main/docs/self-hosting.md',
).replace(fragment: 'reports-that-only-you-can-read');

/// The server's name, how much people may send when they share a screen, whether they may
/// record calls, and where those go who are away.
class ServerPage extends StatefulWidget {
  const ServerPage({super.key, required this.session});

  final Session session;

  @override
  State<ServerPage> createState() => _ServerPageState();
}

/// The choice of a limit, or of none, that is not saved yet.
typedef _Choice = (int?,);

class _ServerPageState extends State<ServerPage> {
  late String _savedName = _server.name;
  late final _name = TextEditingController(text: _savedName);
  late String _savedSeerr = _server.seerrAddress ?? '';
  late final _seerr = TextEditingController(text: _savedSeerr);

  // Null for what the person did not touch, so that it follows the server.
  _Choice? _height;
  _Choice? _rate;
  _Choice? _speed;
  bool? _mayRecord;
  bool? _previews;
  bool? _movesAway;
  String? _awayChannelId;
  int? _awayMinutes;
  int? _viewers;
  int? _cameras;
  _Choice? _cameraHeight;
  (String?,)? _temporaryRole;
  (String?,)? _celebrations;
  bool _isBusy = false;

  ServerDetails get _server => widget.session.server!;

  @override
  void didUpdateWidget(ServerPage old) {
    super.didUpdateWidget(old);
    final name = _server.name;
    if (_name.text == _savedName && name != _savedName) _name.text = name;
    _savedName = name;
    final seerr = _server.seerrAddress ?? '';
    if (_seerr.text == _savedSeerr && seerr != _savedSeerr) _seerr.text = seerr;
    _savedSeerr = seerr;
  }

  @override
  void dispose() {
    _name.dispose();
    _seerr.dispose();
    super.dispose();
  }

  Future<void> _save({
    String? name,
    ScreenLimits? limits,
    int? viewers,
    (Away?,)? away,
    bool? mayRecord,
    bool? previews,
    CameraLimits? cameras,
    (String?,)? seerr,
    (String?,)? temporaryRole,
    (String?,)? celebrations,
  }) async {
    final session = widget.session;
    setState(() => _isBusy = true);
    final isDone = await attempt(
      context,
      session,
      () => session.api.permissions.updateServer(
        session.serverId!,
        name: name,
        screenLimits: limits,
        away: away,
        maxViewers: viewers,
        cameraLimits: cameras,
        isRecordingAllowed: mayRecord,
        hasLinkPreviews: previews,
        seerrAddress: seerr,
        temporaryRoleId: temporaryRole,
        celebrationsChannelId: celebrations,
      ),
    );
    if (!mounted) return;
    setState(() {
      _isBusy = false;
      if (isDone) {
        _height = _rate = _speed = null;
        _mayRecord = null;
        _previews = null;
        _movesAway = null;
        _awayChannelId = null;
        _awayMinutes = null;
        _viewers = null;
        _cameras = null;
        _cameraHeight = null;
        _temporaryRole = null;
        _celebrations = null;
        // As the server wrote it.
        if (seerr != null) _seerr.text = _server.seerrAddress ?? '';
      }
    });
  }

  Future<void> _openGuide() async {
    final messenger = ScaffoldMessenger.of(context);
    var isOpen = false;
    try {
      isOpen = await openInBrowser(hostReportsGuide);
    } on Exception {
      // The message below covers it.
    }
    if (!isOpen) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Could not open a browser.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final may = _server.permissions.contains;
    final saved = _server.screenLimits;
    final limits = ScreenLimits(
      maxHeight: (_height ?? (saved.maxHeight,)).$1,
      maxFps: (_rate ?? (saved.maxFps,)).$1,
      maxKbps: (_speed ?? (saved.maxKbps,)).$1,
    );
    final name = _name.text.trim();
    final isRenamed = name != _server.name;
    final isLimited = limits != saved;
    final viewers = _viewers ?? _server.maxViewers;
    final isOther = viewers != _server.maxViewers;
    final savedCameras = widget.session.showsCameras
        ? _server.cameraLimits
        : null;
    final cameras = savedCameras == null
        ? null
        : CameraLimits(
            maxCameras: _cameras ?? savedCameras.maxCameras,
            maxHeight: (_cameraHeight ?? (savedCameras.maxHeight,)).$1,
          );
    final areCamerasChanged = cameras != savedCameras;
    final mayRecord = _mayRecord ?? _server.isRecordingAllowed;
    final isRecordingChanged = mayRecord != _server.isRecordingAllowed;
    final savedPreviews = widget.session.triesNext && may('manage_server')
        ? _server.hasLinkPreviews
        : null;
    final previews = savedPreviews == null ? null : _previews ?? savedPreviews;
    final arePreviewsChanged = previews != savedPreviews;
    final channels = [
      for (final channel in _server.channels)
        if (channel.kind == ChannelKind.voice && channel.temporary == null)
          channel,
    ];
    final savedAway = _server.away;
    final wasDeleted = savedAway != null && savedAway.channelId == null;
    final savedSetting = wasDeleted ? null : savedAway;
    final movesAway = _movesAway ?? savedSetting != null;
    // What was chosen can be deleted meanwhile.
    final awayChannel =
        channels
            .where((c) => c.id == (_awayChannelId ?? savedAway?.channelId))
            .firstOrNull ??
        channels.firstOrNull;
    final away = movesAway && awayChannel != null
        ? Away(
            channelId: awayChannel.id,
            minutes: _awayMinutes ?? savedAway?.minutes ?? 20,
          )
        : null;
    final isAwayChanged = away != savedSetting;
    final hasSeerr =
        widget.session.triesNext && _server.knowsSeerr && may('manage_server');
    final savedRole = _server.temporaryRoleId;
    final temporaryRole = (_temporaryRole ?? (savedRole,)).$1;
    final isRoleChanged = temporaryRole != savedRole;
    final typedSeerr = _seerr.text.trim();
    final seerr = cleanSeerrAddress(typedSeerr);
    final isSeerrWrong = typedSeerr.isNotEmpty && seerr == null;
    final isSeerrChanged = hasSeerr && seerr != _server.seerrAddress;
    final maySave =
        !_isBusy &&
        name.isNotEmpty &&
        !(hasSeerr && isSeerrWrong) &&
        (isRenamed ||
            isSeerrChanged ||
            isRoleChanged ||
            _celebrations != null ||
            isLimited ||
            isOther ||
            isAwayChanged ||
            areCamerasChanged ||
            arePreviewsChanged ||
            isRecordingChanged);
    return Align(
      alignment: Alignment.topLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 20,
          children: [
            if (may('manage_server'))
              LabelledField(
                label: 'Server name',
                controller: _name,
                onChanged: (_) => setState(() {}),
              ),
            if (may('limit_shares')) ...[
              const SectionTitle('Limits for shared screens'),
              const Muted(
                'These spare the connection of the machine that runs this server. '
                'They also apply to screens that are being shared now. Each app '
                'lowers what it sends by itself, so an app that someone changed '
                'could ignore them.',
              ),
              _LimitMenu(
                label: 'Largest picture',
                choices: const [480, 720, 1080, 1440, 2160],
                chosen: limits.maxHeight,
                inWords: (lines) => '${lines}p',
                onChosen: (lines) => setState(() => _height = (lines,)),
              ),
              _LimitMenu(
                label: 'Most frames per second',
                choices: const [15, 30, 60, 120],
                chosen: limits.maxFps,
                inWords: (rate) => '$rate',
                onChosen: (rate) => setState(() => _rate = (rate,)),
              ),
              _LimitMenu(
                label: 'Fastest for each shared screen',
                choices: const [2500, 5000, 10000, 20000, 50000],
                chosen: limits.maxKbps,
                inWords: megabitsText,
                onChosen: (rate) => setState(() => _speed = (rate,)),
              ),
              if (viewers != null) ...[
                _LimitMenu(
                  label:
                      'Most viewers outside the call, for each shared screen',
                  choices: const [0, 5, 10, 25, 50, 99],
                  chosen: viewers,
                  mayBeNone: false,
                  inWords: (count) => count == 0 ? 'Nobody' : '$count',
                  onChosen: (count) => setState(() => _viewers = count),
                ),
                const Muted(
                  'People can watch a shared screen without joining the call. The '
                  'server sends each of them a copy. People in the call can always '
                  'watch, and do not count.',
                ),
              ],
            ],
            if (cameras != null && may('limit_shares')) ...[
              const SectionTitle('Limits for cameras'),
              _LimitMenu(
                label: 'Most cameras in a call',
                choices: const [0, 5, 10, 15, 25],
                chosen: cameras.maxCameras,
                mayBeNone: false,
                inWords: (count) => count == 0 ? 'None' : '$count',
                onChosen: (count) => setState(() => _cameras = count),
              ),
              _LimitMenu(
                label: 'Largest picture of a camera',
                choices: const [360, 720, 1080],
                chosen: cameras.maxHeight,
                inWords: (lines) => '${lines}p',
                onChosen: (lines) => setState(() => _cameraHeight = (lines,)),
              ),
            ],
            if (may('switch_recording')) ...[
              const SectionTitle('Recording'),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Ask people not to record calls'),
                subtitle: const Text(
                  'Null9 then refuses to start a recording. Someone with a changed '
                  'app, or another program, can still record a call without anyone '
                  'seeing it.',
                ),
                value: !mayRecord,
                onChanged: (ask) => setState(() => _mayRecord = !ask),
              ),
            ],
            if (_server.knowsAway && may('set_away_channel')) ...[
              const SectionTitle('Away channel'),
              if (wasDeleted)
                const Text(
                  'This turned off by itself, because the away channel was '
                  'deleted.',
                  style: TextStyle(fontSize: 16),
                ),
              Material(
                type: MaterialType.transparency,
                child: CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: movesAway && awayChannel != null,
                  title: const Text('Move people who are away'),
                  subtitle: Text(
                    awayChannel == null
                        ? 'Make a voice channel for it first'
                        : 'Off on a new server',
                  ),
                  onChanged: awayChannel == null
                      ? null
                      : (value) => setState(() => _movesAway = value),
                ),
              ),
              if (away != null) ...[
                InputDecorator(
                  decoration: const InputDecoration(labelText: 'Voice channel'),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      value: away.channelId,
                      isExpanded: true,
                      isDense: true,
                      items: [
                        for (final channel in channels)
                          DropdownMenuItem(
                            value: channel.id,
                            child: Text(
                              channel.name,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (id) => setState(() => _awayChannelId = id),
                    ),
                  ),
                ),
                InputDecorator(
                  decoration: const InputDecoration(labelText: 'After'),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<int>(
                      value: away.minutes,
                      isExpanded: true,
                      isDense: true,
                      items: [
                        // Another app may have set one that is not offered here.
                        for (final minutes in {
                          5, 10, 15, 20, 30, 45, 60, 120, away.minutes, //
                        }.toList()..sort())
                          DropdownMenuItem(
                            value: minutes,
                            child: Text(minutesText(minutes)),
                          ),
                      ],
                      onChanged: (minutes) =>
                          setState(() => _awayMinutes = minutes),
                    ),
                  ),
                ),
              ],
              Muted(
                "Each person's own app notices that they are away, and asks them "
                'first. The server only sees that they moved. People who share '
                'a screen, or may not join '
                '${awayChannel?.name ?? 'that channel'}, stay where they are. So '
                'does anyone whose device does not say how long nobody used it. '
                'Playing with a game controller does not count as using it. '
                'A phone needs its screen off and notifications turned on.',
              ),
            ],
            if (previews != null) ...[
              const SectionTitle('Links'),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Show previews of links'),
                subtitle: const Text(
                  "The device of whoever sends a link looks at the page. This server never "
                  'does. It keeps the title, a few words and a small picture with the '
                  'message.',
                ),
                value: previews,
                onChanged: (isOn) => setState(() => _previews = isOn),
              ),
            ],
            if (_server.knowsPlaceRoles && may('manage_server')) ...[
              const SectionTitle('Temporary channels'),
              DropdownButtonFormField<String?>(
                key: ValueKey(temporaryRole),
                initialValue: temporaryRole,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Role for whoever makes a temporary channel',
                ),
                items: [
                  const DropdownMenuItem(value: null, child: Text('None')),
                  for (final role in _server.roles)
                    if (role.id == savedRole ||
                        !role.isEveryone &&
                            may('give_roles') &&
                            widget.session.outranks(Subject.role(role.id)))
                      DropdownMenuItem(
                        value: role.id,
                        child: Text(role.name, overflow: TextOverflow.ellipsis),
                      ),
                ],
                onChanged: (id) => setState(() => _temporaryRole = (id,)),
              ),
              const Muted(
                'They hold it only in that channel, until it goes away. Channels that '
                'are there already stay as they are.',
              ),
            ],
            if (widget.session.triesLater &&
                _server.hasCelebrations &&
                may('manage_server')) ...[
              const SectionTitle('Celebrations'),
              CelebrationsChannel(
                session: widget.session,
                picked: _celebrations,
                onPicked: (choice) => setState(() => _celebrations = choice),
              ),
            ],
            if (hasSeerr) ...[
              const SectionTitle('Films and series'),
              Covered(
                what: "Seerr's address",
                child: LabelledField(
                  label: 'Address of your Seerr',
                  controller: _seerr,
                  hint: 'https://requests.example.com',
                  keyboardType: TextInputType.url,
                  onChanged: (_) => setState(() {}),
                ),
              ),
              if (isSeerrWrong)
                const Problem(
                  'It must start with https://, with nothing after the name but a port.',
                ),
              const Muted(
                'Members can then ask for films and series for your Plex server in the app. '
                'Leave this empty if you have no Seerr. Never enter its API key anywhere in '
                'Null9.',
              ),
              const Muted(
                'Only enter the address of a Seerr that you, or someone you trust, controls. '
                'Everyone who signs in there gives it a token that opens their entire Plex '
                'account. Take the address out before you give up the name in it. If you '
                'change it, everyone is asked again.',
              ),
            ],
            FilledButton(
              onPressed: maySave
                  ? () => _save(
                      name: isRenamed ? name : null,
                      limits: isLimited ? limits : null,
                      away: isAwayChanged ? (away,) : null,
                      viewers: isOther ? viewers : null,
                      cameras: areCamerasChanged ? cameras : null,
                      mayRecord: isRecordingChanged ? mayRecord : null,
                      previews: arePreviewsChanged ? previews : null,
                      seerr: isSeerrChanged ? (seerr,) : null,
                      temporaryRole: isRoleChanged ? (temporaryRole,) : null,
                      celebrations: _celebrations,
                    )
                  : null,
              child: const Text('Save'),
            ),
            if (widget.session.mayOpen(const SpacePlace())) ...[
              const SectionTitle('What takes up space'),
              const Muted(
                'How much the files here take, and which large old ones could go.',
              ),
              OutlinedButton(
                onPressed: () =>
                    ServerNavigation.of(context)(const SpacePlace()),
                child: const Text('See what takes up space'),
              ),
            ],
            if (widget.session.triesLater &&
                widget.session.account.knowsMovingIn &&
                (may('make_channels') || may('manage_roles'))) ...[
              const SectionTitle('Move in'),
              const Muted(
                'Copies the channels and roles of a server on Discord or '
                'TeamSpeak. What is here stays.',
              ),
              OutlinedButton(
                onPressed: () =>
                    showMoveIn(context, widget.session, toNewServer: false),
                child: const Text('Move in from Discord or TeamSpeak'),
              ),
            ],
            // Always there, so that it never says whether such a report exists.
            if (widget.session.triesNext &&
                _server.ownerId == widget.session.account.id) ...[
              const SectionTitle('Reports that only the host can read'),
              const Text(
                'Whoever runs this server should look for reports regularly. '
                'The most serious ones, and those about you, go only to them, '
                'and nothing notifies them.',
                style: TextStyle(fontSize: 16),
              ),
              OutlinedButton(
                onPressed: () => unawaited(_openGuide()),
                child: const Text('How to look for them'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _LimitMenu extends StatelessWidget {
  const _LimitMenu({
    required this.label,
    required this.choices,
    required this.chosen,
    required this.inWords,
    required this.onChosen,
    this.mayBeNone = true,
  });

  final String label;
  final List<int> choices;
  final int? chosen;
  final String Function(int value) inWords;
  final ValueChanged<int?> onChosen;

  /// Whether "No limit" is a choice.
  final bool mayBeNone;

  @override
  Widget build(BuildContext context) {
    // Another app may have set one that is not offered here.
    final all = {...choices, ?chosen}.toList()..sort();
    return InputDecorator(
      decoration: InputDecoration(labelText: label),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<int?>(
          value: chosen,
          isExpanded: true,
          isDense: true,
          items: [
            if (mayBeNone)
              const DropdownMenuItem(value: null, child: Text('No limit')),
            for (final value in all)
              DropdownMenuItem(value: value, child: Text(inWords(value))),
          ],
          onChanged: onChosen,
        ),
      ),
    );
  }
}
