import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexotv_player/core/input/spatial_focus_helper.dart';
import 'package:nexotv_player/core/input/tv_device_layout.dart';

void main() {
  test('native TV detection wins over small logical display size', () {
    expect(TvDeviceLayout.isPhoneLayout(360, androidTv: true), isFalse);
    expect(TvDeviceLayout.isPhoneLayout(360, androidTv: false), isTrue);
    expect(TvDeviceLayout.isPhoneLayout(720, androidTv: false), isFalse);
  });

  testWidgets('right reveals the focused item in a horizontal shelf', (tester) async {
    TvDeviceLayout.isAndroidTv = true;
    addTearDown(() => TvDeviceLayout.isAndroidTv = false);
    final controller = ScrollController();
    final nodes = List.generate(8, (i) => FocusNode(debugLabel: 'card$i'));
    addTearDown(controller.dispose);
    addTearDown(() {
      for (final node in nodes) {
        node.dispose();
      }
    });

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(width: 220, height: 100,
          child: SingleChildScrollView(
            controller: controller, scrollDirection: Axis.horizontal,
            child: Row(children: [
              for (final node in nodes)
                Focus(focusNode: node, child: const SizedBox(width: 100, height: 90)),
            ]),
          ),
        ),
      )),
    ));
    nodes[0].requestFocus();
    await tester.pump();
    final context = tester.element(find.byType(Scaffold));
    for (var i = 1; i < nodes.length; i++) {
      expect(SpatialFocusHelper.moveFocusInDirection(LogicalKeyboardKey.arrowRight, context), isTrue);
      await tester.pump();
      await tester.pump();
      expect(nodes[i].hasPrimaryFocus, isTrue);
    }
    expect(controller.offset, greaterThan(0));
    expect(SpatialFocusHelper.moveFocusInDirection(LogicalKeyboardKey.arrowRight, context), isFalse);
    expect(nodes.last.hasPrimaryFocus, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
