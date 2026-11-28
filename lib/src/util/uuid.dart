import 'dart:math';

/// RFC 4122 version-4 UUID without any package.
class Uuid {
  const Uuid._();

  static final Random _secure = _newSecure();

  static Random _newSecure() {
    try {
      return Random.secure();
    } catch (_) {
      return Random(); // platforms without a secure source
    }
  }

  /// `xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx` (y = 8..b). Pass [random] in tests.
  static String v4([Random? random]) {
    final r = random ?? _secure;
    final b = List<int>.generate(16, (_) => r.nextInt(256));
    b[6] = (b[6] & 0x0f) | 0x40; // version 4
    b[8] = (b[8] & 0x3f) | 0x80; // variant 10xx
    String h(int from, int to) =>
        b.sublist(from, to).map((x) => x.toRadixString(16).padLeft(2, '0')).join();
    return '${h(0, 4)}-${h(4, 6)}-${h(6, 8)}-${h(8, 10)}-${h(10, 16)}';
  }
}
