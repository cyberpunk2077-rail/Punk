import 'package:flutter_test/flutter_test.dart';
import 'package:rail_pulse/data/rail_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Station and train names in the app language, and searching by them.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<RailRepository> open(String lang) async {
    SharedPreferences.setMockInitialValues({'language': lang});
    final repo = RailRepository(const AssetRailDataSource());
    await repo.init();
    return repo;
  }

  test('English keeps the English names', () async {
    final repo = await open('en');
    expect(repo.localNames, isFalse);
    expect(repo.stationName('NDLS'), 'New Delhi');
    expect(repo.trainName(repo.train('12301')!), contains('Rajdhani'));
  });

  test('Hindi shows Hindi names and finds them when typed', () async {
    final repo = await open('hi');
    expect(repo.stationName('NDLS'), 'नई दिल्ली');
    expect(repo.stationName('PRYJ'), isNot('PRYJ')); // current code of an aliased station
    expect(repo.trainName(repo.train('12301')!), contains('राजधानी'));

    expect(repo.searchStations('नई दिल्ली').first.code, 'NDLS');
    expect(repo.searchStations('पटना').map((s) => s.code), contains('PNBE'));
    expect(repo.searchTrains('राजधानी').map((t) => t.number), contains('12301'));
    // English still works in another language.
    expect(repo.searchStations('NDLS').first.code, 'NDLS');
    expect(repo.searchStations('new delhi').first.code, 'NDLS');
  });

  test('every language has a name for every station and train', () async {
    for (final lang in const ['hi', 'bn', 'mr', 'te', 'ta', 'gu', 'kn', 'ml', 'or', 'pa', 'as']) {
      final repo = await open(lang);
      expect(repo.localNames, isTrue, reason: lang);
      for (final s in repo.stations) {
        final name = repo.stationTitle(s);
        expect(name.trim(), isNotEmpty, reason: '$lang ${s.code}');
        if (!RegExp('[A-Za-z]').hasMatch(s.name)) continue; // BIGN is only digits in the data
        expect(name, isNot(s.name), reason: '$lang ${s.code} not translated');
      }
      for (final t in repo.trains) {
        expect(repo.trainName(t).trim(), isNotEmpty, reason: '$lang ${t.number}');
      }
    }
  });

  test('switching language swaps the names', () async {
    final repo = await open('en');
    await repo.setLanguage('ta');
    expect(repo.stationName('MAS'), contains('சென்னை'));
    expect(repo.searchStations('சென்னை').map((s) => s.code), contains('MAS'));
    await repo.setLanguage('en');
    expect(repo.stationName('MAS'), contains('Chennai'));
  });

  test('quick switching ends on the last language picked', () async {
    final repo = await open('hi');
    final slow = repo.setLanguage('ta');
    await repo.setLanguage('hi');
    await slow;
    expect(repo.stationName('NDLS'), 'नई दिल्ली');
  });

  test('spelling variants typed on keyboards still match', () {
    // Precomposed क़ and decomposed क + nukta search the same.
    expect(normalizeName('\u0958'), normalizeName('\u0915\u093c'));
    expect(normalizeName('  New DELHI '), 'new delhi');
    // Arabic and Urdu forms of ya and kaf.
    expect(normalizeName('\u064a\u0643'), normalizeName('\u06cc\u06a9'));
  });
}
