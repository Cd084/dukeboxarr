import 'package:dukebox/updates.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('isNewer compares versions numerically', () {
    expect(Updates.isNewer('0.14.0', '0.13.2'), isTrue);
    expect(Updates.isNewer('0.13.10', '0.13.9'), isTrue);
    expect(Updates.isNewer('1.0', '0.99.99'), isTrue);
    expect(Updates.isNewer('0.13.2', '0.13.2'), isFalse);
    expect(Updates.isNewer('0.13.1', '0.13.2'), isFalse);
    expect(Updates.isNewer('0.14.0-beta', '0.13.2+9'), isTrue);
  });
}
