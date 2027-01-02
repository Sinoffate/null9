import 'dart:async';

import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../permissions/ranks.dart';
import '../profiles/person_picture.dart';
import '../screens/menu_parts.dart';
import '../screens/message_tile.dart' show timeOf;
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'channel_tasks.dart';
import 'task.dart';
import 'task_fields.dart';
import 'task_windows.dart';
import 'task_words.dart';

const taskIcon = Icons.check_box_outlined;

/// Shows the tasks of a channel, or one of them.
typedef ShowTasks = void Function(Channel channel, {String? taskId});

/// Lets everything below it open the list of tasks.
class TasksScope extends InheritedWidget {
  const TasksScope({super.key, required this.show, required super.child});

  final ShowTasks show;

  static ShowTasks? of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<TasksScope>()?.show;

  @override
  bool updateShouldNotify(TasksScope old) => false;
}

/// Makes a task in [channel] and says so, with a way to look at it.
Future<void> makeTaskIn(
  BuildContext context,
  Session session,
  Channel channel, {
  Message? message,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final show = TasksScope.of(context);
  final made = await makeTask(context, session, channel, message: message);
  if (made == null) return;
  messenger
    ..clearSnackBars()
    ..showSnackBar(
      SnackBar(
        content: const Text('Task made'),
        action: show == null
            ? null
            : SnackBarAction(
                label: 'Show',
                onPressed: () => show(channel, taskId: made.id),
              ),
        persist: false,
      ),
    );
}

/// Whether this person may make and change tasks in [channel].
bool mayChangeTasks(Channel channel) => channel.may('send_messages');

/// Whether this person may delete tasks in [channel].
bool mayDeleteTasks(Channel channel) => channel.may('manage_messages');

/// What can be done to a task, with a line that says what went wrong.
class TaskDoing {
  TaskDoing(BuildContext context, this.session, {required this.onOpenMessage})
    : _messenger = ScaffoldMessenger.of(context);

  final Session session;
  final void Function(Message message) onOpenMessage;
  final ScaffoldMessengerState _messenger;

  /// Null when it did not work out.
  Future<Task?> change(
    Task task, {
    (String?,)? assignedTo,
    (DateTime?,)? due,
    bool? isDone,
  }) async {
    try {
      return await session.tasks.change(
        task,
        assignedTo: assignedTo,
        due: due,
        isDone: isDone,
      );
    } on TaskChanged catch (error) {
      _tell(
        '${error.byName ?? 'Someone'} just changed this task, so yours was not '
        'saved.',
      );
    } on ApiException catch (error) {
      _tell(taskProblem(error));
    }
    return null;
  }

  Future<void> showInChat(String messageId) async {
    try {
      onOpenMessage(await session.api.message(messageId));
    } on ApiException catch (error) {
      _tell(error.message);
    }
  }

  void _tell(String text) => _messenger
    ..clearSnackBars()
    ..showSnackBar(SnackBar(content: Text(text)));
}

/// The tasks of a channel: the open ones, those that are done, or one of them.
class TasksView extends StatefulWidget {
  const TasksView({
    super.key,
    required this.session,
    required this.channel,
    required this.taskId,
    required this.onTask,
    required this.onOpenMessage,
  });

  final Session session;
  final Channel channel;

  /// The one task on screen. Null for the list.
  final String? taskId;

  /// Goes to a task, or back to the list.
  final ValueChanged<String?> onTask;

  /// Leads to the message that a task was made from.
  final void Function(Message message) onOpenMessage;

  @override
  State<TasksView> createState() => _TasksViewState();
}

class _TasksViewState extends State<TasksView> {
  bool _showsDone = false;

  @override
  void initState() {
    super.initState();
    widget.session.tasks.show(widget.channel.id);
  }

  @override
  void dispose() {
    widget.session.tasks.hide(widget.channel.id);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final doing = TaskDoing(
      context,
      widget.session,
      onOpenMessage: widget.onOpenMessage,
    );
    if (widget.taskId case final id?) {
      return _OneTask(
        key: ValueKey(id),
        doing: doing,
        channel: widget.channel,
        taskId: id,
        onBack: () => widget.onTask(null),
      );
    }
    return _showsDone
        ? _DoneList(
            doing: doing,
            channel: widget.channel,
            onOpen: (task) => widget.onTask(task.id),
            onBack: () => setState(() => _showsDone = false),
          )
        : _OpenList(
            doing: doing,
            channel: widget.channel,
            onOpen: (task) => widget.onTask(task.id),
            onDone: () => setState(() => _showsDone = true),
          );
  }
}

EdgeInsets _inset(BuildContext context) => EdgeInsets.fromLTRB(
  context.palette.threadInset,
  10,
  context.palette.threadInset,
  16,
);

/// The way back to the list, with what is on screen now.
class _Back extends StatelessWidget {
  const _Back(this.title, {required this.onBack});

  final String title;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      IconButton(
        tooltip: 'Back to the open tasks',
        icon: const Icon(Icons.chevron_left),
        onPressed: onBack,
      ),
      Expanded(
        child: Semantics(
          header: true,
          child: Text(
            title,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
        ),
      ),
    ],
  );
}

