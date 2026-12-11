import 'dart:ui';
import 'package:flutter/material.dart';
import '../../core/models/user_profile_models.dart';
import '../../core/theme/apple_tv_theme.dart';

class GlassPillNav extends StatelessWidget {
  final List<String> tabs;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final VoidCallback onAddSource;
  final VoidCallback onOpenSearch;
  final VoidCallback onOpenProfiles;
  final UserProfile activeUser;

  const GlassPillNav({
    super.key,
    required this.tabs,
    required this.selectedIndex,
    required this.onSelected,
    required this.onAddSource,
    required this.onOpenSearch,
    required this.onOpenProfiles,
    required this.activeUser,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 36, vertical: 18),
      child: Row(
        children: [
          const Row(
            children: [
              Icon(Icons.tv_rounded, color: AppleTvColors.textPrimary, size: 25),
              SizedBox(width: 10),
              Text(
                'Nexo TV',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.5,
                  color: AppleTvColors.textPrimary,
                ),
              ),
            ],
          ),
          const Spacer(),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
              child: Container(
                padding: const EdgeInsets.all(5),
                decoration: BoxDecoration(
                  color: AppleTvColors.glassFill,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: AppleTvColors.glassBorder),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (int i = 0; i < tabs.length; i++)
                      _NavPillButton(
                        label: tabs[i],
                        selected: i == selectedIndex,
                        onTap: () => onSelected(i),
                      ),
                  ],
                ),
              ),
            ),
          ),
          const Spacer(),
          IconButton.filledTonal(
            tooltip: 'Busca Global',
            onPressed: onOpenSearch,
            style: IconButton.styleFrom(
              backgroundColor: AppleTvColors.glassFill,
              foregroundColor: AppleTvColors.textPrimary,
            ),
            icon: const Icon(Icons.search_rounded, size: 20),
          ),
          const SizedBox(width: 10),
          FilledButton.tonalIcon(
            onPressed: onAddSource,
            style: FilledButton.styleFrom(
              backgroundColor: AppleTvColors.glassFill,
              foregroundColor: AppleTvColors.textPrimary,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(999),
                side: const BorderSide(color: AppleTvColors.glassBorder),
              ),
            ),
            icon: const Icon(Icons.add_rounded, size: 18),
            label: const Text('IPTV'),
          ),
          const SizedBox(width: 10),
          InkWell(
            borderRadius: BorderRadius.circular(999),
            onTap: onOpenProfiles,
            child: Tooltip(
              message: 'Trocar Perfil (${activeUser.name})',
              child: CircleAvatar(
                radius: 18,
                backgroundColor: Color(activeUser.colorValue),
                child: Text(
                  activeUser.name.isNotEmpty ? activeUser.name[0].toUpperCase() : 'A',
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 14,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _NavPillButton extends StatefulWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _NavPillButton({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  State<_NavPillButton> createState() => _NavPillButtonState();
}

class _NavPillButtonState extends State<_NavPillButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final active = widget.selected || _focused;
    return Focus(
      onFocusChange: (v) => setState(() => _focused = v),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          decoration: BoxDecoration(
            color: widget.selected
                ? AppleTvColors.textPrimary
                : (_focused ? AppleTvColors.glassFillFocused : Colors.transparent),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            widget.label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: widget.selected
                  ? AppleTvColors.obsidian
                  : (active
                      ? AppleTvColors.textPrimary
                      : AppleTvColors.textSecondary),
            ),
          ),
        ),
      ),
    );
  }
}
