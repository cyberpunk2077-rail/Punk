import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// pubspec.yaml lists data files one by one, so a new file that is not listed
/// would be missing from the app without any error.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('every asset the code loads is packed into the app', () async {
    final used = <String>{};
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart')) continue;
      for (final m in RegExp(r"'(assets/[\w./]+)'").allMatches(f.readAsStringSync())) {
        used.add(m[1]!);
      }
    }
    expect(used, contains('assets/data/trains.json'));
    final packed = (await AssetManifest.loadFromAssetBundle(rootBundle)).listAssets();
    for (final a in used) {
      expect(packed, contains(a), reason: '$a is not listed in pubspec.yaml');
    }
  });
}
