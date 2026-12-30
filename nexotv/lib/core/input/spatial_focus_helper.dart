import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'tv_device_layout.dart';

/// Directional navigation shared by the remote, gamepads, and mini keyboards.
///
/// Unlike Flutter's default directional traversal, this searches focusable leaf
/// nodes across the active app screen (including nested FocusTraversalGroups),
/// selects the nearest item in the requested direction, and scrolls the active
/// list when a lazy viewport has no mounted target yet.
class SpatialFocusHelper {
  static const double _maxFocusTargetExtent = 10000;
  static const double _scrollStepMin = 36;
  static const double _scrollStepMax = 96;

  /// Move to the nearest focusable item in [direction].
  ///
  /// Returns true when focus moved or a scrollable viewport moved. Returning
  /// true prevents a second, unrelated traversal policy from handling the same
  /// key after this global navigation attempt.
  static bool moveFocusInDirection(
    LogicalKeyboardKey direction,
    BuildContext context,
  ) {
    if (!context.mounted) return false;
    final current = FocusManager.instance.primaryFocus;
    if (current == null || current.context == null) return false;

    final vector = _directionVector(direction);
    if (vector == null) return false;

    final next = _nearestCandidate(current, vector.$1, vector.$2);
    if (next != null) {
      _requestFocusAndReveal(next, vector.$1 == 0);
      return true;
    }

    return _scrollForNextLazyItem(current, direction, vector.$1 == 0);
  }

  /// Find the nearest neighbor in the active FocusScope that lies strictly in
  /// the requested direction AND on the same row (◀ ▶) or column (▲ ▼).
  /// When there is no such item, returns null: the focus never jumps to a
  /// different direction. Screens connect zones explicitly at their edges.
  static FocusNode? _nearestCandidate(
    FocusNode current,
    int dx,
    int dy,
  ) {
    final origin = current.rect;
    FocusNode? bestAligned;
    var bestAlignedGap = double.infinity;
    var bestAlignedMajor = double.infinity;
    final scope = _nearestFocusScope(current);
    final focusableNodes = (scope?.descendants ?? FocusManager.instance.rootScope.descendants)
        .where((node) => _isFocusableNode(node, current))
        .toList();
    final nodesWithFocusableDescendants = <FocusNode>{};
    for (final node in focusableNodes) {
      var ancestor = node.parent;
      while (ancestor != null) {
        nodesWithFocusableDescendants.add(ancestor);
        ancestor = ancestor.parent;
      }
    }

    for (final candidate in focusableNodes) {
      if (nodesWithFocusableDescendants.contains(candidate)) continue;
      final rect = candidate.rect;
      if (!_hasUsableBounds(rect)) continue;

      final deltaX = rect.center.dx - origin.center.dx;
      final deltaY = rect.center.dy - origin.center.dy;
      final majorDelta = dx != 0 ? deltaX * dx : deltaY * dy;
      // Exclude overlapping/same-position nodes and anything behind the arrow.
      if (majorDelta <= 1) continue;

      final majorGap = dx != 0
          ? (dx > 0 ? rect.left - origin.right : origin.left - rect.right)
          : (dy > 0 ? rect.top - origin.bottom : origin.top - rect.bottom);
      // "Mesma linha" (◀ ▶) ou "mesma coluna" (▲ ▼): as faixas dos dois itens
      // precisam se sobrepor de verdade (pelo menos 25% do menor item). Itens
      // vizinhos que só se encostam não contam.
      final overlap = dx != 0
          ? math.min(origin.bottom, rect.bottom) - math.max(origin.top, rect.top)
          : math.min(origin.right, rect.right) - math.max(origin.left, rect.left);
      final minExtent = dx != 0
          ? math.min(origin.height, rect.height)
          : math.min(origin.width, rect.width);
      final projectionsOverlap = overlap >= 0.25 * minExtent;

      // Regra estrita: só conta quem está na MESMA linha (◀ ▶) ou na MESMA
      // coluna (▲ ▼). Se não houver ninguém alinhado naquela direção, o foco
      // não se move para outra direção (nada de diagonais).
      if (!projectionsOverlap) continue;

      // Mais próximo primeiro pela borda (itens encostados ganham); em empate,
      // vale a distância entre os centros (o vizinho da mesma coluna).
      final forwardGap = math.max(0.0, majorGap).toDouble();
      if (forwardGap < bestAlignedGap ||
          (forwardGap == bestAlignedGap && majorDelta < bestAlignedMajor)) {
        bestAligned = candidate;
        bestAlignedGap = forwardGap;
        bestAlignedMajor = majorDelta;
      }
    }

    return bestAligned;
  }

