import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/models/user_profile_models.dart';
import '../../core/storage/playlist_repository.dart';
import '../../core/theme/apple_tv_theme.dart';

class ProfileSwitcherScreen extends ConsumerWidget {
  const ProfileSwitcherScreen({super.key});

  void _selectProfile(BuildContext context, WidgetRef ref, UserProfile profile) {
    if (!profile.hasPin) {
      ref.read(appStateProvider.notifier).selectUserProfile(profile.id);
      Navigator.of(context).pop();
      return;
    }

    final pinCtrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppleTvColors.cinemaSurface,
        title: Text('PIN Parental — ${profile.name}'),
        content: TextField(
          controller: pinCtrl,
          obscureText: true,
          maxLength: 4,
          keyboardType: TextInputType.number,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Digite o PIN de 4 dígitos'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
          FilledButton(
            onPressed: () {
              if (pinCtrl.text.trim() == profile.pinCode) {
                Navigator.pop(ctx);
                ref.read(appStateProvider.notifier).selectUserProfile(profile.id);
                Navigator.of(context).pop();
              } else {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('PIN incorreto.')),
                );
              }
            },
            child: const Text('Desbloquear'),
          ),
        ],
      ),
    );
  }

  void _showCreateProfileDialog(BuildContext context, WidgetRef ref) {
    final nameCtrl = TextEditingController();
    final pinCtrl = TextEditingController();
    bool isKids = false;
    int selectedColor = 0xFF0A84FF;
    const palette = [0xFF0A84FF, 0xFF30D158, 0xFFBF5AF2, 0xFFFF9F0A, 0xFFFF375F];

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          backgroundColor: AppleTvColors.cinemaSurface,
          title: const Text('Novo Perfil de Usuário'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(labelText: 'Nome do Perfil'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: pinCtrl,
                  obscureText: true,
                  maxLength: 4,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'PIN de 4 dígitos (opcional)',
                  ),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Perfil Infantil (Kids)'),
                  subtitle: const Text('Filtra categorias +18 / adultas automaticamente.'),
                  value: isKids,
                  onChanged: (v) => setLocal(() => isKids = v),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    for (final c in palette)
                      Padding(
                        padding: const EdgeInsets.only(right: 10),
                        child: GestureDetector(
                          onTap: () => setLocal(() => selectedColor = c),
                          child: CircleAvatar(
                            radius: 16,
                            backgroundColor: Color(c),
                            child: selectedColor == c
                                ? const Icon(Icons.check, size: 16, color: Colors.white)
                                : null,
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
            FilledButton(
              onPressed: () {
                final name = nameCtrl.text.trim();
                if (name.isEmpty) return;
                Navigator.pop(ctx);
                ref.read(appStateProvider.notifier).createUserProfile(
                      name: name,
                      colorValue: selectedColor,
                      isKids: isKids,
                      pinCode: pinCtrl.text.trim(),
                    );
                Navigator.of(context).pop();
              },
              child: const Text('Criar Perfil'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appState = ref.watch(appStateProvider);
    return Scaffold(
      backgroundColor: AppleTvColors.obsidian,
      body: Container(
        decoration: const BoxDecoration(
          gradient: RadialGradient(
            center: Alignment(0, -0.3),
            radius: 1.3,
            colors: [Color(0xFF19233D), AppleTvColors.obsidian],
          ),
        ),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Quem está assistindo?', style: Theme.of(context).textTheme.displayMedium),
              const SizedBox(height: 36),
              Wrap(
                spacing: 28,
                runSpacing: 24,
                alignment: WrapAlignment.center,
                children: [
                  for (final user in appState.userProfiles)
                    _ProfileAvatarTile(
                      profile: user,
                      active: user.id == appState.activeUserProfileId,
                      onTap: () => _selectProfile(context, ref, user),
                    ),
                  InkWell(
                    borderRadius: BorderRadius.circular(24),
                    onTap: () => _showCreateProfileDialog(context, ref),
                    child: Container(
                      width: 148,
                      height: 176,
                      decoration: BoxDecoration(
                        color: AppleTvColors.glassFill,
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(color: AppleTvColors.glassBorder),
                      ),
                      child: const Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.add_rounded, size: 44, color: Colors.white70),
                          SizedBox(height: 12),
                          Text('Adicionar', style: TextStyle(fontWeight: FontWeight.w600)),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 36),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Voltar'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ProfileAvatarTile extends StatefulWidget {
  final UserProfile profile;
  final bool active;
  final VoidCallback onTap;

  const _ProfileAvatarTile({
    required this.profile,
    required this.active,
    required this.onTap,
  });

  @override
  State<_ProfileAvatarTile> createState() => _ProfileAvatarTileState();
}

class _ProfileAvatarTileState extends State<_ProfileAvatarTile> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return Focus(
      onFocusChange: (v) => setState(() => _focused = v),
      child: InkWell(
        borderRadius: BorderRadius.circular(24),
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: _focused ? 1.08 : 1.0,
          duration: const Duration(milliseconds: 180),
          child: Container(
            width: 148,
            height: 176,
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: AppleTvColors.elevatedCard,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(
                color: _focused || widget.active
                    ? AppleTvColors.glassBorderFocused
                    : AppleTvColors.glassBorder,
                width: _focused || widget.active ? 2.2 : 1,
              ),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                CircleAvatar(
                  radius: 38,
                  backgroundColor: Color(widget.profile.colorValue),
                  child: Text(
                    widget.profile.name.isNotEmpty
                        ? widget.profile.name[0].toUpperCase()
                        : 'A',
                    style: const TextStyle(
                      fontSize: 30,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  widget.profile.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                Text(
                  widget.profile.isKids
                      ? 'Kids'
                      : (widget.profile.hasPin ? 'PIN Ativo' : 'Padrão'),
                  style: const TextStyle(fontSize: 11.5, color: AppleTvColors.textMuted),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
