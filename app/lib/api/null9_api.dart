import 'dart:io';
import 'dart:typed_data';

import '../badges/badge_api.dart';
import '../ai/ai_api.dart';
import '../friends/friends.dart';
import '../call/check_room.dart';
import '../call/voice_sound.dart';
import '../celebrations/celebration_api.dart';
import '../game_shelf/shelf_api.dart';
import '../games_in_common/models.dart';
import '../direct/direct_api.dart';
import '../events/planned_event.dart';
import '../game_servers/game_server.dart';
import '../free_times/free_times.dart';
import '../game_votes/game_vote.dart';
import '../files/file_source.dart';
import '../guests/models.dart';
import '../forms/channel_form.dart';
import '../game_news/game_news_api.dart';
import '../health/machine_health.dart';
import '../incidents/incident_api.dart';
import '../notifications/notification_settings.dart';
import 'host_info.dart';
import '../own_login/models.dart';
import '../permissions/models.dart';
import '../permissions/permission_api.dart';
import '../predictions/prediction.dart';
import '../reports/report_api.dart';
import '../status/person_status.dart';
import '../tournaments/tournament_api.dart';
import '../tasks/task_api.dart';
import '../teams/team_models.dart';
import '../two_factor/models.dart';
import '../updates/server_version.dart';
import '../rounds/round.dart';
import '../tabletop/dice.dart';
import '../tabletop/turns.dart';
import '../timer/call_timer.dart';
import '../watch_together/shared_video.dart';
import '../welcome/models.dart';
import 'models.dart';

/// Everything the app asks of a Null9 server.
///
/// Each call throws an [ApiException] when it does not work out.
abstract interface class Null9Api implements FileSource {
  /// Sent with every request once it is set.
  abstract String? token;

  /// Roles and permissions.
  PermissionApi get permissions;
  BadgeApi get badges;

  /// The days that people want celebrated.
  CelebrationApi get celebrations;
  ShelfApi get shelf;
  TournamentApi get tournaments;
  GameNewsApi get gameNews;

  /// Telling moderators that something is wrong.
  ReportApi get reports;

  TaskApi get tasks;

  /// Channels for something that broke.
  IncidentApi get incidents;

  /// Private messages.
  DirectApi get direct;

  /// The AI of the host.
  AiApi get ai;

  /// What a guest may ask, with [token] for the one that they got for their pass.
  GuestApi get guests;

  /// Called when the server no longer accepts [token], with [ApiProblem.signedOut] or a more
  /// exact reason. With [ApiProblem.resting], it may accept it again later.
  abstract void Function(ApiProblem why)? onSignedOut;

  /// Who runs the server and what they ask of people. Needs no [token]. A server that
  /// does not say gives [HostInfo.nothing].
  Future<HostInfo> about();

  /// [code] is the second step, for an account that has one. Without it, such an account
  /// gives [ApiProblem.codeNeeded].
  Future<SignedIn> signIn({
    required String username,
    required String password,
    Proof? proof,
  });

  /// Makes the first account on a new server, with the setup code that its owner has.
  Future<SignedIn> setUp({
    required String code,
    required String username,
    required String password,
    String? displayName,
  });
  Future<SignedIn> register({
    required String invite,
    required String username,
    required String password,
    String? displayName,
  });

  /// Starts a sign-in at the login service of the server. The [secretHash] is of a secret that
  /// [signInWithLogin] sends. A [newcomer] hears at once what would fail later.
  Future<StartedLogin> startLogin(
    String secretHash,
    WayBack back, {
    Newcomer? newcomer,
  });

  /// If something is missing, such as the second step, the same [login] works again
  /// [FinishedLogin.withoutTicket]. The [code] is from the host, after a change of the login
  /// service. With the [token] of a session that rests, that session goes on.
  Future<SignedIn> signInWithLogin(
    FinishedLogin login, {
    Newcomer? newcomer,
    String? code,
    Proof? proof,
  });

  /// The same for someone who is signed in, for one [aim].
  Future<StartedLogin> startOwnLogin(
    String secretHash,
    WayBack back,
    LoginAim aim,
  );

  /// Hands in a fresh sign-in, which then counts for a few minutes. That does nothing yet.
  Future<void> confirmLogin(FinishedLogin login, LoginAim aim);

  /// Ends the [password] and all other sessions, and answers with a new token for this one.
  Future<String> tieAccount(
    FinishedLogin login, {
    required String password,
    Proof? proof,
  });

  /// Null from a server without a login service.
  Future<OwnLogin?> ownLogin();