  static FocusScopeNode? _nearestFocusScope(FocusNode node) {
    FocusNode? ancestor = node.parent;
    while (ancestor != null) {
      if (ancestor is FocusScopeNode) return ancestor;
      ancestor = ancestor.parent;
    }
    return null;
  }

  static bool _isFocusableNode(FocusNode node, FocusNode current) {
    return node != current &&
        node is! FocusScopeNode &&
        node.canRequestFocus &&
        !node.skipTraversal &&
        node.context != null &&
        !_isOffstage(node.context!);
  }

  static bool _isOffstage(BuildContext context) {
    var offstage = false;
    context.visitAncestorElements((element) {
      final widget = element.widget;
      if (widget is Offstage && widget.offstage) {
        offstage = true;
        return false;
      }
      return true;
    });
    return offstage;
  }

  static bool _hasUsableBounds(Rect rect) =>
      rect.width > 1 &&
      rect.height > 1 &&
      rect.width < _maxFocusTargetExtent &&
      rect.height < _maxFocusTargetExtent;

  static (int, int)? _directionVector(LogicalKeyboardKey key) {
    if (key == LogicalKeyboardKey.arrowLeft) return (-1, 0);
    if (key == LogicalKeyboardKey.arrowRight) return (1, 0);
    if (key == LogicalKeyboardKey.arrowUp) return (0, -1);
    if (key == LogicalKeyboardKey.arrowDown) return (0, 1);
    return null;
  }

