import 'package:flutter_test/flutter_test.dart';

// Mock HTTP can complete after the last scheduled transition frame.
Future<void> waitForVerification(WidgetTester tester) async {
  await tester.pumpAndSettle();
  final pending = find.text('正在核验…');
  for (var i = 0; i < 80 && pending.evaluate().isNotEmpty; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump(const Duration(milliseconds: 10));
  }
  expect(pending, findsNothing);
  await tester.pumpAndSettle();
}
