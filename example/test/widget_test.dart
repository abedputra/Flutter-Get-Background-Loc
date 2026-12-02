import 'package:flutter/services.dart';
import 'package:flutter_get_background_loc_example/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('example renders its controls', (tester) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('flutter_get_background_loc/methods'),
      (call) async {
        if (call.method == 'healthCheck') return <String, dynamic>{'isRunning': false};
        if (call.method == 'isRunning') return false;
        return null;
      },
    );
    await tester.pumpWidget(const ExampleApp());
    await tester.pump();
    expect(find.text('Background Location Example'), findsWidgets);
    expect(find.text('Start'), findsOneWidget);
    expect(find.text('Warm up GNSS'), findsOneWidget);
    expect(find.text('Robust indoor score'), findsOneWidget);
    expect(find.text('Low-power silence probe (Android)'), findsOneWidget);
    expect(find.text('Keep the published point on the pin while still'), findsOneWidget);
    expect(find.text('Confirm a large odometer hop before adding it'), findsOneWidget);
  });
}