  /// Everyone whose account is tied. Only for those who run the server. Null from one without a
  /// login service.
  Future<List<TiedAccount>?> tiedAccounts();
  Future<void> signOut();
  Future<Account> me();

  /// Changes what others see of the person. Leaves out what is null.
  Future<Account> updateMe({String? displayName, String? about});

  /// Takes a picture as the app makes them.
  Future<Account> setPicture(Uint8List picture);
  Future<Account> removePicture();
  Future<Profile> profile(String userId);

  /// Replaces all of the person's status.
  Future<Account> setStatus(PersonStatus status);

  /// The games that this person lets others compare.
  Future<List<SharedGame>> myGames();

  /// Shares some games, and takes out others by name.
  Future<void> changeMyGames({
    List<SharedGame> add = const [],
    List<String> remove = const [],
  });

  /// The server forgets the whole list.
  Future<void> stopSharingGames();

  /// The games that at least two of this person and [userIds] have.
  Future<GameComparison> compareGames(String serverId, Set<String> userIds);

  /// Someone's picture. It is untrusted.
  Future<Uint8List> readPicture(String pictureId);

  /// Replaces both. Null takes one away.
  Future<Account> setLook({
    required String? nameEffect,
    required String? frame,
  });

  /// Takes a picture as `makeBanner` draws it.
  Future<Account> setBanner(Uint8List banner);
  Future<Account> removeBanner();

  /// Someone's banner. It is untrusted.
  Future<Uint8List> readBanner(String bannerId);

  /// Takes a sound as `joinSoundToBytes` makes it.
  Future<Account> setJoinSound(Uint8List sound);
  Future<Account> removeJoinSound();

  /// Someone's join sound. It is untrusted.
  Future<Uint8List> readJoinSound(String soundId);

  /// Only for an administrator. Null from a server that is too old to say.
  Future<ServerVersion?> serverVersion();

  /// How the machine of the server does. Only for an administrator. Null from a server that
  /// is too old to say.
  Future<MachineHealth?> machineHealth();

  /// How it did in the last 7 days, oldest first.
  Future<List<HealthRow>> healthHistory();

  /// Asks for an update of the server, which ends all calls. Takes a proof if the
  /// account has a second step, like the changes to that.
  Future<void> updateServer(Identity who, {Proof? proof});

  /// Deletes the person's account for good. The server may end the session before it
  /// answers.
  Future<void> deleteAccount(Identity who, {Proof? proof});

  /// How the second step at sign-in stands. An old server does not know it.
  Future<TwoFactorStatus> twoFactor();

  // A change below takes a proof if the account has a second step. Without one, the
  // server asks for it, as at [signIn].

  /// Makes a key for an authenticator app. Nothing changes until [confirmTwoFactor].
  Future<AuthenticatorKey> startTwoFactor(Identity who, {Proof? proof});

  /// Adds the authenticator app with a first code. Returns new recovery codes, if any.
  Future<List<String>> confirmTwoFactor(
    String code, {
    required bool signOutOthers,
  });

  /// Makes the earlier recovery codes useless.
  Future<List<String>> newRecoveryCodes(Identity who, {Proof? proof});

  /// Removes the authenticator app, and every security key and smart card.
  Future<void> turnOffTwoFactor(Identity who, {Proof? proof});

  /// Leaves the security keys and smart cards.
  Future<void> removeAuthenticatorApp(Identity who, {Proof? proof});

  /// Asks for a new security key. Nothing changes until [confirmSecurityKey].
  Future<KeyChallenge> startSecurityKey(Identity who, {Proof? proof});

  /// Adds the security key that answered. Returns new recovery codes, if any.
  Future<List<String>> confirmSecurityKey(
    KeyProof answer, {
    required String name,
    required bool signOutOthers,
  });
  Future<void> removeSecurityKey(String keyId, Identity who, {Proof? proof});

  /// The same three for a certificate on a smart card.
  Future<CardChallenge> startCard(Identity who, {Proof? proof});
  Future<List<String>> confirmCard(
    NewCard answer, {
    required String name,
    required bool signOutOthers,
  });
  Future<void> removeCard(String cardId, Identity who, {Proof? proof});

  Future<List<ServerSummary>> servers();
  Future<ServerDetails> server(String serverId);
  Future<List<Member>> members(String serverId);

  /// The themes that people shared on a server, the newest first. Null from a server that
  /// is too old to keep any.
  Future<List<ServerTheme>?> serverThemes(String serverId);

  /// Takes a theme file.
  Future<ServerTheme> shareTheme(String serverId, Uint8List theme);

  /// The file of one. It is untrusted.
  Future<Uint8List> readServerTheme(
    String serverId,
    String themeId, {
    required int limit,
  });
  Future<void> removeServerTheme(String serverId, String themeId);

