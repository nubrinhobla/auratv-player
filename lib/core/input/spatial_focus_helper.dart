import 'package:flutter/widgets.dart';

/// Motor de Navegação Espacial estilo Steam Big Picture / Xbox App:
/// Garante transferência determinística de foco entre painéis (Barra Lateral ↔ Conteúdo/Grade)
/// sem nunca falhar quando listas/grades estão roladas ou com itens reciclados.
class SpatialFocusHelper {
  /// Foca o melhor widget VISÍVEL dentro de `scope` (priorizando a coluna mais à esquerda
  /// e o item verticalmente mais próximo de `anchorCenter`).
  static bool focusBestVisibleInScope(
    FocusScopeNode scope,
    BuildContext context, {
    Offset? anchorCenter,
    double minRightX = 250.0,
  }) {
    final screen = MediaQuery.of(context).size;
    final allFocusable = scope.traversalDescendants
        .where((n) => n.canRequestFocus && !n.skipTraversal && n.context != null)
        .toList();

    if (allFocusable.isEmpty) return false;

    final visible = allFocusable.where((n) {
      final r = n.rect;
      if (r.width <= 1 || r.height <= 1) return false;
      return r.bottom > 16 && r.top < screen.height - 16 && r.right > minRightX;
    }).toList();

    final pool = visible.isNotEmpty ? visible : allFocusable;
    final targetY = anchorCenter?.dy ?? (screen.height * 0.35);

    pool.sort((a, b) {
      final leftDiff = a.rect.left - b.rect.left;
      if (leftDiff.abs() > 75) return leftDiff.compareTo(0);
      final dyA = (a.rect.center.dy - targetY).abs();
      final dyB = (b.rect.center.dy - targetY).abs();
      return dyA.compareTo(dyB);
    });

    pool.first.requestFocus();
    return true;
  }

  /// Foca o melhor widget visível na barra lateral esquerda.
  static bool focusSidebar(FocusNode? preferredNode, FocusScopeNode? fallbackScope) {
    if (preferredNode != null &&
        preferredNode.context != null &&
        preferredNode.canRequestFocus) {
      preferredNode.requestFocus();
      return true;
    }
    if (fallbackScope != null) {
      final first = fallbackScope.traversalDescendants
          .where((n) => n.canRequestFocus && !n.skipTraversal && n.context != null)
          .firstOrNull;
      if (first != null) {
        first.requestFocus();
        return true;
      }
    }
    return false;
  }
}
