import 'dart:convert';

import 'package:null9/ai/models.dart';
import 'package:null9/api/models.dart';
import 'package:null9/game_news/game_news.dart';
import 'package:null9/forms/channel_form.dart';
import 'package:null9/free_times/free_times.dart';
import 'package:null9/game_votes/game_vote.dart';

final png = base64.decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

Message messageAt(
  int seq,
  DateTime at, {
  String body = 'Hello',
  String author = 'Tess',
  String authorId = 'tess',
  String channelId = 'netcode',
  String? root,
  int replies = 0,
  List<SharedFile> files = const [],
  List<Reaction> reactions = const [],
  bool isDeleted = false,
  bool isEdited = false,
  bool isStream = false,
  bool isSavedCopy = false,
  DecisionMark? decision,
  Poll? poll,
  FreeTimes? freeTimes,
  GameVote? gameVote,
  FilledForm? form,
  MessageKind kind = MessageKind.person,
  AiAnswer? aiAnswer,
  GamePost? news,
}) => Message(
  id: 'm$seq',
  channelId: channelId,
  seq: seq,
  authorId: authorId,
  authorName: author,
  body: body,
  nonce: 'n$seq',
  createdAt: at,
  threadRootId: root,
  replyCount: replies,
  lastReplyAt: replies == 0 ? null : at,
  files: files,
  reactions: reactions,
  isDeleted: isDeleted,
  isEdited: isEdited,
  isStream: isStream,
  isSavedCopy: isSavedCopy,
  decision: decision,
  poll: poll,
  freeTimes: freeTimes,
  gameVote: gameVote,
  form: form,
  kind: news == null ? kind : MessageKind.gameNews,
  aiAnswer: aiAnswer,
  news: news,
);
