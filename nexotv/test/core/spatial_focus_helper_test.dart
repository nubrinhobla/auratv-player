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

  testWidgets('UP does not jump diagonally out of a horizontal row', (tester) async {
    final season = FocusNode(debugLabel: 'season-above-row');
    final episode = FocusNode(debugLabel: 'episode-in-horizontal-row');
    addTearDown(season.dispose);
    addTearDown(episode.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              FocusTraversalGroup(
                child: Focus(
                  focusNode: season,
                  child: const SizedBox(width: 130, height: 42),
                ),
              ),
              const SizedBox(height: 110),
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      const SizedBox(width: 520),
                      FocusTraversalGroup(
                        child: Focus(
                          focusNode: episode,
                          child: const SizedBox(width: 180, height: 90),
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
    );

    episode.requestFocus();
    await tester.pump();
    // O controle de temporada está acima, mas longe para a esquerda: não é
    // "para cima". Sem nada na mesma coluna, o foco fica onde está (a tela de
    // séries usa um link explícito para sair da fileira).
    expect(
      SpatialFocusHelper.moveFocusInDirection(
        LogicalKeyboardKey.arrowUp,
        tester.element(find.byType(Scaffold)),
      ),
      isFalse,
    );
    await tester.pump();

    expect(episode.hasPrimaryFocus, isTrue);
    expect(season.hasPrimaryFocus, isFalse);
  });

  testWidgets('directional movement stays inside the nearest navigation scope', (
    tester,
  ) async {
    final source = FocusNode(debugLabel: 'source');
    final inScopeTarget = FocusNode(debugLabel: 'in-scope-target');
    final closerOutsideTarget = FocusNode(debugLabel: 'closer-outside-target');
    addTearDown(source.dispose);
    addTearDown(inScopeTarget.dispose);
    addTearDown(closerOutsideTarget.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 360,
            height: 160,
            child: Stack(
              children: [
                Positioned(
                  left: 0,
                  top: 40,
                  child: FocusScope(
                    child: SizedBox(
                      width: 260,
                      height: 60,
                      child: Stack(
                        children: [
                          Positioned(
                            left: 0,
                            child: Focus(
                              focusNode: source,
                              child: const SizedBox(width: 40, height: 40),
                            ),
                          ),
                          Positioned(
                            left: 180,
                            child: Focus(
                              focusNode: inScopeTarget,
                              child: const SizedBox(width: 40, height: 40),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: 58,
                  top: 40,
                  child: Focus(
                    focusNode: closerOutsideTarget,
                    child: const SizedBox(width: 40, height: 40),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    source.requestFocus();
    await tester.pump();
    expect(
      SpatialFocusHelper.moveFocusInDirection(
        LogicalKeyboardKey.arrowRight,
        tester.element(find.byType(Scaffold)),
      ),
      isTrue,
    );
    await tester.pump();

    expect(inScopeTarget.hasPrimaryFocus, isTrue);
    expect(closerOutsideTarget.hasPrimaryFocus, isFalse);
  });
}
