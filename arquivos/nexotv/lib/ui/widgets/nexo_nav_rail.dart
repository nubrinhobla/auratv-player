import 'dart:async';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../core/models/iptv_models.dart';
import '../../core/models/user_profile_models.dart';
import 'apple_tv_sidebar.dart' show SidebarNavItem;
import 'tv_focusable.dart';
import '../../core/input/tv_device_layout.dart';

/// Barra de navegação global do Nexo TV no estilo Netflix / Prime Video.
///
/// - Na TV e no Windows ela fica SEMPRE visível como uma faixa de ícones.
/// - Quando o foco do controle entra nela, abre mostrando os nomes das seções.
/// - Quando o foco volta para o conteúdo, recolhe de novo.
/// - No celular (`alwaysExpanded`), funciona como menu sobreposto, sempre aberto.
///
/// Não usa `autofocus` de propósito: o foco inicial é decidido pelo HomeShell,
/// então a barra nunca "rouba" o foco de uma tela que acabou de abrir.
class NexoNavRail extends StatefulWidget {
  static const double collapsedWidth = 84;
  static const double expandedWidth = 268;
  static const double pinnedWidth = 220;

  final List<SidebarNavItem> items;
  final int selectedIndex;
  final Map<int, FocusNode> itemFocusNodes;
  final ValueChanged<int> onSelected;
  final UserProfile activeUser;
  final List<PlaylistProfile> playlists;
  final VoidCallback onOpenProfiles;
  final VoidCallback onOpenSearch;
  final VoidCallback onAddSource;
  final VoidCallback? onCollapse;
  final FocusNode? activeItemFocusNode;
  final VoidCallback? onMoveRightToContent;
  final bool bigPictureMode;
  final VoidCallback? onToggleBigPicture;
  final bool alwaysExpanded;
  final bool pinned;
  final ValueChanged<bool>? onExpandedChanged;
  final Color? accentColor;

  const NexoNavRail({
    super.key,
    required this.items,
    required this.selectedIndex,
    required this.itemFocusNodes,
    required this.onSelected,
    required this.activeUser,
    required this.playlists,
    required this.onOpenProfiles,
    required this.onOpenSearch,
    required this.onAddSource,
    this.onCollapse,
    this.activeItemFocusNode,
    this.onMoveRightToContent,
    this.bigPictureMode = false,
    this.onToggleBigPicture,
    this.alwaysExpanded = false,
    this.pinned = false,
    this.onExpandedChanged,
    this.accentColor,
  });

  @override
  State<NexoNavRail> createState() => _NexoNavRailState();
}

class _NexoNavRailState extends State<NexoNavRail> {
  final FocusNode _rootNode = FocusNode(debugLabel: 'nexo_nav_rail');
  bool _focused = false;
  bool _hovered = false;
  late final Timer _clockTimer;
  String _timeText = DateFormat('HH:mm').format(DateTime.now());

  bool get _open => widget.pinned || widget.alwaysExpanded || _focused || _hovered;

  @override
  void initState() {
    super.initState();
    _clockTimer = Timer.periodic(const Duration(seconds: 20), (_) {
      if (mounted) {
        setState(() => _timeText = DateFormat('HH:mm').format(DateTime.now()));
      }
    });
  }

  @override
  void dispose() {
    _clockTimer.cancel();
    _rootNode.dispose();
    super.dispose();
  }

  void _setFocused(bool value) {
    if (_focused == value) return;
    final wasOpen = _open;
    setState(() => _focused = value);
    if (wasOpen != _open) widget.onExpandedChanged?.call(_open);
  }

  void _setHovered(bool value) {
    if (_hovered == value) return;
    final wasOpen = _open;
    setState(() => _hovered = value);
    if (wasOpen != _open) widget.onExpandedChanged?.call(_open);
  }

