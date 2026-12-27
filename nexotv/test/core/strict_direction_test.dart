import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexotv_player/core/input/spatial_focus_helper.dart';

Widget _box(FocusNode node) => Focus(
      focusNode: node,
      child: const SizedBox(width: 120, height: 60, child: ColoredBox(color: Colors.grey)),
    );

void main() {
  testWidgets('só move para quem está na mesma linha ou coluna', (tester) async {
    final nodes = [for (int i = 0; i < 6; i++) FocusNode(debugLabel: 'n$i')];
    addTearDown(() {
      for (final node in nodes) {
        node.dispose();
      }
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              Row(children: [_box(nodes[0]), _box(nodes[1])]),
              Row(children: [_box(nodes[2]), _box(nodes[3])]),
              Row(children: [_box(nodes[4]), _box(nodes[5])]),
            ],
          ),
        ),
      ),
    );
    final context = tester.element(find.byType(Scaffold));

    // Fim da primeira linha: nada à direita na mesma linha.
    nodes[1].requestFocus();
    await tester.pump();
    expect(SpatialFocusHelper.moveFocusInDirection(LogicalKeyboardKey.arrowRight, context), isFalse);
    await tester.pump();
    expect(nodes[1].hasFocus, isTrue);

    // Para baixo, na mesma coluna: vai para o vizinho de baixo.
    expect(SpatialFocusHelper.moveFocusInDirection(LogicalKeyboardKey.arrowDown, context), isTrue);
    await tester.pump();
    expect(nodes[3].hasFocus, isTrue);
    expect(SpatialFocusHelper.moveFocusInDirection(LogicalKeyboardKey.arrowDown, context), isTrue);
    await tester.pump();
    expect(nodes[5].hasFocus, isTrue);

    // Última linha: nada abaixo.
    expect(SpatialFocusHelper.moveFocusInDirection(LogicalKeyboardKey.arrowDown, context), isFalse);
    await tester.pump();
    expect(nodes[5].hasFocus, isTrue);

    // Início da linha do meio: nada à esquerda na mesma linha (não pode
    // "pular" para a linha de cima ou de baixo).
    nodes[2].requestFocus();
    await tester.pump();
    expect(SpatialFocusHelper.moveFocusInDirection(LogicalKeyboardKey.arrowLeft, context), isFalse);
    await tester.pump();
    expect(nodes[2].hasFocus, isTrue);

    // Para cima, na mesma coluna: volta ao vizinho de cima.
    expect(SpatialFocusHelper.moveFocusInDirection(LogicalKeyboardKey.arrowUp, context), isTrue);
    await tester.pump();
    expect(nodes[0].hasFocus, isTrue);
    expect(SpatialFocusHelper.moveFocusInDirection(LogicalKeyboardKey.arrowUp, context), isFalse);
    await tester.pump();
    expect(nodes[0].hasFocus, isTrue);
  });
}