  /// The sound packs that people shared on a server, the newest first. Null from a server that
  /// is too old to keep any.
  Future<List<ServerSoundPack>?> serverSoundPacks(String serverId);

  /// Takes the file of a sound pack.
  Future<ServerSoundPack> shareSoundPack(String serverId, Uint8List pack);

  /// The file of one. It is untrusted.
  Future<Uint8List> readServerSoundPack(
    String serverId,
    String packId, {
    required int limit,
  });
  Future<void> removeServerSoundPack(String serverId, String packId);

  /// The emoji of a server. Null from a server that is too old to have any.
  Future<EmojiList?> serverEmoji(String serverId);

  /// Takes a picture that [isEmojiPicture] accepts.
  Future<ServerEmoji> addEmoji(String serverId, String name, Uint8List picture);
  Future<void> renameEmoji(String serverId, String emojiId, String name);
  Future<void> removeEmoji(String serverId, String emojiId);

  /// The picture of one. It is untrusted.
  Future<Uint8List> readEmoji(String emojiId);

  /// The GIFs that a server keeps. Null from a server that can't.
  Future<GifList?> serverGifs(String serverId);

  /// Takes a GIF without anything in it but the picture.
  Future<ServerGif> addGif(String serverId, String name, Uint8List gif);
  Future<void> renameGif(String serverId, String gifId, String name);
  Future<void> removeGif(String serverId, String gifId);

  /// The content of one. It is untrusted.
  Future<Uint8List> readGif(String gifId);

  /// Makes a GIF of the server a file for a message in this channel, and answers with the id
  /// of the file.
  Future<String> shareGif(String channelId, String gifId);

  /// What a server tells people who open it. Null from one that is too old for this.
  Future<Welcome?> welcome(String serverId);

  /// Replaces the message of the day. With other words, everyone sees it again.
  Future<void> setDailyMessage(
    String serverId, {
    required String heading,
    required String text,
    DateTime? endsAt,
  });
  Future<void> removeDailyMessage(String serverId);

  /// The person put this message away, so no device shows it to them again.
  Future<void> dailyMessageSeen(String serverId, String messageId);

  /// The ids of everyone who can see a channel.
  Future<Set<String>> viewers(String channelId);

  /// Makes a server. With [moveIn] it starts with all of that, or isn't made at all.
  /// `MovePlan.toJson` writes it.
  Future<ServerSummary> createServer(String name, {Json? moveIn});

  /// Adds everything in [moveIn] to a server, or nothing. Answers with the ids of the new
  /// roles, in the same order.
  Future<List<String>> moveIn(String serverId, Json moveIn);

  /// Makes another member the owner.
  Future<void> handOver(
    String serverId,
    String userId,
    Identity who, {
    Proof? proof,
  });
  Future<void> deleteServer(String serverId, Identity who, {Proof? proof});

  /// Answers with the invite's code. Whoever joins with it gets the role.
  Future<String> createInvite(
    String serverId, {
    required int maxUses,
    required int expiresInHours,
    String? roleId,
  });

  /// Whether the server has the page that the link of an invite opens. Older ones don't.
  Future<bool> hasInvitePage();

  /// Answers with the id of the server it leads to.
  Future<String> acceptInvite(String code);

  /// Answers with the new channel's id. A channel in a group follows it, unless
  /// it gets [overrides] of its own. Those take the place of all the group's, unless
  /// it [addsToGroup]: then the channel starts with a copy of them, and [overrides]
  /// replace what is set there for the same role or person.
  Future<String> createChannel(
    String serverId, {
    required String name,
    required ChannelKind kind,
    String? groupId,
    List<PermissionOverride> overrides = const [],
    VoiceSound? sound,
    bool addsToGroup = false,
  });

  /// Makes a voice channel that goes away by itself. Answers with its id.
  Future<String> makeTemporaryChannel(
    String serverId, {
    required String groupId,
    required String name,
    int? maxPeople,
  });

  Future<void> renameTemporaryChannel(String channelId, String name);

  /// Null takes the limit away.
  Future<void> limitTemporaryChannel(String channelId, int? maxPeople);

  Future<Message> message(String messageId);

  /// Adds a preview of a link to a message that the person just sent.
  /// [url] as it is written in the message.
  Future<void> addLinkPreview(
    String messageId,
    String url,
    FoundPreview preview,
  );

  /// Takes one away for everyone.
  Future<void> removeLinkPreview(String messageId, String previewId);

  /// The picture of one. It is untrusted.
  Future<Uint8List> readLinkPicture(String previewId);

