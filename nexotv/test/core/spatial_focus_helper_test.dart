import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexotv_player/core/input/spatial_focus_helper.dart';

void main() {
  testWidgets(
    'direction chooses the nearest screen-wide item across focus groups',
    (tester) async {
      final current = FocusNode(debugLabel: 'current');
      final nearestRight = FocusNode(debugLabel: 'nearest-right');
      final lowerRight = FocusNode(debugLabel: 'lower-right');
      addTearDown(current.dispose);
      addTearDown(nearestRight.dispose);
      addTearDown(lowerRight.dispose);

      Widget target(FocusNode node, double left, double top) => Positioned(
            left: left,
            top: top,
            child: FocusTraversalGroup(
              child: Focus(
                focusNode: node,
                child: const SizedBox(width: 40, height: 40),
              ),
            ),
          );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                target(current, 20, 20),
                target(nearestRight, 80, 20),
                target(lowerRight, 50, 130),
              ],
            ),
          ),
        ),
      );

      current.requestFocus();
      await tester.pump();

      expect(
        SpatialFocusHelper.moveFocusInDirection(
          LogicalKeyboardKey.arrowRight,
          tester.element(find.byType(Scaffold)),
        ),
        isTrue,
      );
      await tester.pump();

      expect(nearestRight.hasPrimaryFocus, isTrue);
      expect(lowerRight.hasPrimaryFocus, isFalse);
    },
  );
}
