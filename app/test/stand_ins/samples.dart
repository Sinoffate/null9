import 'package:null9/stand_ins/models.dart';

const StandInPerson ann = (id: 'ann', username: 'ann', displayName: 'Ann');
const StandInPerson mako = (id: 'mako', username: 'mako', displayName: 'Mako');

StandIn standIn(
  StandInPart part,
  StandInPhase phase, {
  int? daysLeft,
  bool canStepIn = false,
  StandInEnd? ended,
  bool isNews = false,
  bool asksAgain = false,
}) => StandIn(
  serverId: 's1',
  serverName: 'nullHybrid',
  // The person in the tests is always Ann.
  owner: part == StandInPart.standIn ? mako : ann,
  person: part == StandInPart.standIn ? ann : mako,
  part: part,
  phase: phase,
  days: part == StandInPart.owner ? 60 : null,
  daysLeft: daysLeft,
  canStepIn: canStepIn,
  ended: ended,
  isNews: isNews,
  asksAgain: asksAgain,
);