  /// The newest messages, or those before or after a `seq`.
  Future<MessagePage> messages(
    String channelId, {
    int? before,
    int? after,
    int? limit,
  });
  Future<MessagePage> replies(
    String rootId, {
    int? before,
    int? after,
    int? limit,
  });

  /// Messages and replies that the person may see, newest first.
  Future<MessagePage> search(String serverId, String query, {int? before});

  /// The followed threads, or those whose newest reply is before a `seq`.
  Future<ThreadPage> threads(String serverId, {int? before});
  Future<void> follow(String rootId, {required bool isFollowing});

  /// The running streams that the person can see, and the newest that ended, or those
  /// before a `seq`. An older server has none, and answers [ApiProblem.notFound].
  Future<StreamList> streams(String serverId, {int? before});

  /// Says that this device streams in a voice channel. The [title] may be empty. An older
  /// server tells no followers.
  /// Without [isPlanned], it is none of the streams that this person planned.
  Future<StartedStream> startStream(
    String channelId, {
    required String title,
    required String nonce,
    bool tellFollowers = false,
    bool isPlanned = true,
  });

  /// Only for the person who streams. A video can also be ended by who may take that person
  /// out of the channel.
  Future<void> endStream(String streamId);

  /// Starts a video from YouTube in a voice channel, paused at [position]. Any other video of
  /// this person ends. The [title] may be empty.
  Future<Message> startVideo(
    String channelId, {
    required String title,
    required String nonce,
    required String youtubeId,
    required Duration position,
    required bool viewersControl,
  });

  /// How a running video is now.
  Future<SharedVideo> video(String videoId);

  /// Plays, pauses or skips for everyone. Answers [ApiProblem.stale] if [revision] isn't the
  /// newest.
  Future<SharedVideo> setPlayback(
    String videoId, {
    required int revision,
    required bool isPlaying,
    required Duration position,
  });
  Future<void> letViewersControl(String videoId, {required bool mayThey});

  /// The counters of a channel, in the order in which they were added.
  Future<List<Counter>> counters(String channelId);
  Future<Counter> addCounter(
    String channelId, {
    required String name,
    int number = 0,
  });

  /// Changes a counter by one, or takes back the last change. What came of it is said live,
  /// in the order in which the server counted.
  Future<void> count(String counterId, CounterStep step);

  /// Needs `manage_messages`, like [removeCounter].
  Future<void> changeCounter(String counterId, {String? name, int? number});
  Future<void> removeCounter(String counterId);

  /// Puts a counter of the stream's own voice channel on it, in place of any other. Only
  /// for the person who streams.
  Future<Message> showCounter(
    String streamId,
    String counterId,
    CounterCorner corner,
  );
  Future<Message> hideCounter(String streamId);
  Future<Message> send(
    String channelId, {
    required String body,
    required String nonce,
    String? threadRootId,
    bool asksAi,
    List<String> fileIds,
    NewPoll? poll,
    FilledIn? form,
    List<AskedDay>? freeTimes,
    NewGameVote? gameVote,
  });

  /// Sends what the server rolls for [dice]. The same [nonce] again rolls nothing new.
  Future<Message> sendRoll(
    String channelId, {
    required String dice,
    required String nonce,
    String? threadRootId,
  });

  /// The question of a message with what everyone answered.
  Future<FreeTimes> freeTimes(String messageId);

  /// Replaces the person's whole answer, or takes it back if [marks] is null. [insteadOf] is
  /// the version that they changed. If there is another one by now, this gives
  /// [ApiProblem.answerChanged] and saves nothing.
  Future<FreeTimes> answerFreeTimes(
    String messageId,
    Marks? marks, {
    required String? insteadOf,
  });

  /// The forms of a text channel, the oldest first.
  Future<List<ChannelForm>> forms(String channelId);

  /// Gives a channel a new form.
  Future<ChannelForm> createForm(String channelId, ChannelForm form);

  /// Changes all of a form, unless someone else changed it since its version.
  Future<ChannelForm> changeForm(ChannelForm form);
  Future<void> deleteForm(String formId);

  /// Chooses these answers of a poll, by their places, and nothing else.
  Future<Message> vote(String messageId, Set<int> answers);

  /// A poll with everyone who voted.
  Future<Poll> votes(String messageId);

  /// Ends a poll before its time. Only for whoever made it.
  Future<Message> endPoll(String messageId);

  /// Chooses these games and times in a vote on a game night, and nothing else.
  Future<Message> voteOnGames(String messageId, VoteChoice choice);

  /// A vote on a game night with everyone who voted.
  Future<GameVote> gameVote(String messageId);