/// What every list of open tasks does: a tick can be undone for a while, and what is new
/// for this person counts as seen.
mixin TaskListing<T extends StatefulWidget> on State<T> {
  /// How long a task that was ticked off stays, with the way to undo it.
  static const _undoFor = Duration(seconds: 8);

  /// Those ticked off here a moment ago.
  final Map<String, Task> _ticked = {};
  final Map<String, Timer> _leaving = {};

  /// New for this person when the list opened, or since. They stay marked until it closes.
  final Set<String> _fresh = {};
  final Map<String, FocusNode> _focus = {};
  late final AppLifecycleListener _lifecycle;

  TaskDoing get doing;

  /// What the list shows now, in its order.
  List<Task> get shownTasks;

  Session get _session => doing.session;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onStateChange: (_) => setState(() {}));
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    for (final timer in _leaving.values) {
      timer.cancel();
    }
    for (final node in _focus.values) {
      node.dispose();
    }
    super.dispose();
  }

  /// Someone who looks at another app has not seen anything.
  bool get _isLooking => switch (WidgetsBinding.instance.lifecycleState) {
    null || AppLifecycleState.resumed => true,
    _ => false,
  };

  /// [open] and those that were just ticked off, the oldest first.
  List<Task> withTicked(List<Task> open) =>
      {..._ticked, for (final task in open) task.id: task}.values.toList()
        ..sort((a, b) => a.madeAt.compareTo(b.madeAt));

  Future<void> _tick(Task task) async {
    final done = await doing.change(task, isDone: true);
    if (done == null || !mounted) return;
    setState(() => _ticked[done.id] = done);
    _leaving[done.id]?.cancel();
    _leaving[done.id] = Timer(_undoFor, () => _drop(done.id));
  }

  void _drop(String id) {
    _leaving.remove(id)?.cancel();
    if (!mounted) return;
    if (_focus[id]?.hasFocus ?? false) {
      final shown = shownTasks;
      final at = shown.indexWhere((task) => task.id == id);
      final next =
          shown.elementAtOrNull(at + 1) ?? (at > 0 ? shown[at - 1] : null);
      _focus[next?.id]?.requestFocus();
    }
    setState(() => _ticked.remove(id));
  }

  Future<void> _undo(Task task) async {
    final open = await doing.change(task, isDone: false);
    if (open != null) _drop(task.id);
  }

  /// To call with what is on screen, whenever it is built.
  void onShown(List<Task> shown) {
    final gone = _focus.keys.toSet().difference({
      for (final task in shown) task.id,
    });
    for (final id in gone) {
      final node = _focus.remove(id)!;
      WidgetsBinding.instance.addPostFrameCallback((_) => node.dispose());
    }
    final news = [
      for (final task in shown)
        if (task.isNew) task,
    ];
    if (news.isEmpty || !_isLooking) return;
    _fresh.addAll(news.map((task) => task.id));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) news.forEach(_session.tasks.see);
    });
  }

  /// One of the tasks, with the way to undo a tick below it. With [isOwn] it goes without
  /// saying whose it is.
  List<Widget> rowOf(
    Task task,
    Channel channel, {
    required ({int at, int of}) place,
    required VoidCallback onOpen,
    bool isOwn = false,
  }) => [
    TaskRow(
      key: ValueKey(task.id),
      session: _session,
      task: task,
      isNew: task.isNew || _fresh.contains(task.id),
      isOwn: isOwn,
      place: place,
      focusNode: _focus.putIfAbsent(task.id, FocusNode.new),
      onOpen: onOpen,
      onTick: !mayChangeTasks(channel)
          ? null
          : () => unawaited(task.isDone ? _undo(task) : _tick(task)),
      menu: taskMenu(context, doing, channel, task),
    ),
    if (_ticked.containsKey(task.id) && task.isDone)
      TaskDoneBar(onUndo: () => unawaited(_undo(task))),
  ];
}

