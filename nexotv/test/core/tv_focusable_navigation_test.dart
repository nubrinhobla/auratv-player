import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexotv_player/ui/widgets/tv_focusable.dart';

void main() {
  testWidgets('an explicit UP link exits a horizontal episode rail', (tester) async {
    final above = FocusNode(debugLabel: 'action-above-episode-row');
    final episode = FocusNode(debugLabel: 'episode-card');
    addTearDown(above.dispose);
    addTearDown(episode.dispose);

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: TvFocusable(
                    focusNode: above,
                    onActivate: () {},
                    builder: (_, focused) => Container(
                      width: 130,
                      height: 42,
                      color: focused ? Colors.white : Colors.grey,
                    ),
                  ),
                ),
                const SizedBox(height: 110),
                SizedBox(
                  height: 100,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        const SizedBox(width: 520),
                        TvFocusable(
                          focusNode: episode,
                          onActivate: () {},
                          onMoveUp: above.requestFocus,
                          prioritizeDirectionalCallbacks: true,
                          builder: (_, focused) => Container(
                            width: 180,
                            height: 90,
                            color: focused ? Colors.white : Colors.grey,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    episode.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();

    expect(above.hasPrimaryFocus, isTrue);
    expect(episode.hasPrimaryFocus, isFalse);
  });
}