  /// Ends a vote on a game night before its time. Only for whoever made it, as [decideGameVote].
  Future<Message> endGameVote(String messageId);

  /// Decides a tie, by the places of the game and the time. Null for what has no tie.
  Future<Message> decideGameVote(
    String messageId, {
    required int? game,
    required int? time,
  });
  Future<Message> edit(String messageId, String body);
  Future<void> delete(String messageId);

  /// Adds or takes back a reaction. With [userId], removes that person's. An emoji of the
  /// server goes by its [customId], and [emoji] is then its name between colons.
  Future<Message> react(
    String messageId,
    String emoji, {
    required bool reacted,
    String? customId,
    String? userId,
  });

  /// The reactions to a message, with everyone who reacted.
  Future<List<Reaction>> reactions(String messageId);

  /// What is pinned in a channel, the newest pin first.
  Future<List<Pin>> pins(String channelId);

  /// The files and links of a channel, the newest first. [name] is a part of the name of a
  /// file or of the text around a link, and [before] the `next` of the page before.
  Future<SharedPage> sharedIn(
    String channelId, {
    SharedKind? kind,
    String? authorId,
    String name = '',
    String? before,
  });

  /// Everyone whose files and links are in a channel, by name.
  Future<List<SharedBy>> sharedBy(String channelId);

  /// What takes up space on a server, in the channels where the person may delete messages.
  Future<ServerSpace> space(String serverId);

  /// Files larger than [largerThan] bytes and older than [olderThan] days, the largest first.
  /// The second part says whether there are more.
  Future<(List<OldFile>, bool)> oldFiles(
    String serverId, {
    required int largerThan,
    required int olderThan,
    String? channelId,
  });

  /// Clears exactly these files, apart from those that are gone meanwhile. Pinned ones stay
  /// unless [pinnedIds] has them too.
  Future<FilesTotal> clearFiles(
    String serverId,
    List<String> ids, {
    List<String> pinnedIds = const [],
  });

  /// Brings back what one clearing took. That fails once its 7 days are over.
  Future<FilesTotal> bringBack(String serverId, String clearingId);

  /// What files take on the whole machine. Only for whoever runs it.
  Future<MachineSpace> machineSpace();

  /// Takes cleared files off the disk for good, up to the clearing [upTo], on every server.
  Future<FilesTotal> freeCleared(String upTo);

  /// Pins a message to its channel, or takes that back. With as many pins as a channel can
  /// have, one more gives [ApiProblem.conflict].
  Future<Message> pin(String messageId, {required bool pinned});

  /// How much a copy of a channel would hold, without files larger than [largest] bytes. A
  /// thread belongs to the moment when it began.
  Future<CopySize> copySize(
    String channelId, {
    DateTime? since,
    DateTime? until,
    int? largest,
  });

  /// Tells a channel and the log that this person saves a copy, and answers with the line in
  /// the channel. The same [nonce] tells them only once.
  Future<Message> announceCopy(String channelId, {required String nonce});

  /// What was decided in a channel, the newest first, from those before a `seq`.
  Future<DecisionPage> decisions(String channelId, {int? before});

  /// Marks a message as decided, or changes what this person said about it before. The
  /// [line] may be empty, and [replaces] is the id of an older decision. If someone else
  /// marked it already, this gives [ApiProblem.conflict].
  Future<Decision> decide(
    String messageId, {
    required String line,
    String? replaces,
  });
  Future<void> removeDecision(String decisionId);
  Future<void> markRead(String channelId, int seq);
  Future<void> markThreadRead(String rootId, int seq);

  /// Makes room for a file in a channel, and answers with its id. A picture with the shape
  /// of a [spoiler] stays covered until someone asks to see it.
  Future<String> announceFile(
    String channelId, {
    required String name,
    required int size,
    PictureShape? spoiler,
  });

  /// Gives the server the [content] of an announced file, which has to be exactly
  /// [size] bytes. Errors in [content] come out as they are.
  Future<void> uploadFile(String fileId, int size, Stream<List<int>> content);

  /// Gives the server the [words] in a picture that no message has yet, so that a search finds
  /// it. An older server answers [ApiProblem.notFound].
  Future<void> setPictureWords(String fileId, String words);

  /// The words in a picture, as plain text from whoever sent it.
  Future<String> pictureWords(String fileId);

  /// Takes the words out of a picture that this person sent.
  Future<void> removePictureWords(String fileId);

  /// The same for an announced part of the locked backup.
  Future<void> uploadBackupPart(
    String partId,
    int size,
    Stream<List<int>> content,
  );

  /// Loads a part of the locked backup, of at most [size] bytes, into [target].
  Future<void> downloadBackupPart(
    String partId,
    File target, {
    required int size,
    void Function(int received)? onProgress,
  });

