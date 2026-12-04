import 'package:flutter/widgets.dart';

/// Motor de Navegação Espacial estilo Steam Big Picture / Apple TV+:
/// Usa `FocusNode.descendants` em vez de `FocusScopeNode` para NUNCA prender o foco
/// entre painéis laterais e grades/prateleiras de conteúdo!
class SpatialFocusHelper {
  /// Foca o melhor widget VISÍVEL dentro da subárvore de `panelNode`
  /// (priorizando a coluna mais à esquerda e o item mais próximo verticalmente de `anchorCenter`).
  static bool focusBestVisibleInNode(
    FocusNode panelNode,
    BuildContext context, {
    Offset? anchorCenter,
    double minRightX = 250.0,
  }) {
    final screen = MediaQuery.of(context).size;
    final allFocusable = panelNode.descendants
        .where((n) =>
            n != panelNode &&
            n.canRequestFocus &&
            !n.skipTraversal &&
            n.context != null)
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

  /// Foca o item ativo (ou o melhor item visível) dentro da barra lateral esquerda.
  static bool focusSidebar(FocusNode? preferredNode, FocusNode? sidebarPanelNode) {
    if (preferredNode != null &&
        preferredNode.context != null &&
        preferredNode.canRequestFocus) {
      preferredNode.requestFocus();
      return true;
    }
    if (sidebarPanelNode != null) {
      final first = sidebarPanelNode.descendants
          .where((n) =>
              n != sidebarPanelNode &&
              n.canRequestFocus &&
              !n.skipTraversal &&
              n.context != null)
          .firstOrNull;
      if (first != null) {
        first.requestFocus();
        return true;
      }
    }
    return false;
  }
}
