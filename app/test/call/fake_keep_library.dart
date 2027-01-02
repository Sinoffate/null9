import 'package:null9/call/kept_streams.dart';

/// Says in order what the app asked of the media library.
class FakeKeepLibrary implements KeepLibrary {
  final asked = <String>[];
  bool works = true;
  bool refuses = false;
  int _last = 0;

  @override
  int? begin(Duration length, int bytes) => works ? ++_last : null;
  @override
  void stop(int id) => asked.add('stop $id');
  @override
  KeptNow? read(int id) =>
      (bytes: id, pictures: 1, length: Duration.zero, samples: 0);
  @override
  Future<void> take(int id, String trackId) async {
    asked.add('take $id $trackId');
    if (refuses) throw StateError('no such track');
  }

  @override
  Future<void> lookAfter(int id) async => asked.add('look $id');
  @override
  Future<void> forget(int id) async => asked.add('forget $id');

  List<String> get news {
    final news = [...asked];
    asked.clear();
    return news;
  }
}