  /// Takes back a file that no message has yet.
  Future<void> cancelFile(String fileId);

  Future<CallGrant> joinCall(String channelId);

  /// Moves people of the call in a channel into teams, each in a channel of its own. Answers
  /// what came of each of them.
  Future<Map<String, MoveResult>> splitCall(String channelId, List<Team> teams);

  /// Brings back everyone from the teams of a channel.
  Future<Map<String, MoveResult>> endTeams(String channelId);

  /// Says whether this person moves too, after being asked.
  Future<void> answerTeams(String channelId, {required bool go});

  /// Shows [teams] to everyone in the call, and moves nobody.
  Future<void> showTeams(String channelId, List<Team> teams);
  Future<void> hideTeams(String channelId);

  /// Asks for the attention of someone who is online, with an optional [message].
  Future<void> poke(String serverId, String userId, {String message = ''});
  Future<void> setAcceptsPokes(bool on);

  /// The events of a server that the person can see and that are not over.
  Future<List<PlannedEvent>> plannedEvents(String serverId);
  Future<PlannedEvent> planEvent(
    String serverId,
    EventPlan plan, {
    required String nonce,
  });
  Future<PlannedEvent> changeEvent(String eventId, EventPlan plan);
  Future<void> callOffEvent(String eventId);

  /// Takes an event out of the text channel that it was posted in.
  Future<void> removeEventPost(String eventId);
  Future<PlannedEvent> answerEvent(String eventId, {required bool isComing});
  Future<PlannedEvent> setEventReminder(String eventId, {required bool on});

  /// What a server shows of the group's game servers. Older servers answer that there is
  /// nothing.
  Future<GameServerPanel> gameServers(String serverId);

  /// Everything in the host's list, or null where the host has not turned that on. Only for
  /// people who run the installation and may manage the server.
  Future<List<GameServerChoice>?> gameServerChoices(String serverId);

  /// Replaces what the server shows.
  Future<void> chooseGameServers(String serverId, List<String> ids);

  /// Asks for a restart, which begins within seconds.
  Future<void> restartGameServer(String serverId, String id);

  /// For the reminders of all events.
  Future<void> setEventReminders(bool on);

  /// The predictions in a channel that this device may see.
  Future<List<Prediction>> predictions(String channelId);
  Future<void> askPrediction(String channelId, NewPrediction asked);

  /// Takes the place of what the person guessed before.
  Future<void> guess(
    String channelId,
    String predictionId, {
    required int answer,
    required int points,
  });
  Future<void> closePrediction(String channelId, String predictionId);

  /// Says which answer was right. It can't be taken back.
  Future<void> settlePrediction(
    String channelId,
    String predictionId,
    int answer,
  );
  Future<void> callOffPrediction(String channelId, String predictionId);

  Future<WhisperChoices> whisperChoices();
  Future<void> setWhispersOn({required bool on});

  /// This holds for pokes too. Nobody tells the other person.
  Future<void> setWhispersBlocked(String userId, {required bool blocked});

  Future<FriendLists> friends();

  /// Asks someone to be friends, or accepts their request.
  Future<void> addFriend(String userId);

  /// Ends a friendship, deletes a request or takes one back.
  Future<void> removeFriend(String userId);

  /// Lets a call whisper to people in another voice channel, and do nothing else there.
  Future<WhisperGrant> whisperTo(String channelId);

  /// Makes this person a priority speaker in the call that this device is in, or ends it.
  Future<void> setPrioritySpeaker(String channelId, {required bool on});

  /// The dice, the game master and the list of turns of the call that this device is in.
  Future<TableDetails> table(String channelId);

  /// The server rolls. With [hidden], only this person sees it, who has to be the game master.
  Future<DiceRoll> rollDice(
    String channelId,
    String dice, {
    bool hidden = false,
  });

  /// Makes this person the game master, or ends the part of whoever is.
  Future<void> setGameMaster(String channelId, {required bool on});

  /// Fails with [ApiProblem.conflict] if the list is not a change of the newest one.
  Future<TurnList> setTurns(String channelId, TurnList turns);
  Future<TurnList> nextTurn(String channelId, {required int revision});

  /// Raises or lowers this person's hand in the call that this device is in.
  Future<void> setHand(String channelId, {required bool isUp});

  /// Lowers the hand of someone else.
  Future<void> lowerHand(String channelId, String userId);

  /// Shows others that this person is back soon, or ends that. The microphone has to be
  /// closed first, because the server shows it only for someone who is muted.
  Future<void> setBreak(String channelId, {required bool isOn});

