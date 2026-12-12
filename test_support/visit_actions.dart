import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> waitFor(WidgetTester tester, bool Function() condition) async {
  for (var i = 0; i < 80; i++) {
    await tester.pump(const Duration(milliseconds: 150));
    if (condition()) return;
  }
  fail('Expected native UI state did not arrive.');
}

Finder field(String label) => find.byWidgetPredicate(
  (w) => w is TextField && w.decoration?.labelText == label,
);
Future<void> tap(WidgetTester tester, Finder finder) async {
  await tester.pumpAndSettle();
  final notice = find.byType(SnackBar);
  if (notice.evaluate().isNotEmpty) {
    await tester.drag(notice.last, const Offset(0, 300));
    await tester.pumpAndSettle();
  }
  if (finder.evaluate().isEmpty) {
    final scrollable = find.byType(Scrollable).first;
    // Visits are lazily built; return to the top before looking below the fold.
    await tester.drag(scrollable, const Offset(0, 2500));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(finder, 250, scrollable: scrollable);
  }
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> summary(WidgetTester tester, String value) async {
  final f = field('Visit summary');
  await tester.scrollUntilVisible(
    f,
    300,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.enterText(f, value);
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
}

Future<void> check(WidgetTester tester, String id, String outcome) async {
  final f = find.byKey(ValueKey('${id}_$outcome'));
  await tester.scrollUntilVisible(
    f,
    260,
    scrollable: find.byType(Scrollable).first,
  );
  await tap(tester, f);
}