class _OpenList extends StatefulWidget {
  const _OpenList({
    required this.doing,
    required this.channel,
    required this.onOpen,
    required this.onDone,
  });

  final TaskDoing doing;
  final Channel channel;
  final ValueChanged<Task> onOpen;
  final VoidCallback onDone;

  @override
  State<_OpenList> createState() => _OpenListState();
}

class _OpenListState extends State<_OpenList> with TaskListing<_OpenList> {
  bool _onlyMine = false;

  @override
  TaskDoing get doing => widget.doing;
  bool get _mayChange => mayChangeTasks(widget.channel);

  @override
  void initState() {
    super.initState();
    _session.tasks.listed = widget.channel.id;
  }

  @override
  void dispose() {
    if (_session.tasks.listed == widget.channel.id) {
      _session.tasks.listed = null;
    }
    super.dispose();
  }

  @override
  List<Task> get shownTasks {
    final tasks = _session.tasks.of(widget.channel.id);
    if (tasks == null) return const [];
    final shown = withTicked(tasks.open);
    if (!_onlyMine) return shown;
    final ownId = _session.account.id;
    return [
      for (final task in shown)
        if (task.assignedTo == ownId) task,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final store = _session.tasks;
    final tasks = store.of(widget.channel.id);
    final hasFailed = store.hasFailed(widget.channel.id);
    if (tasks == null) {
      return hasFailed
          ? NoTasks(
              icon: Icons.warning_amber_rounded,
              title: 'The tasks could not be loaded',
              text: 'Check your connection.',
              action: OutlinedButton(
                onPressed: () => unawaited(store.load(widget.channel.id)),
                child: const Text('Try again'),
              ),
            )
          : const Center(child: Text('Loading tasks…'));
    }
    final ownId = _session.account.id;
    final mine = tasks.open.where((task) => task.assignedTo == ownId).length;
    final shown = shownTasks;
    onShown(shown);
    final muted = context.palette.muted;
    return ListView(
      padding: _inset(context),
      children: [
        if (_mayChange)
          OutlinedButton(
            style: OutlinedButton.styleFrom(
              alignment: AlignmentDirectional.centerStart,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              minimumSize: const Size(48, 44),
              textStyle: TextStyle(
                fontFamily: context.palette.font,
                fontSize: 16,
              ),
              foregroundColor: muted,
            ),
            onPressed: () =>
                unawaited(makeTask(context, _session, widget.channel)),
            child: const Row(
              spacing: 10,
              children: [Icon(Icons.add, size: 20), Text('Add a task')],
            ),
          )
        else
          Row(
            spacing: 10,
            children: [
              Icon(Icons.lock_outline, size: 18, color: muted),
              Expanded(
                child: Text(
                  'Only people who may write here can change tasks.',
                  style: TextStyle(fontSize: 15, color: muted),
                ),
              ),
            ],
          ),
        const SizedBox(height: 10),
        if (tasks.open.isNotEmpty || shown.isNotEmpty || _onlyMine)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              PickChip(
                text: 'All, ${tasks.open.length}',
                isOn: !_onlyMine,
                onPressed: () => setState(() => _onlyMine = false),
              ),
              PickChip(
                text: 'Yours, $mine',
                isOn: _onlyMine,
                onPressed: () => setState(() => _onlyMine = true),
              ),
            ],
          ),
        const SizedBox(height: 8),
        if (shown.isEmpty)
          NoTasks(
            icon: taskIcon,
            title: _onlyMine ? 'Nothing for you' : 'Nothing to do',
            text: _onlyMine
                ? 'You have no task here.'
                : tasks.hasDone
                ? 'Everything here is done.'
                : 'No task was made here yet.',
          ),
        for (final (at, task) in shown.indexed)
          ...rowOf(
            task,
            widget.channel,
            place: (at: at + 1, of: shown.length),
            onOpen: () => widget.onOpen(task),
          ),
        if (tasks.hasDone) ...[
          const Divider(height: 24),
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 6),
            shape: RoundedRectangleBorder(
              borderRadius: context.palette.corners,
            ),
            leading: const Icon(Icons.check, size: 20),
            title: const Text('Done'),
            trailing: const Icon(Icons.chevron_right, size: 20),
            onTap: widget.onDone,
          ),
        ],
      ],
    );
  }
}