  /// What the people in the call that this device is in do together now. Null if nothing.
  Future<Round?> round(String channelId);

  /// Asks everyone in the call that this device is in whether they are ready.
  Future<Round> startReadyCheck(String channelId);

  /// Answers a ready check, or takes the answer back.
  Future<void> sayReady(
    String channelId,
    String roundId, {
    required bool isReady,
  });
  Future<void> stopRound(String channelId, String roundId);

  /// Says what is going on in the call that this device is in. An empty [text] takes away
  /// what was there.
  Future<void> setCallLine(String channelId, String text);

  /// The same for whoever manages the channel, also from outside the call.
  Future<void> removeCallLine(String channelId);

  /// The time by the server's clock, in milliseconds since 1970.
  Future<int> serverTime();

  /// Starts a timer for everyone in a call that this device is in.
  Future<void> startTimer(String channelId, TimerPlan plan);
  Future<void> stopTimer(String channelId);

  /// Asks the people in a call to let this person in. They read [message].
  Future<void> knock(String channelId, {String message = ''});

  Future<void> takeKnockBack(String channelId);

  /// Where this person's knock stands. Null once it is over, or they have joined.
  Future<OwnKnockNews?> ownKnock(String channelId);

  /// Who knocks on the call that this device is in, the first one first.
  Future<List<Knock>> knocks(String channelId);

  /// Lets someone who knocks into the call for one visit. Only the first one who does it
  /// counts, and it is a [ApiProblem.conflict] for the others.
  Future<void> letIn(String channelId, String userId);

  /// Asks for a second connection to the call, which only sends what this device shares.
  /// With [withSound], it may send sound too, if this person may speak there.
  Future<ShareGrant> shareInCall(String channelId, {bool withSound = false});

  /// Asks for a connection that only receives shares, for someone who is not in the call.
  /// The server gives it once this device is among those who watch one there.
  Future<ShareGrant> watchCall(String channelId);

  /// Asks for a connection that only sends this person's voice to those who watch what this
  /// device shares.
  Future<ShareGrant> speakToViewers(String channelId);

  /// The id of this sign-in. Together with the person's id, it names this device.
  Future<String> sessionId();

  /// Sends [size] bytes that the server throws away, to time how fast that goes. Gives up
  /// as soon as [stopped] completes.
  Future<void> testUpload(
    int size,
    Stream<List<int>> content, {
    required Future<void> stopped,
  });

  /// The whiteboards of a voice channel: the open one first, then those that were kept.
  Future<List<BoardDetails>> boards(String channelId);

  /// A whiteboard and what is drawn on it, as the server sent that.
  Future<(BoardDetails, List<Json>)> board(String boardId);

  /// Opens an empty one. Fails with [ApiProblem.conflict] while another is open there.
  Future<BoardDetails> makeBoard(String channelId, String name);
  Future<void> changeBoard(String boardId, {String? name, bool? hasGrid});

  /// So that it is still there after it was closed. Nothing takes that back.
  Future<void> keepBoard(String boardId);

  /// Puts a picture under it, which was uploaded to its channel, or none.
  Future<void> setBoardBackground(String boardId, String? fileId);

  /// Opens one that was kept.
  Future<BoardDetails> openBoard(String boardId);

  /// Closes it for everyone, and deletes it unless it was kept.
  Future<void> closeBoard(String boardId);
  Future<void> deleteBoard(String boardId);

  /// Opens a private room in which this device hears itself back, for a minute at most.
  /// Meanwhile the server keeps its microphone out of the call. Null where a server is too
  /// old for it, or can't do it now.
  Future<CheckPlace?> startSoundCheck();

  /// Closes that room.
  Future<void> endSoundCheck();

  /// What the person chose on all of their devices.
  Future<NotificationSettings> notificationSettings();
  Future<void> setDoNotDisturb(bool on);
  Future<void> setServerNotifications(String serverId, NotifyLevel level);

  /// A [level] of null makes the channel follow its server.
  Future<void> setChannelNotifications(String channelId, NotifyLevel? level);
  Future<void> muteServer(String serverId, bool on);
  Future<void> muteChannel(String channelId, bool on);

  /// What the person's devices have in common, by name. Null for a setting that is as in a new
  /// app. It is what the server says, so check it.
  Future<Map<String, Object?>> sharedSettings();

  /// Changes those in [settings], and leaves the others.
  Future<void> changeSharedSettings(Map<String, Object?> settings);

  /// Whether to be told when [userId] starts to stream. They never hear of it.
  Future<void> followStreams(String userId, bool on);

  void close();
}

enum ApiProblem {
  /// Nothing answered in time.
  offline,