  static void _requestFocusAndReveal(FocusNode node, bool verticalMove) {
    node.requestFocus();
    if (TvDeviceLayout.isAndroidTv) {
      revealOnTv(node);
      return;
    }
    final targetContext = node.context;
    if (targetContext == null) return;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (node.context == null || !node.hasFocus) return;
      final targetRect = node.rect;
      final needsReveal = _ancestorScrollables(node.context!).any((scrollable) {
        final renderObject = scrollable.context.findRenderObject();
        if (renderObject is! RenderBox || !renderObject.hasSize) return false;
        final viewportRect = renderObject.localToGlobal(Offset.zero) & renderObject.size;
        return verticalMove
            ? targetRect.top < viewportRect.top || targetRect.bottom > viewportRect.bottom
            : targetRect.left < viewportRect.left || targetRect.right > viewportRect.right;
      });
      if (needsReveal) {
        Scrollable.ensureVisible(
          node.context!,
          alignment: 0.42,
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOutCubic,
        );
      }
    });
  }

  // Coalesce requests from traversal and widgets. Do not animate multiple
  // nested scrollables while the remote is repeating directional events.
  static final Set<FocusNode> _pendingTvReveal = <FocusNode>{};

  static void revealOnTv(FocusNode? node) {
    if (node == null || !_pendingTvReveal.add(node)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pendingTvReveal.remove(node);
      final context = node.context;
      if (context == null || !context.mounted || !node.hasPrimaryFocus) return;
      final target = node.rect;
      final clipped = _ancestorScrollables(context).any((scrollable) {
        final box = scrollable.context.findRenderObject();
        if (box is! RenderBox || !box.hasSize) return false;
        final viewport = MatrixUtils.transformRect(
          box.getTransformTo(null), Offset.zero & box.size,
        );
        final vertical = axisDirectionToAxis(scrollable.position.axisDirection) == Axis.vertical;
        return vertical
            ? target.top < viewport.top - 1 || target.bottom > viewport.bottom + 1
            : target.left < viewport.left - 1 || target.right > viewport.right + 1;
      });
      if (clipped) {
        Scrollable.ensureVisible(context,
          alignment: 0.42, duration: Duration.zero);
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// Lazy builders only mount nearby children. If no directional target exists
  /// in the focus tree, nudge the matching scroll axis by less than one item and
  /// focus the newly built nearest item after layout.
  static bool _scrollForNextLazyItem(
    FocusNode current,
    LogicalKeyboardKey direction,
    bool verticalMove,
  ) {
    final context = current.context;
    if (context == null) return false;

    final requestedAxis = _axisDirection(direction);
    if (requestedAxis == null) return false;

    for (final scrollable in _ancestorScrollables(context)) {
      final position = scrollable.position;
      final scrollsVertically = position.axisDirection == AxisDirection.down ||
          position.axisDirection == AxisDirection.up;
      if (scrollsVertically != verticalMove || !position.hasContentDimensions) {
        continue;
      }

      final renderBox = context.findRenderObject();
      final itemExtent = TvDeviceLayout.isAndroidTv && renderBox is RenderBox && renderBox.hasSize
          ? (verticalMove ? renderBox.size.height : renderBox.size.width)
          : (verticalMove ? current.rect.height : current.rect.width);
      final step = itemExtent.isFinite
          ? (itemExtent * 0.45).clamp(_scrollStepMin, _scrollStepMax).toDouble()
          : _scrollStepMin;
      final sameAsScrollDirection = position.axisDirection == requestedAxis;
      final offset = position.pixels + (sameAsScrollDirection ? step : -step);
      final target = offset.clamp(position.minScrollExtent, position.maxScrollExtent).toDouble();
      if ((target - position.pixels).abs() < 1) continue;

      position.jumpTo(target);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (current.context == null ||
            (TvDeviceLayout.isAndroidTv && !current.hasPrimaryFocus)) return;
        final vector = _directionVector(direction);
        if (vector == null) return;
        final next = _nearestCandidate(current, vector.$1, vector.$2);
        if (next != null) _requestFocusAndReveal(next, verticalMove);
      });
      return true;
    }
    return false;
  }

  static AxisDirection? _axisDirection(LogicalKeyboardKey key) {
    if (key == LogicalKeyboardKey.arrowLeft) return AxisDirection.left;
    if (key == LogicalKeyboardKey.arrowRight) return AxisDirection.right;
    if (key == LogicalKeyboardKey.arrowUp) return AxisDirection.up;
    if (key == LogicalKeyboardKey.arrowDown) return AxisDirection.down;
    return null;
  }

  static List<ScrollableState> _ancestorScrollables(BuildContext context) {
    final result = <ScrollableState>[];
    context.visitAncestorElements((element) {
      if (element.widget is Scrollable && element is StatefulElement) {
        final state = element.state;
        if (state is ScrollableState) result.add(state);
      }
      return true;
    });
    return result;
  }

  /// Foca the best visible widget inside a panel, useful for explicit entry
  /// points such as moving from the sidebar into the content area.
  static bool focusBestVisibleInNode(
    FocusNode panelNode,
    BuildContext context, {
    Offset? anchorCenter,
    double minRightX = 250.0,
  }) {
    final screen = TvDeviceLayout.fixedSidebar
        ? View.of(context).physicalSize / View.of(context).devicePixelRatio
        : MediaQuery.of(context).size;
    final allFocusable = panelNode.descendants
        .where((node) =>
            node is! FocusScopeNode &&
            node.canRequestFocus &&
            !node.skipTraversal &&
            node.context != null &&
            !_isOffstage(node.context!))
        .toList();

    if (allFocusable.isEmpty) return false;

    final visible = allFocusable.where((node) {
      final rect = node.rect;
      return _hasUsableBounds(rect) &&
          rect.bottom > 16 &&
          rect.top < screen.height - 16 &&
          rect.right > minRightX &&
          (!TvDeviceLayout.fixedSidebar || rect.left < screen.width);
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

  /// Focus the active item (or first eligible item) in the sidebar.
  static bool focusSidebar(FocusNode? preferredNode, FocusNode? sidebarPanelNode) {
    if (preferredNode != null &&
        preferredNode.context != null &&
        preferredNode.canRequestFocus) {
      preferredNode.requestFocus();
      return true;
    }
    if (sidebarPanelNode != null) {
      final first = sidebarPanelNode.descendants
          .where((node) =>
              node != sidebarPanelNode &&
              node.canRequestFocus &&
              !node.skipTraversal &&
              node.context != null &&
              !_isOffstage(node.context!))
          .firstOrNull;
      if (first != null) {
        first.requestFocus();
        return true;
      }
    }
    return false;
  }
}
