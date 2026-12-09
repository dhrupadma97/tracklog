import 'package:tracklog/core/app_export.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tracklog/presentation/po_tracker_screen/po_tracker_screen.dart';

/// The real screen, with no database set up (as in every test here): every
/// read fails at once. It must say so and offer a retry — not crash, and not
/// sit on a spinner. The budget's own reads fail the same way and are caught.
void main() {
  testWidgets('with nothing to read, the screen says so and offers a retry',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(home: PoTrackerScreen()));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(tester.takeException(), isNull);
    expect(find.text('Could not load the POs'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.byType(BackdropFilter), findsNothing);
  });
}