/// Says that a task was ticked off, for as long as that can be undone here.
class TaskDoneBar extends StatelessWidget {
  const TaskDoneBar({super.key, required this.onUndo});

  final VoidCallback onUndo;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    liveRegion: true,
    label: 'Done, undo available',
    child: Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.only(left: 14, right: 4),
      decoration: BoxDecoration(
        color: context.palette.panel,
        borderRadius: context.palette.corners,
      ),
      child: Row(
        spacing: 10,
        children: [
          const Icon(Icons.check, size: 18),
          const Expanded(child: ExcludeSemantics(child: Text('Done'))),
          TextButton(onPressed: onUndo, child: const Text('Undo')),
        ],
      ),
    ),
  );
}

/// The menu of one task.
List<Widget> taskMenu(
  BuildContext context,
  TaskDoing doing,
  Channel channel,
  Task task,
) {
  final ownId = doing.session.account.id;
  final mayChange = mayChangeTasks(channel);
  final isMine = task.assignedTo == ownId;
  return [
    if (mayChange && !task.isDone) ...[
      MenuRow(
        icon: Icons.edit_outlined,
        text: 'Change it',
        onPressed: () => unawaited(changeTitle(context, doing.session, task)),
      ),
      if (!isMine)
        MenuRow(
          icon: Icons.person_add_alt_outlined,
          text: 'Take it',
          onPressed: () => unawaited(doing.change(task, assignedTo: (ownId,))),
        ),
    ],
    if (isMine && !task.isDone)
      MenuRow(
        icon: Icons.undo,
        text: 'Hand it back',
        onPressed: () => unawaited(doing.change(task, assignedTo: (null,))),
      ),
    if (task.messageId case final id?)
      MenuRow(
        icon: Icons.chat_bubble_outline,
        text: 'Show in chat',
        onPressed: () => unawaited(doing.showInChat(id)),
      ),
  ];
}

/// One task in a list.
class TaskRow extends StatelessWidget {
  const TaskRow({
    super.key,
    required this.session,
    required this.task,
    this.isNew = false,
    this.isOwn = false,
    required this.place,
    this.focusNode,
    required this.onOpen,
    required this.onTick,
    required this.menu,
  });

  final Session session;
  final Task task;
  final bool isNew;

  /// Whether the list has only the person's own tasks, so that no row has to say so.
  final bool isOwn;

