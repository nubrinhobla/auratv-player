import 'dart:async';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../core/models/iptv_models.dart';
import '../../core/models/user_profile_models.dart';
import 'tv_focusable.dart';

class SidebarNavItem {
  final String label;
  final IconData icon;
  final int index;

  const SidebarNavItem(this.label, this.icon, this.index);
}

/// Barra lateral flutuante em vidro fosco idêntica ao Apple TV+ (tvOS 18)
/// com transferência determinística de foco para a direita (`onMoveRightToContent`).
class AppleTvSidebar extends StatefulWidget {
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

  const AppleTvSidebar({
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
  });

  @override
  State<AppleTvSidebar> createState() => _AppleTvSidebarState();
}

class _AppleTvSidebarState extends State<AppleTvSidebar> {
  late Timer _clockTimer;
  String _timeText = DateFormat('HH:mm').format(DateTime.now());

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
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.zero,
      child: ClipRRect(
        borderRadius: BorderRadius.zero,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 36, sigmaY: 36),
          child: Container(
            width: 186,
            decoration: const BoxDecoration(
              color: Color(0xF20D0D12),
              border: Border(right: BorderSide(color: Color(0x1FFFFFFF))),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 18, 14, 14),
                  child: Row(
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(12),
                          gradient: const LinearGradient(
                            colors: [Color(0xFFB58BFF), Color(0xFF6D43D8)],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                          boxShadow: const [
                            BoxShadow(color: Color(0x556D43D8), blurRadius: 16, offset: Offset(0, 5)),
                          ],
                        ),
                        child: const Icon(Icons.hub_rounded, size: 23, color: Colors.white),
                      ),
                      const SizedBox(width: 10),
                      const Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('NEXO', style: TextStyle(fontSize: 16, height: 1, fontWeight: FontWeight.w900, letterSpacing: 2.0, color: Colors.white)),
                          SizedBox(height: 4),
                          Text('ENTRETENIMENTO', style: TextStyle(fontSize: 8, fontWeight: FontWeight.w700, letterSpacing: 1.1, color: Color(0xFFB58BFF))),
                        ],
                      ),
                      const Spacer(),
                      Text(_timeText, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0x80FFFFFF))),
                    ],
                  ),
                ),
                _SidebarTile(
                  icon: Icons.search_rounded,
                  label: 'Buscar',
                  selected: false,
                  onTap: widget.onOpenSearch,
                  onMoveRight: widget.onMoveRightToContent,
                ),
                _SidebarTile(
                  icon: Icons.auto_awesome_rounded,
                  label: 'Perguntar',
                  selected: false,
                  onTap: widget.onOpenSearch,
                  onMoveRight: widget.onMoveRightToContent,
                ),
                const SizedBox(height: 5),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    children: [
                      for (final item in widget.items)
                        _SidebarTile(
                          icon: item.icon,
                          label: item.label,
                          selected: widget.selectedIndex == item.index,
                          autofocus: widget.selectedIndex == item.index,
                          key: ValueKey('sidebar_nav_${item.index}'),
                          focusNode: widget.itemFocusNodes[item.index] ??
                              (widget.selectedIndex == item.index ? widget.activeItemFocusNode : null),
                          onTap: () => widget.onSelected(item.index),
                          onMoveRight: widget.onMoveRightToContent,
                        ),
                      const _SidebarSectionDivider(),
                      const Padding(
                        padding: EdgeInsets.fromLTRB(14, 2, 14, 6),
                        child: Text(
                          'Canais & Listas',
                          style: TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.2,
                            color: Color(0x80FFFFFF),
                          ),
                        ),
                      ),
                      for (final prof in widget.playlists)
                        _SidebarTile(
                          icon: prof.type == 'xtream'
                              ? Icons.dns_rounded
                              : prof.type == 'stalker'
                                  ? Icons.router_rounded
                                  : Icons.playlist_play_rounded,
                          label: prof.name,
                          selected: false,
                          onTap: () => widget.onSelected(1),
                          onMoveRight: widget.onMoveRightToContent,
                        ),
                      _SidebarTile(
                        icon: Icons.add_circle_outline_rounded,
                        label: 'Adicionar IPTV',
                        selected: false,
                        onTap: widget.onAddSource,
                        onMoveRight: widget.onMoveRightToContent,
                      ),
                    ],
                  ),
                ),
                const _SidebarSectionDivider(),
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 2, 12, 2),
                  child: Text(
                    'ASSISTINDO COMO',
                    style: TextStyle(
                      fontSize: 8,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.9,
                      color: Color(0x66FFFFFF),
                    ),
                  ),
                ),
                _SidebarTile(
                  icon: Icons.person_rounded,
                  label: widget.activeUser.name,
                  selected: false,
                  onTap: widget.onOpenProfiles,
                  onMoveRight: widget.onMoveRightToContent,
                ),
                if (widget.playlists.isNotEmpty)
                  _SidebarTile(
                    icon: Icons.playlist_play_rounded,
                    label: widget.playlists.first.name,
                    selected: false,
                    onTap: widget.onAddSource,
                    onMoveRight: widget.onMoveRightToContent,
                  ),
                if (widget.onToggleBigPicture != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 4, 10, 4),
                    child: TvFocusable(
                      borderRadius: 13,
                      focusScale: 1.03,
                      onActivate: widget.onToggleBigPicture!,
                      onMoveRight: widget.onMoveRightToContent,
                      builder: (_, isFocused) => AnimatedContainer(
                        duration: const Duration(milliseconds: 140),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: isFocused
                              ? const Color(0xFFF5F5F7)
                              : (widget.bigPictureMode
                                  ? const Color(0x380A84FF)
                                  : const Color(0x1AFFFFFF)),
                          borderRadius: BorderRadius.circular(13),
                          border: Border.all(
                            color: widget.bigPictureMode
                                ? const Color(0xFF32D2FF)
                                : const Color(0x26FFFFFF),
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.tv_rounded,
                              size: 18,
                              color: isFocused
                                  ? const Color(0xFF111114)
                                  : (widget.bigPictureMode
                                      ? const Color(0xFF32D2FF)
                                      : Colors.white),
                            ),
                            const SizedBox(width: 9),
                            Expanded(
                              child: Text(
                                widget.bigPictureMode ? 'Modo TV: ATIVO' : 'Modo TV (Big Picture)',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w800,
                                  color: isFocused ? const Color(0xFF111114) : Colors.white,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                if (widget.onCollapse != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 4, 10, 12),
                    child: TvFocusable(
                      borderRadius: 12,
                      focusScale: 1.02,
                      onActivate: widget.onCollapse!,
                      onMoveRight: widget.onMoveRightToContent,
                      builder: (_, isFocused) => Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                        decoration: BoxDecoration(
                          color: isFocused ? const Color(0x26FFFFFF) : Colors.transparent,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.chevron_left_rounded,
                              size: 18,
                              color: isFocused ? Colors.white : const Color(0x99FFFFFF),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              'Recolher menu',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: isFocused ? FontWeight.w700 : FontWeight.w500,
                                color: isFocused ? Colors.white : const Color(0x99FFFFFF),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SidebarSectionDivider extends StatelessWidget {
  const _SidebarSectionDivider();

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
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

class _SidebarTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final bool autofocus;
  final FocusNode? focusNode;
  final VoidCallback onTap;
  final VoidCallback? onMoveRight;

  const _SidebarTile({
    super.key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.autofocus = false,
    this.focusNode,
    this.onMoveRight,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
      child: TvFocusable(
        focusNode: focusNode,
        autofocus: autofocus,
        borderRadius: 13,
        focusScale: 1.025,
        onActivate: onTap,
        onMoveRight: onMoveRight,
        builder: (_, isFocused) {
          final active = selected || isFocused;
          return AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
            decoration: BoxDecoration(
              color: selected ? const Color(0xFF35214E) : Colors.transparent,
              borderRadius: BorderRadius.circular(11),
              border: Border.all(
                color: isFocused
                    ? const Color(0xFFB58BFF)
                    : (selected ? const Color(0x557F55C8) : Colors.transparent),
                width: isFocused ? 1.5 : 1,
              ),
            ),
            child: Row(
              children: [
                Icon(
                  icon,
                  size: 17,
                  color: selected || isFocused ? const Color(0xFFD7B7FF) : const Color(0xFFAFAFB7),
                ),
                const SizedBox(width: 13),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                      color: const Color(0xEBFFFFFF),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
