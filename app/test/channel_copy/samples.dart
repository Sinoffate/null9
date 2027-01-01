import 'dart:convert';

import 'package:null9/api/models.dart';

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
);
