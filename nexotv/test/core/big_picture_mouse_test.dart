import 'package:flutter_test/flutter_test.dart';
import 'package:nexotv_player/core/input/console_input_controller.dart';

void main() {
  group('Big Picture mouse behavior', () {
    late ConsoleInputController controller;

    setUp(() {
      controller = ConsoleInputController();
    });

    tearDown(() {
      controller.dispose();
    });

    test('keeps the pointer visible while Big Picture is enabled', () async {
      await controller.setBigPictureMode(true);

      expect(controller.state.bigPictureMode, isTrue);
      expect(controller.state.hideMouseCursor, isFalse);
    });

    test('remote input does not hide the pointer in Big Picture', () async {
      await controller.setBigPictureMode(true);
      controller.notifyRemoteKeyPressed();
      controller.setConsoleMode(ActiveInputDevice.xbox, 'Xbox');

      expect(controller.state.hideMouseCursor, isFalse);
    });

    test('mouse movement can reveal the pointer in either mode', () async {
      controller.notifyMouseMoved();
      expect(controller.state.hideMouseCursor, isFalse);

      controller.notifyRemoteKeyPressed();
      expect(controller.state.hideMouseCursor, isTrue);

      await controller.setBigPictureMode(true);
      controller.notifyMouseMoved();
      expect(controller.state.hideMouseCursor, isFalse);
    });
  });
}
