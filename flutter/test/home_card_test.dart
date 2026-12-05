import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter_hbb/desktop/widgets/home_card.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final dark in [true, false]) {
    testWidgets('Home card pointer and keyboard states, dark=$dark',
        (tester) async {
      final focus = FocusNode();
      addTearDown(focus.dispose);
      Future<void> showCard({bool reducedMotion = false}) =>
          tester.pumpWidget(MaterialApp(
            theme: dark ? ThemeData.dark() : ThemeData.light(),
            home: MediaQuery(
              data: MediaQueryData(disableAnimations: reducedMotion),
              child: Material(
                child: Center(
                  child: SizedBox(
                    width: 220,
                    height: 140,
                    child: HomeCard(
                      highlightOnHover: true,
                      child: Focus(focusNode: focus, child: const Text('Peer')),
                    ),
                  ),
                ),
              ),
            ),
          ));
      final surface = find.descendant(
          of: find.byType(HomeCard), matching: find.byType(AnimatedContainer));
      AnimatedContainer card() => tester.widget<AnimatedContainer>(surface);
      Color borderColor() =>
          ((card().decoration! as BoxDecoration).border! as Border).top.color;

      await showCard();
      final resting = borderColor();
      final pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await pointer.addPointer(location: Offset.zero);
      await pointer.moveTo(tester.getCenter(surface));
      await tester.pumpAndSettle();
      expect(borderColor(), isNot(resting));
      expect(card().duration, greaterThan(Duration.zero));
      await pointer.removePointer();
      await tester.pumpAndSettle();
      expect(borderColor(), resting);
      await showCard(reducedMotion: true);
      focus.requestFocus();
      await tester.pumpAndSettle();
      expect(borderColor(), isNot(resting));
      expect(card().duration, Duration.zero);
    });
  }
}
