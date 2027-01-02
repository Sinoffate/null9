import 'package:null9/home_network/home_place.dart';
import 'package:null9/home_network/home_ways.dart';

/// A network with whoever a test puts there.
class FakeWays extends HomeWays {
  HomeAnswer answer = HomeAnswer.found;
  DateTime? certificateEnds;

  /// Where the app looked.
  final List<String> looked = [];
  void Function(HomeEnd why)? _onEnd;

  @override
  bool get hasOpen => _onEnd != null;

  @override
  DateTime? certificateEndsOf(Uri url) => certificateEnds;

  @override
  Future<HomeAnswer> look(
    Uri url,
    HomePlace place, {
    void Function(HomeEnd why)? onEnd,
  }) async {
    looked.add('${url.host} at $place');
    if (answer == HomeAnswer.found) {
      _onEnd = onEnd;
      notifyListeners();
    }
    return answer;
  }

  @override
  void close(Uri url) => end(HomeEnd.closed);

  void end(HomeEnd why) {
    final onEnd = _onEnd;
    _onEnd = null;
    if (onEnd == null) return;
    notifyListeners();
    onEnd(why);
  }
}
