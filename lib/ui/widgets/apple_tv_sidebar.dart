import 'dart:async';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import '../../core/models/iptv_models.dart';
import '../../core/models/user_profile_models.dart';
import '../../core/theme/apple_tv_theme.dart';

class SidebarNavItem {
  final String label;
  final IconData icon;
  final int index;

  const SidebarNavItem(this.label, this.icon, this.index);
}

/// Barra lateral flutuante em vidro fosco idêntica ao Apple TV+ (tvOS 18):
/// - Topo: Avatar do perfil + Nome + Relógio ao vivo (ex: 13:24)
/// - Itens principais com pílula branca sólida (#F5F5F7) no item ativo/focado
/// - Seção inferior "Fontes & Listas" com as listas IPTV adicionadas + botão Adicionar
class AppleTvSidebar extends StatefulWidget {
  final List<SidebarNavItem> items;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final UserProfile activeUser;
  final List<PlaylistProfile> playlists;
  final VoidCallback onOpenProfiles;
  final VoidCallback onOpenSearch;
  final VoidCallback onAddSource;
  final VoidCallback? onCollapse;

  const AppleTvSidebar({
    super.key,
    required this.items,
    required this.selectedIndex,
    required this.onSelected,
    required this.activeUser,
    required this.playlists,
    required this.onOpenProfiles,
    required this.onOpenSearch,
    required this.onAddSource,
    this.onCollapse,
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
      padding: const EdgeInsets.fromLTRB(18, 18, 0, 18),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(26),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 36, sigmaY: 36),
          child: Container(
            width: 248,
            decoration: BoxDecoration(
              color: const Color(0xBD1A1A1E),
              borderRadius: BorderRadius.circular(26),
              border: Border.all(color: const Color(0x26FFFFFF), width: 1),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.55),
                  blurRadius: 32,
                  offset: const Offset(6, 10),
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // User Header + Live Clock (exact Apple TV+ top bar)
                InkWell(
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
                  onTap: widget.onOpenProfiles,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 18, 18, 14),
                    child: Row(
                      children: [
                        CircleAvatar(
                          radius: 17,
                          backgroundColor: Color(widget.activeUser.colorValue),
                          child: Text(
                            widget.activeUser.name.isNotEmpty
                                ? widget.activeUser.name[0].toUpperCase()
                                : 'A',
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                            ),
                          ),
                        ),
                        const SizedBox(width: 11),
                        Expanded(
                          child: Text(
                            widget.activeUser.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFFF5F5F7),
                            ),
                          ),
                        ),
                        Text(
                          _timeText,
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w500,
                            color: Color(0x99FFFFFF),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                // Search item at top (exact Apple TV+ order)
                _SidebarTile(
                  icon: Icons.search_rounded,
                  label: 'Buscar',
                  selected: false,
                  onTap: widget.onOpenSearch,
                ),
                const SizedBox(height: 4),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    children: [
                      for (final item in widget.items)
                        _SidebarTile(
                          icon: item.icon,
                          label: item.label,
                          selected: widget.selectedIndex == item.index,
                          onTap: () => widget.onSelected(item.index),
                        ),
                      const Padding(
                        padding: EdgeInsets.fromLTRB(18, 22, 18, 8),
                        child: Text(
                          'Canais & Listas',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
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
                        ),
                      _SidebarTile(
                        icon: Icons.add_circle_outline_rounded,
                        label: 'Adicionar IPTV',
                        selected: false,
                        onTap: widget.onAddSource,
                      ),
                    ],
                  ),
                ),
                if (widget.onCollapse != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                    child: TextButton.icon(
                      onPressed: widget.onCollapse,
                      style: TextButton.styleFrom(
                        foregroundColor: const Color(0x99FFFFFF),
                      ),
                      icon: const Icon(Icons.chevron_left_rounded, size: 18),
                      label: const Text('Recolher menu', style: TextStyle(fontSize: 12.5)),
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

class _SidebarTile extends StatefulWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _SidebarTile({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  State<_SidebarTile> createState() => _SidebarTileState();
}

class _SidebarTileState extends State<_SidebarTile> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final active = widget.selected || _focused;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
      child: FocusableActionDetector(
        onShowFocusHighlight: (v) {
          setState(() => _focused = v);
          if (v) {
            Scrollable.ensureVisible(
              context,
              alignment: 0.4,
              duration: const Duration(milliseconds: 170),
            );
          }
        },
        onShowHoverHighlight: (v) => setState(() => _hovered = v),
        shortcuts: const <ShortcutActivator, Intent>{
          SingleActivator(LogicalKeyboardKey.select): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(),
        },
        actions: <Type, Action<Intent>>{
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              widget.onTap();
              return null;
            },
          ),
        },
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            decoration: BoxDecoration(
              color: active
                  ? const Color(0xFFF5F5F7)
                  : (_hovered ? const Color(0x1EFFFFFF) : Colors.transparent),
              borderRadius: BorderRadius.circular(13),
            ),
            child: Row(
              children: [
                Icon(
                  widget.icon,
                  size: 20,
                  color: active ? const Color(0xFF111114) : const Color(0xD8FFFFFF),
                ),
                const SizedBox(width: 13),
                Expanded(
                  child: Text(
                    widget.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                      color: active ? const Color(0xFF111114) : const Color(0xEBFFFFFF),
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
