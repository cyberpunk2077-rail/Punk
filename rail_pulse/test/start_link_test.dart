import 'package:flutter_test/flutter_test.dart';
import 'package:rail_pulse/data/rail_repository.dart';
import 'package:rail_pulse/screens/between_screen.dart';
import 'package:rail_pulse/screens/stations_screen.dart';
import 'package:rail_pulse/screens/train_detail_screen.dart';
import 'package:rail_pulse/services/start_link.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late RailRepository repo;
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({'language': 'en'});
    repo = RailRepository(const AssetRailDataSource());
    await repo.init();
  });
  dynamic open(String q) => pageForLink(repo, Uri.parse('https://example.com/app/$q'));

  test('from and to open the results', () {
    final p = open('?from=JP&to=RTM') as BetweenResultsScreen;
    expect((p.from.code, p.to.code, p.when), ('JP', 'RTM', When.today));
    final d = open('?from=jp&to=rtm&date=2030-01-05') as BetweenResultsScreen;
    expect((d.when, d.custom), (When.custom, DateTime(2030, 1, 5)));
  });

  test('train and station open their pages', () {
    expect((open('?train=12951') as TrainDetailScreen).train.number, '12951');
    expect((open('?station=KOTA') as StationTimetableScreen).station.code, 'KOTA');
  });

  test('anything else opens the home page', () {
    for (final q in ['', '?from=JP', '?from=JP&to=JP', '?from=JP&to=NOPE', '?train=abc', '?station=']) {
      expect(open(q), isNull, reason: q);
    }
  });
}