  /// For a screen reader, which can't see how long the list is.
  final ({int at, int of}) place;
  final FocusNode? focusNode;
  final VoidCallback onOpen;

  /// Null when this person may not.
  final VoidCallback? onTick;
  final List<Widget> menu;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final now = DateTime.now();
    final ownId = session.account.id;
    final small = TextStyle(fontSize: 14, color: palette.muted);
    final person = task.assignedTo;
    final name = task.assignedToName ?? '';
    final day = switch (task.doneAt) {
      final at? => doneText(at, now),
      null when task.due != null => dueText(task.due!, now),
      null => isOwn ? 'No day' : null,
    };
    final title = titleOf(context, task);
    final tick = onTick;
    final said = [
      title,
      if (isNew) 'new for you',
      if (!isOwn)
        person == null
            ? 'nobody has it'
            : 'for ${nameOrYou(person, name, ownId)}',
      if (day != null) '${day[0].toLowerCase()}${day.substring(1)}',
      if (!task.isDone) 'not done',
      '${place.at} of ${place.of}',
    ].join(', ');
    final about = [
      if (isNew)
        Text(
          'New for you',
          style: small.copyWith(
            color: palette.warning,
            fontWeight: FontWeight.bold,
          ),
        ),
      if (isOwn)
        ...const <Widget>[]
      else if (person == null)
        Text('Nobody has it', style: small)
      else
        Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 6,
          children: [
            PersonPicture(id: person, name: name, size: 20, takesFocus: false),
            Flexible(
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: small.copyWith(
                  color: palette.roleOnMain(
                    session.colourRoleOf(person)?.color,
                  ),
                ),
              ),
            ),
          ],
        ),
      if (day != null) Text(day, style: small),
    ];
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.space): ?tick},
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TaskTick(isDone: task.isDone, onPressed: tick),
          Expanded(
            child: Semantics(
              container: true,
              label: said,
              button: true,
              excludeSemantics: true,
              onTap: onOpen,
              customSemanticsActions: {
                CustomSemanticsAction(
                  label: task.isDone ? 'Open it again' : 'Tick it off',
                ): ?tick,
              },
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  focusNode: focusNode,
                  borderRadius: palette.corners,
                  onTap: onOpen,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(4, 9, 4, 9),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 4,
                      children: [
                        _Title(task: task),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            for (final (at, part) in about.indexed) ...[
                              if (at > 0) Text('·', style: small),
                              part,
                            ],
                            if (task.messageId != null)
                              Icon(
                                Icons.chat_bubble_outline,
                                size: 14,
                                color: palette.muted,
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (menu.isNotEmpty)
            MenuAnchor(
              menuChildren: menu,
              builder: (context, menu, _) => IconButton(
                tooltip: 'Options of this task',
                color: palette.muted,
                icon: const Icon(Icons.more_horiz),
                onPressed: () => menu.isOpen ? menu.close() : menu.open(),
              ),
            ),
        ],
      ),
    );
  }
}

class _Title extends StatelessWidget {
  const _Title({required this.task, this.size = 16});

  final Task task;
  final double size;

  @override
  Widget build(BuildContext context) {
    final isGone = titleGone(task) != null;
    final muted = context.palette.muted;
    return Text(
      titleOf(context, task),
      style: TextStyle(
        fontSize: size,
        color: isGone || task.isDone ? muted : null,
        fontWeight: isGone || task.isDone ? null : FontWeight.bold,
        fontStyle: isGone ? FontStyle.italic : null,
        decoration: task.isDone ? TextDecoration.lineThrough : null,
      ),
    );
  }
}

/// The box to tick a task off. The keyboard has the space bar on the task for that.
class TaskTick extends StatelessWidget {
  const TaskTick({
    super.key,
    required this.isDone,
    required this.onPressed,
    this.takesFocus = false,
  });

  final bool isDone;
  final VoidCallback? onPressed;
  final bool takesFocus;

