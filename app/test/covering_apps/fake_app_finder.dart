import 'package:null9/call/covering_app.dart';
import 'package:null9/covering_apps/app_finder.dart';

const mail = CoveringApp(file: 'mail.exe', name: 'Mail');
const bank = CoveringApp(file: 'Bank.exe', name: 'Bank');

class FakeAppFinder implements AppFinder {
  List<CoveringApp> running = const [mail, bank];

  /// What the person picks. Null for a program that can't be on the list.
  CoveringApp? picked;

  /// The program of each window.
  Map<String, String> files = const {};

  @override
  Future<List<CoveringApp>> open() async => running;

  @override
  Future<CoveringApp?> pick() async =>
      picked ?? (throw const FormatException());

  @override
  Future<String?> fileOf(String id) async => files[id];
}