  @override
  Widget build(BuildContext context) {
    const solid = Color(0xF20D0D12);

    return Focus(
      focusNode: _rootNode,
      skipTraversal: true,
      onFocusChange: _setFocused,
      child: MouseRegion(
        onEnter: (_) => _setHovered(true),
        onExit: (_) => _setHovered(false),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          width: widget.pinned ? NexoNavRail.pinnedWidth : (_open ? NexoNavRail.expandedWidth : NexoNavRail.collapsedWidth),
          decoration: BoxDecoration(
            color: widget.pinned ? const Color(0xFF0D0D12) : null,
            gradient: widget.pinned ? null : LinearGradient(
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
              colors: _open
                  ? const [solid, solid, Color(0x000D0D12)]
                  : const [Color(0xE6000000), Color(0x99000000), Color(0x00000000)],
              stops: _open ? const [0.0, 0.88, 1.0] : const [0.0, 0.62, 1.0],
            ),
          ),
          child: ClipRect(
            // O conteúdo interno tem largura fixa (aberto) e é só recortado
            // quando recolhido: nada "quebra" de lugar durante a animação.
            child: OverflowBox(
              alignment: Alignment.centerLeft,
              minWidth: widget.pinned ? NexoNavRail.pinnedWidth : NexoNavRail.expandedWidth,
              maxWidth: widget.pinned ? NexoNavRail.pinnedWidth : NexoNavRail.expandedWidth,
              child: SafeArea(
                child: widget.pinned
                    ? SingleChildScrollView(child: _railContents())
                    : _railContents(),
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _menuItems() => [
                          for (final item in widget.items)
                            _buildTile(
                              key: ValueKey('sidebar_nav_${item.index}'),
                              icon: item.icon,
                              label: item.label,
                              selected: widget.selectedIndex == item.index,
                              focusNode: widget.itemFocusNodes[item.index] ??
                                  (widget.selectedIndex == item.index
                                      ? widget.activeItemFocusNode
                                      : null),
                              onTap: () => widget.onSelected(item.index),
                            ),
                          if (_open) ...[
                            const _RailDivider(),
                            const Padding(
                              padding: EdgeInsets.fromLTRB(26, 2, 14, 6),
                              child: Text(
                                'CANAIS & LISTAS',
                                style: TextStyle(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.9,
                                  color: Color(0x80FFFFFF),
                                ),
                              ),
                            ),
                            for (final prof in widget.playlists)
                              _buildTile(
                                icon: prof.type == 'xtream'
                                    ? Icons.dns_rounded
                                    : prof.type == 'stalker'
                                        ? Icons.router_rounded
                                        : Icons.playlist_play_rounded,
                                label: prof.name,
                                onTap: () => widget.onSelected(1),
                              ),
                            _buildTile(
                              icon: Icons.add_circle_outline_rounded,
                              label: 'Adicionar IPTV',
                              onTap: widget.onAddSource,
                            ),
                          ],
      ];

  Widget _railContents() => Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildHeader(),
                    _buildTile(
                      icon: Icons.search_rounded,
                      label: 'Buscar',
                      onTap: widget.onOpenSearch,
                    ),
                    _buildTile(
                      icon: Icons.auto_awesome_rounded,
                      label: 'Perguntar',
                      onTap: widget.onOpenSearch,
                    ),
                    const SizedBox(height: 6),
                    if (widget.pinned)
                      ..._menuItems()
                    else
                      Expanded(
                        child: ListView(
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          children: _menuItems(),
                        ),
                      ),
                    if (_open) ...[
                      const _RailDivider(),
                      const Padding(
                        padding: EdgeInsets.fromLTRB(26, 2, 14, 4),
                        child: Text(
                          'ASSISTINDO COMO',
                          style: TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.9,
                            color: Color(0x66FFFFFF),
                          ),
                        ),
                      ),
                      _buildTile(
                        icon: Icons.person_rounded,
                        label: widget.activeUser.name,
                        onTap: widget.onOpenProfiles,
                      ),
                      if (widget.playlists.isNotEmpty)
                        _buildTile(
                          icon: Icons.playlist_play_rounded,
                          label: widget.playlists.first.name,
                          onTap: widget.onAddSource,
                        ),
                      if (widget.onToggleBigPicture != null)
                        _buildTile(
                          icon: Icons.tv_rounded,
                          label: widget.bigPictureMode
                              ? 'Modo TV: ATIVO'
                              : 'Modo TV (Big Picture)',
                          selected: widget.bigPictureMode,
                          onTap: widget.onToggleBigPicture!,
                        ),
                      if (widget.onCollapse != null)
                        _buildTile(
                          icon: Icons.chevron_left_rounded,
                          label: 'Recolher menu',
                          onTap: widget.onCollapse!,
                        ),
                    ],
                    const SizedBox(height: 12),
                  ],
                );

  Widget _buildHeader() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 16, 12, 12),
      child: Row(
        children: [
          SizedBox(
            width: widget.pinned ? 40 : NexoNavRail.collapsedWidth - 24,
            child: Center(
              child: Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  gradient: const LinearGradient(
                    colors: [Color(0xFFB58BFF), Color(0xFF6D43D8)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x556D43D8),
                      blurRadius: 16,
                      offset: Offset(0, 5),
                    ),
                  ],
                ),
                child: const Icon(Icons.hub_rounded, size: 23, color: Colors.white),
              ),
            ),
          ),
          Expanded(
            child: AnimatedOpacity(
              opacity: _open ? 1 : 0,
              duration: const Duration(milliseconds: 140),
              child: const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'NEXO',
                    style: TextStyle(
                      fontSize: 16,
                      height: 1,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 2.0,
                      color: Colors.white,
                    ),
                  ),
                  SizedBox(height: 4),
                  Text(
                    'ENTRETENIMENTO',
                    style: TextStyle(
                      fontSize: 8,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.1,
                      color: Color(0xFFB58BFF),
                    ),
                  ),
                ],
              ),
            ),
          ),
          AnimatedOpacity(
            opacity: _open ? 1 : 0,
            duration: const Duration(milliseconds: 140),
            child: Text(
              _timeText,
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: Color(0x80FFFFFF),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTile({
    Key? key,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool selected = false,
    FocusNode? focusNode,
  }) {
    final accent = widget.accentColor ?? const Color(0xFFB58BFF);
    return Padding(
      key: key,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
      child: TvFocusable(
        focusNode: focusNode,
        borderRadius: 12,
        focusScale: 1.0,
        focusBorderWidth: 0,
        showFocusGlow: false,
        onActivate: onTap,
        onMoveRight: widget.onMoveRightToContent,
        prioritizeDirectionalCallbacks: widget.pinned || TvDeviceLayout.isAndroidTv,
        builder: (_, isFocused) {
          final active = selected || isFocused;
          return AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            height: widget.pinned ? 38 : 46,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              color: isFocused
                  ? accent.withValues(alpha: 0.28)
                  : (selected ? accent.withValues(alpha: 0.16) : Colors.transparent),
              border: Border.all(
                color: isFocused
                    ? accent
                    : (selected ? accent.withValues(alpha: 0.45) : Colors.transparent),
                width: isFocused ? 1.5 : 1,
              ),
            ),
            child: Stack(
              children: [
                // Marcador da seção atual (aparece mesmo com a barra recolhida).
                Positioned(
                  left: 0,
                  top: 12,
                  bottom: 12,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    width: 4,
                    decoration: BoxDecoration(
                      color: selected ? accent : Colors.transparent,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
                Row(
                  children: [
                    SizedBox(
                      width: widget.pinned ? 40 : NexoNavRail.collapsedWidth - 24,
                      child: Center(
                        child: Icon(
                          icon,
                          size: 22,
                          color: active ? accent : const Color(0xFFAFAFB7),
                        ),
                      ),
                    ),
                    Expanded(
                      child: AnimatedOpacity(
                        opacity: _open ? 1 : 0,
                        duration: const Duration(milliseconds: 140),
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                            color: const Color(0xEBFFFFFF),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _RailDivider extends StatelessWidget {
  const _RailDivider();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(26, 8, 26, 8),
      child: Container(
        height: 1,
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            colors: [
              Color(0x002A2633),
              Color(0x665D4A78),
              Color(0x44B58BFF),
              Color(0x665D4A78),
              Color(0x002A2633),
            ],
            stops: [0, 0.2, 0.5, 0.8, 1],
          ),
        ),
      ),
    );
  }
}
