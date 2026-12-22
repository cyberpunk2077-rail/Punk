import 'package:flutter_test/flutter_test.dart';
import 'package:rail_pulse/data/rail_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('trains saved before numbers were padded are updated once', () async {
    SharedPreferences.setMockInitialValues({
      'favourites': ['1011', '12951'],
      'recent_trains': ['107', '00107', '12002'],
    });
    final repo = RailRepository(const AssetRailDataSource());
    await repo.init();
    expect(repo.favourites, ['01011', '12951']);
    expect(repo.recents, ['00107', '12002']); // duplicate removed
    expect(repo.isFavourite('1011'), isTrue);
    expect(repo.isFavourite('01011'), isTrue);
  });
}
