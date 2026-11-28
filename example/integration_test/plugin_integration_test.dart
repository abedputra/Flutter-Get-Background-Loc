import 'package:flutter_get_background_loc/flutter_get_background_loc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('healthCheck returns a status map', (tester) async {
    final h = await FlutterGetBackgroundLoc().healthCheck();
    expect(h.raw, isNotEmpty);
  });
}