  @override
  Widget build(BuildContext context) {
    final box = Checkbox(
      value: isDone,
      semanticLabel: 'Done',
      onChanged: onPressed == null ? null : (_) => onPressed!(),
    );
    // The task itself says whether it is done, and offers to change that.
    return takesFocus ? box : ExcludeFocus(child: ExcludeSemantics(child: box));
  }
}

/// Something to say where a list would be.
class NoTasks extends StatelessWidget {
  const NoTasks({
    super.key,
    required this.icon,
    required this.title,
    required this.text,
    this.action,
  });

  final IconData icon;
  final String title;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: [
          Icon(icon, size: 28),
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          Text(
            text,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 15, color: context.palette.muted),
          ),
          ?action,
        ],
      ),
    ),
  );
}

class _DoneList extends StatefulWidget {
  const _DoneList({
    required this.doing,
    required this.channel,
    required this.onOpen,
    required this.onBack,
  });

  final TaskDoing doing;
  final Channel channel;
  final ValueChanged<Task> onOpen;
  final VoidCallback onBack;

  @override
  State<_DoneList> createState() => _DoneListState();
}

class _DoneListState extends State<_DoneList> {
  List<Task>? _tasks;
  bool _hasMore = false;
  bool _isLoading = false;
  bool _isStale = false;
  ApiException? _problem;
  late final StreamSubscription<ChangedTask?> _changes;

  @override
  void initState() {
    super.initState();
    _changes = widget.doing.session.tasks.changes.listen(_onChange);
    unawaited(_load());
  }

  @override
  void dispose() {
    unawaited(_changes.cancel());
    super.dispose();
  }

  void _onChange(ChangedTask? change) {
    if (change != null && change.channelId != widget.channel.id) return;
    if (_isLoading) {
      _isStale = true;
    } else {
      unawaited(_load());
    }
  }

  /// Loads the newest, and shows older ones again only when someone asks. With [isMore],
  /// adds what comes after those on screen.
  Future<void> _load({bool isMore = false}) async {
    setState(() {
      _isLoading = true;
      _problem = null;
    });
    final before = isMore ? _tasks?.lastOrNull?.doneSeq : null;
    try {
      final page = await widget.doing.session.tasks.done(
        widget.channel.id,
        before: before,
      );
      if (!mounted) return;
      _tasks = [if (before != null) ...?_tasks, ...page.tasks];
      _hasMore = page.hasMore;
    } on ApiException catch (error) {
      if (!mounted) return;
      _problem = error;
    }
    setState(() => _isLoading = false);
    if (_isStale) {
      _isStale = false;
      unawaited(_load());
    }
  }

  @override
  Widget build(BuildContext context) {
    final tasks = _tasks;
    final doing = widget.doing;
    return ListView(
      padding: _inset(context),
      children: [
        _Back('Done', onBack: widget.onBack),
        if (tasks == null && _problem == null)
          const Center(child: Text('Loading tasks…')),
        if (tasks != null && tasks.isEmpty)
          const NoTasks(
            icon: taskIcon,
            title: 'Nothing is done yet',
            text: 'What you tick off comes here.',
          ),
        for (final (at, task) in (tasks ?? const <Task>[]).indexed)
          TaskRow(
            key: ValueKey(task.id),
            session: doing.session,
            task: task,
            place: (at: at + 1, of: tasks!.length),
            onOpen: () => widget.onOpen(task),
            onTick: mayChangeTasks(widget.channel)
                ? () => unawaited(doing.change(task, isDone: false))
                : null,
            menu: taskMenu(context, doing, widget.channel, task),
          ),
        if (_problem != null)
          Note(
            text: 'The tasks could not be loaded',
            action: OutlinedButton(
              onPressed: () => unawaited(_load(isMore: tasks != null)),
              child: const Text('Try again'),
            ),
          )
        else if (_hasMore)
          Center(
            child: TextButton(
              onPressed: _isLoading
                  ? null
                  : () => unawaited(_load(isMore: true)),
              child: const Text('Show more'),
            ),
          ),
      ],
    );
  }
}