  /// Something answered that is not a Null9 server.
  notNull9,

  /// The session has ended.
  signedOut,

  /// The login service ended the session.
  loginEnded,

  /// The account was tied to the login service on another device.
  accountTied,

  /// The host changed the login service.
  loginChanged,

  /// The login service hasn't confirmed the session for a day. It goes on once that does.
  resting,

  /// A sign-in at the login service took too long, or was used already.
  loginOver,

  /// Nobody here is tied to that login.
  noAccount,

  /// The code from the host does not work.
  hostCodeWrong,
  usernameTaken,

  /// That login has another account.
  loginHasAccount,

  /// The login service does not answer.
  loginDown,

  /// The account of another login is needed.
  someoneElse,

  /// A fresh sign-in at the login service is needed, for an account without a password.
  loginNeeded,
  forbidden,
  notFound,
  tooFast,

  /// The channel has slow mode, and this person wrote there a moment ago.
  slowMode,

  /// The server takes nobody new right now. The invite still works later.
  joiningPaused,

  /// It clashes with how things are now.
  conflict,

  /// The person changed the same answer on another device.
  answerChanged,

  /// The form was changed or removed since the person saw it.
  formChanged,

  /// The password was right, but the account also asks for a second step.
  codeNeeded,
  codeWrong,

  /// The server did not accept the answer of the security key.
  keyWrong,

  /// The same for a smart card.
  cardWrong,

  /// The server can't answer yet, such as right after it started.
  notReady,

  /// The code of a guest pass is wrong, or the pass was used up or has ended.
  passNotValid,

  /// Whoever runs the server lets no guests in.
  guestsOff,

  /// A guest can't come in, because no member is in the call.
  nobodyThere,

  /// The call has as many guests as it can have.
  tooManyGuests,

  /// The name that a guest typed looks like that of someone there.
  nameInUse,
  // These are only about private messages.

  /// The person has not approved this device yet.
  notApproved,

  /// They can't write to someone now. The server never says why.
  notReachable,

  /// Too many messages wait for someone who hasn't accepted them.
  notAccepted,

  /// Something else came first, so it has to be made again.
  stale,

  /// The conversation needs new keys before anything else.
  needsGroup,

  /// Anything else that the server refused or could not do.
  refused,
}

extension Endings on ApiProblem {
  bool get endsSession => const {
    ApiProblem.signedOut,
    ApiProblem.loginEnded,
    ApiProblem.accountTied,
    ApiProblem.loginChanged,
  }.contains(this);
}

/// A request that did not work out. [message] is for the user.
class ApiException implements Exception {
  const ApiException(
    this.problem,
    this.message, {
    this.roleId,
    this.userId,
    this.secondStep,
    this.waitSeconds,
    this.fields = const {},
    this.code,
  });

  static const notNull9 = ApiException(
    ApiProblem.notNull9,
    'There is no Null9 server at that address.',
  );

  static const offline = ApiException(
    ApiProblem.offline,
    'The server did not answer. Check the address and your connection.',
  );

  final ApiProblem problem;
  final String message;

  /// The role or person whose permissions stood in the way, if the server said.
  final String? roleId;
  final String? userId;

  /// What to ask the person for, with [ApiProblem.codeNeeded]. An old server says nothing.
  final SecondStep? secondStep;

  /// How long to wait, with [ApiProblem.slowMode].
  final int? waitSeconds;

  /// What is wrong with a filled in form, in the server's codes, by the id of the field.
  final Map<String, String> fields;

  /// The server's own word for the reason, if it gave one.
  final String? code;

  /// Whether the server no longer accepts the session, whatever the reason.
  bool get isSignedOut => problem.endsSession;

  /// Whether the server may have done it, and only its answer got lost.
  bool get mayHaveWorked =>
      problem == ApiProblem.offline || problem == ApiProblem.notNull9;

  /// Whether the same request may work a little later.
  bool get isPassing =>
      problem == ApiProblem.offline || problem == ApiProblem.tooFast;

  @override
  String toString() => message;
}

/// Turns an answer into a model. A surprise in it means another kind of server.
Future<T> readAnswer<T>(Future<Object?> answer, T Function(Json) read) async {
  final json = await answer;
  try {
    return read(json as Json);
  } on TypeError {
    throw ApiException.notNull9;
  } on ArgumentError {
    throw ApiException.notNull9;
  } on FormatException {
    throw ApiException.notNull9;
  }
}

Future<List<T>> readAnswers<T>(Future<Object?> answer, T Function(Json) read) =>
    readAnswer(
      answer.then((list) => {'list': list}),
      (json) => listOf(json['list'], read),
    );
