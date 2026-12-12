import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Motor de Navegação Espacial estilo Steam Big Picture / Apple TV+:
/// Usa `FocusNode.descendants` em vez de `FocusScopeNode` para NUNCA prender o foco
/// entre painéis laterais e grades/prateleiras de conteúdo!
class SpatialFocusHelper {
  /// Move o foco para o alvo visível mais próximo na direção pedida.
  /// Usado como fallback global para que o controle não fique preso em painéis.
  static bool moveFocusInDirection(
    LogicalKeyboardKey direction,
    BuildContext context,
  ) {
    final current = FocusManager.instance.primaryFocus;
    if (current == null || current.context == null) return false;

    final screen = MediaQuery.of(context).size;
    final origin = current.rect;
    final horizontal = direction == LogicalKeyboardKey.arrowLeft ||
        direction == LogicalKeyboardKey.arrowRight;
    final forward = direction == LogicalKeyboardKey.arrowRight ||
        direction == LogicalKeyboardKey.arrowDown;
    if (!horizontal &&
        direction != LogicalKeyboardKey.arrowUp &&
        direction != LogicalKeyboardKey.arrowDown) {
      return false;
    }

    FocusNode? best;
    var bestScore = double.infinity;
    for (final candidate in FocusManager.instance.rootScope.descendants) {
      if (candidate == current ||
          candidate is FocusScopeNode ||
          !candidate.canRequestFocus ||
          candidate.skipTraversal ||
          candidate.context == null ||
          candidate.descendants.any((node) =>
              node.canRequestFocus && !node.skipTraversal && node.context != null)) {
        continue;
      }
      final rect = candidate.rect;
      if (rect.width <= 1 ||
          rect.height <= 1 ||
          rect.width > screen.width * 0.85 ||
          rect.height > screen.height * 0.85 ||
          rect.bottom <= 0 ||
          rect.top >= screen.height ||
          rect.right <= 0 ||
          rect.left >= screen.width) {
        continue;
      }

      final dx = rect.center.dx - origin.center.dx;
      final dy = rect.center.dy - origin.center.dy;
      final major = horizontal ? dx.abs() : dy.abs();
      final minor = horizontal ? dy.abs() : dx.abs();
      if (major < 2 || (forward ? (horizontal ? dx <= 0 : dy <= 0) : (horizontal ? dx >= 0 : dy >= 0))) {
        continue;
      }
      // Prefere alvos alinhados, mas não bloqueia a navegação entre colunas/painéis.
      final score = major + minor * 1.65;
      if (score < bestScore) {
        best = candidate;
        bestScore = score;
      }
    }

    if (best == null) return false;
    best.requestFocus();
    return true;
  }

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