/// One task, with what happened to it.
class _OneTask extends StatefulWidget {
  const _OneTask({
    super.key,
    required this.doing,
    required this.channel,
    required this.taskId,
    required this.onBack,
  });

  final TaskDoing doing;
  final Channel channel;
  final String taskId;
  final VoidCallback onBack;

  @override
  State<_OneTask> createState() => _OneTaskState();
}

class _OneTaskState extends State<_OneTask> {
  TaskHistory? _shown;

  /// The message it was made from.
  Message? _message;
  ApiException? _problem;
  bool _isLoading = false;
  bool _isStale = false;
  late final StreamSubscription<ChangedTask?> _changes;

  Session get _session => widget.doing.session;

  @override
  void initState() {
    super.initState();
    _changes = _session.tasks.changes.listen((change) {
      if (change != null && change.taskId != widget.taskId) return;
      if (_isLoading) {
        _isStale = true;
      } else {
        unawaited(_load());
      }
    });
    unawaited(_load());
  }

  @override
  void dispose() {
    unawaited(_changes.cancel());
    super.dispose();
  }

  Future<void> _load() async {
    _isLoading = true;
    do {
      _isStale = false;
      try {
        final shown = await _session.tasks.history(widget.taskId);
        if (!mounted) return;
        setState(() {
          _shown = shown;
          _problem = null;
          if (shown.task.messageId == null) _message = null;
        });
        unawaited(_session.tasks.see(shown.task));
        if (shown.task.messageId case final id? when _message == null) {
          final message = await _session.api.message(id);
          if (!mounted) return;
          setState(() => _message = message);
        }
      } on ApiException catch (error) {
        if (!mounted) return;
        setState(() {
          // Someone who may no longer see it must not keep it on screen.
          if (!error.isPassing) _shown = _message = null;
          _problem = error;
        });
      }
    } while (_isStale);
    _isLoading = false;
  }

  @override
  Widget build(BuildContext context) => ListView(
    padding: _inset(context),
    children: [
      _Back('Task', onBack: widget.onBack),
      if (_shown case final shown?)
        ..._parts(context, shown)
      else if (_problem case final problem?)
        Note(
          text: taskProblem(problem),
          action: problem.isPassing
              ? OutlinedButton(
                  onPressed: () => unawaited(_load()),
                  child: const Text('Try again'),
                )
              : null,
        )
      else
        const Center(child: Text('Loading the task…')),
    ],
  );

  Future<void> _delete(Task task) async {
    final onBack = widget.onBack;
    if (await deleteTask(context, _session, task)) onBack();
  }

