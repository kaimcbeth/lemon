import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/updater.dart';

void main() {
  test('reads the Android update feed and compares build numbers', () {
    final u = AndroidUpdate.fromJson({
      'version': '0.8',
      'build': 42,
      'url': 'https://github.com/kaimcbeth/lemon/releases/download/latest/Lemon-android.apk',
      'notes': ['Updates inside the app'],
    })!;
    expect(u.version, '0.8');
    expect(u.notes, ['Updates inside the app']);
    expect(u.isNewerThan(41), isTrue);
    expect(u.isNewerThan(42), isFalse);
  });

  test('ignores a broken feed', () {
    expect(AndroidUpdate.fromJson({'version': '0.8'}), isNull);
    expect(AndroidUpdate.fromJson({'build': '42', 'url': 'x'}), isNull);
  });
}
