import 'package:anime_app/brand.dart';
import 'package:anime_app/widgets/opening.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('the K has three four-corner pieces (they become panels)', () {
    expect(Brand.pieces, hasLength(3));
    for (final p in Brand.pieces) {
      expect(p, hasLength(4));
    }
  });

  testWidgets('a tap skips the opening', (tester) async {
    var done = false;
    await tester.pumpWidget(
      MaterialApp(home: OpeningOverlay(onDone: () => done = true)),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byType(OpeningOverlay));
    for (var i = 0; i < 20 && !done; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(done, isTrue);
  });
}