  List<Widget> _parts(BuildContext context, TaskHistory shown) {
    final (:task, :history) = shown;
    final doing = widget.doing;
    final mayWrite = mayChangeTasks(widget.channel);
    final mayChange = mayWrite && !task.isDone;
    final mayDelete = mayDeleteTasks(widget.channel);
    final isMine = task.assignedTo == _session.account.id;
    final small = OutlinedButton.styleFrom(
      minimumSize: const Size(48, 40),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      textStyle: TextStyle(
        fontFamily: context.palette.font,
        fontSize: 15,
        fontWeight: FontWeight.bold,
      ),
    );
    return [
      Row(
        children: [
          TaskTick(
            isDone: task.isDone,
            takesFocus: true,
            onPressed: mayWrite
                ? () => unawaited(doing.change(task, isDone: !task.isDone))
                : null,
          ),
          const SizedBox(width: 4),
          Expanded(child: _Title(task: task, size: 18)),
          if (mayChange)
            IconButton(
              tooltip: 'Change the text',
              color: context.palette.muted,
              iconSize: 18,
              icon: const Icon(Icons.edit_outlined),
              onPressed: () => unawaited(changeTitle(context, _session, task)),
            ),
        ],
      ),
      const SizedBox(height: 10),
      Row(
        spacing: 10,
        children: [
          Expanded(
            child: PersonField(
              session: _session,
              channel: widget.channel,
              caption: 'Who',
              person: switch (task.assignedTo) {
                final id? => (id: id, name: task.assignedToName ?? ''),
                null => null,
              },
              onChosen: !mayChange
                  ? null
                  : (person) {
                      if (person?.id == task.assignedTo) return;
                      unawaited(doing.change(task, assignedTo: (person?.id,)));
                    },
            ),
          ),
          Expanded(
            child: DayField(
              day: task.due,
              onChosen: !mayChange
                  ? null
                  : (day) {
                      if (day == task.due) return;
                      unawaited(doing.change(task, due: (day,)));
                    },
            ),
          ),
        ],
      ),
      if (_message case final message?)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: TaskSource(session: _session, message: message),
        ),
      if (task.messageId != null || isMine && !task.isDone || mayDelete)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              if (task.messageId case final id?)
                OutlinedButton.icon(
                  style: small,
                  onPressed: () => unawaited(doing.showInChat(id)),
                  icon: const Icon(Icons.chat_bubble_outline, size: 18),
                  label: const Text('Show in chat'),
                ),
              if (isMine && !task.isDone)
                OutlinedButton.icon(
                  style: small,
                  onPressed: () =>
                      unawaited(doing.change(task, assignedTo: (null,))),
                  icon: const Icon(Icons.undo, size: 18),
                  label: const Text('Hand it back'),
                ),
              if (mayDelete)
                OutlinedButton.icon(
                  style: small,
                  onPressed: () => unawaited(_delete(task)),
                  icon: const Icon(Icons.delete_outline, size: 18),
                  label: const Text('Delete'),
                ),
            ],
          ),
        ),
      const Divider(height: 28),
      Semantics(
        header: true,
        child: const Text(
          'What happened',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
        ),
      ),
      const SizedBox(height: 6),
      for (final change in history) _Step(session: _session, change: change),
    ];
  }
}

/// One line of what happened to a task.
class _Step extends StatelessWidget {
  const _Step({required this.session, required this.change});

  final Session session;
  final TaskChange change;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final ownId = session.account.id;
    final isLeaving = change.step == TaskStep.left;
    final id = isLeaving ? change.personId : change.by;
    final byName = isLeaving ? change.personName : change.byName;
    final name = id == ownId ? 'You' : byName ?? 'Someone';
    final what = switch (change.step) {
      TaskStep.made => 'made it',
      TaskStep.title => 'changed the text',
      TaskStep.due => 'changed the day',
      TaskStep.given when change.personId == change.by => 'took it',
      TaskStep.given =>
        'gave it to ${nameOrYou(change.personId, change.personName, ownId)}',
      TaskStep.freed => 'gave it to nobody',
      TaskStep.left => 'left the server',
      TaskStep.done => 'ticked it off',
      TaskStep.reopened => 'opened it again',
      null => 'changed it',
    };
    final now = DateTime.now();
    final at = change.at;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: MergeSemantics(
        child: Row(
          spacing: 10,
          children: [
            PersonPicture(
              id: id ?? deletedAccountId,
              name: name,
              size: 22,
              takesFocus: false,
            ),
            Expanded(
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: name,
                      style: TextStyle(
                        color: id == null || id == deletedAccountId
                            ? palette.muted
                            : palette.roleOnMain(
                                session.colourRoleOf(id)?.color,
                              ),
                      ),
                    ),
                    TextSpan(text: ' $what'),
                  ],
                ),
                style: const TextStyle(fontSize: 15),
              ),
            ),
            Text(
              DateUtils.isSameDay(at, now)
                  ? timeOf(context, at)
                  : dayInWords(at, withYear: at.year != now.year),
              style: TextStyle(fontSize: 13, color: palette.muted),
            ),
          ],
        ),
      ),
    );
  }
}
