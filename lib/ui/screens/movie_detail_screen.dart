import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/models/iptv_models.dart';
import '../../core/storage/playlist_repository.dart';
import '../../core/theme/apple_tv_theme.dart';
import 'cinema_player_screen.dart';

/// Tela de Detalhes do Filme estilo Apple TV+:
/// - Informações completas, capa/backdrop em tela cheia e badges 4K/HDR/Áudio
/// - Botão Favorito
/// - Seletor de idioma preferido de Áudio e Legenda antes de iniciar
/// - Seletor automático de OUTRAS VERSÕES do mesmo filme presentes em qualquer categoria da lista
class MovieDetailScreen extends ConsumerStatefulWidget {
  final IptvItem movie;

  const MovieDetailScreen({super.key, required this.movie});

  @override
  ConsumerState<MovieDetailScreen> createState() => _MovieDetailScreenState();
}

class _MovieDetailScreenState extends ConsumerState<MovieDetailScreen> {
  late IptvItem _selectedVariant;
  String _preferredAudioLang = 'Automático';
  String _preferredSubLang = 'Desativadas';

  static const _audioOptions = ['Automático', 'Português (BR)', 'Inglês (Original)', 'Espanhol'];
  static const _subOptions = ['Desativadas', 'Português (BR)', 'Inglês', 'Espanhol'];

  @override
  void initState() {
    super.initState();
    _selectedVariant = widget.movie;
  }

  void _startPlayback() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => CinemaPlayerScreen(
          item: _selectedVariant,
          preferredAudioLang: _preferredAudioLang,
          preferredSubtitleLang: _preferredSubLang,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final appState = ref.watch(appStateProvider);
    final variants = ref.read(appStateProvider.notifier).findMovieVariants(widget.movie);
    final isFav = appState.activeUser.favoriteIds.contains(_selectedVariant.id);
    final progress = appState.activeUser.watchHistory[_selectedVariant.id];
    final bgUrl = _selectedVariant.backdropUrl ?? _selectedVariant.logoUrl;

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          // Full-bleed backdrop
          if (bgUrl != null && bgUrl.isNotEmpty)
            Image.network(
              bgUrl,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => const SizedBox.shrink(),
            ),
          Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0x99000000), Color(0xBB07080C), Color(0xF8050608)],
              ),
            ),
          ),
          SafeArea(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(52, 24, 52, 56),
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: IconButton.filledTonal(
                    onPressed: () => Navigator.of(context).pop(),
                    style: IconButton.styleFrom(
                      backgroundColor: Colors.white12,
                      foregroundColor: Colors.white,
                    ),
                    icon: const Icon(Icons.arrow_back_rounded),
                  ),
                ),
                const SizedBox(height: 28),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Poster vertical do filme
                    ClipRRect(
                      borderRadius: BorderRadius.circular(18),
                      child: Container(
                        width: 230,
                        height: 336,
                        color: const Color(0xFF1A1C24),
                        child: _selectedVariant.logoUrl != null &&
                                _selectedVariant.logoUrl!.isNotEmpty
                            ? Image.network(
                                _selectedVariant.logoUrl!,
                                fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) => const Icon(
                                  Icons.movie_rounded,
                                  size: 64,
                                  color: Colors.white24,
                                ),
                              )
                            : const Icon(Icons.movie_rounded, size: 64, color: Colors.white24),
                      ),
                    ),
                    const SizedBox(width: 36),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              _DetailBadge(_selectedVariant.groupTitle, AppleTvColors.accentBlue),
                              for (final b in _selectedVariant.qualityBadges)
                                _DetailBadge(
                                  b,
                                  b.contains('Vision')
                                      ? AppleTvColors.dolbyGold
                                      : b.contains('Atmos')
                                          ? AppleTvColors.atmosPurple
                                          : const Color(0x33FFFFFF),
                                ),
                            ],
                          ),
                          const SizedBox(height: 14),
                          Text(
                            _selectedVariant.title,
                            style: const TextStyle(
                              fontSize: 40,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -1.1,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            _selectedVariant.synopsis ??
                                'Disponível para reprodução imediata em qualidade nativa no motor GPU do AuraTV.',
                            style: const TextStyle(
                              fontSize: 15,
                              height: 1.5,
                              color: Color(0xCCFFFFFF),
                            ),
                          ),
                          const SizedBox(height: 26),
                          // Ações principais (Reproduzir + Favorito)
                          Row(
                            children: [
                              FilledButton.icon(
                                autofocus: true,
                                onPressed: _startPlayback,
                                style: FilledButton.styleFrom(
                                  backgroundColor: const Color(0xFFF5F5F7),
                                  foregroundColor: const Color(0xFF111114),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 30,
                                    vertical: 17,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(13),
                                  ),
                                ),
                                icon: const Icon(Icons.play_arrow_rounded, size: 24),
                                label: Text(
                                  progress != null && progress.isResumable
                                      ? 'Retomar Filme'
                                      : 'Reproduzir Filme',
                                  style: const TextStyle(
                                    fontSize: 15.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 14),
                              OutlinedButton.icon(
                                onPressed: () => ref
                                    .read(appStateProvider.notifier)
                                    .toggleFavorite(_selectedVariant.id),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: Colors.white,
                                  side: BorderSide(
                                    color: isFav ? AppleTvColors.liveRed : Colors.white30,
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 22,
                                    vertical: 17,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(13),
                                  ),
                                ),
                                icon: Icon(
                                  isFav ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                                  color: isFav ? AppleTvColors.liveRed : Colors.white,
                                ),
                                label: Text(
                                  isFav ? 'Nos Favoritos' : 'Favoritar',
                                  style: const TextStyle(fontWeight: FontWeight.w600),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 28),
                          // Preferências de Áudio & Legenda antes de iniciar
                          ClipRRect(
                            borderRadius: BorderRadius.circular(18),
                            child: BackdropFilter(
                              filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                              child: Container(
                                padding: const EdgeInsets.all(18),
                                decoration: BoxDecoration(
                                  color: const Color(0x28FFFFFF),
                                  borderRadius: BorderRadius.circular(18),
                                  border: Border.all(color: const Color(0x24FFFFFF)),
                                ),
                                child: Wrap(
                                  spacing: 28,
                                  runSpacing: 14,
                                  children: [
                                    _PreferenceDropdown(
                                      icon: Icons.surround_sound_rounded,
                                      label: 'Idioma de Áudio',
                                      value: _preferredAudioLang,
                                      options: _audioOptions,
                                      onChanged: (v) => setState(() => _preferredAudioLang = v),
                                    ),
                                    _PreferenceDropdown(
                                      icon: Icons.closed_caption_rounded,
                                      label: 'Idioma de Legenda',
                                      value: _preferredSubLang,
                                      options: _subOptions,
                                      onChanged: (v) => setState(() => _preferredSubLang = v),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),

                // OUTRAS VERSÕES / FORMATOS DO MESMO FILME NA LISTA
                const SizedBox(height: 38),
                Text(
                  variants.length > 1
                      ? 'Outras versões disponíveis na sua lista (${variants.length})'
                      : 'Versão disponível na lista',
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFFF5F5F7),
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    for (final variant in variants)
                      InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () => setState(() => _selectedVariant = variant),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 160),
                          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                          decoration: BoxDecoration(
                            color: variant.id == _selectedVariant.id
                                ? const Color(0xFFF5F5F7)
                                : const Color(0xFF1A1C24),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: variant.id == _selectedVariant.id
                                  ? Colors.white
                                  : const Color(0x26FFFFFF),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                variant.title,
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  color: variant.id == _selectedVariant.id
                                      ? const Color(0xFF111114)
                                      : Colors.white,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '${variant.groupTitle}${variant.qualityBadges.isNotEmpty ? ' • ${variant.qualityBadges.join(' · ')}' : ''}',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: variant.id == _selectedVariant.id
                                      ? const Color(0xAA111114)
                                      : Colors.white60,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DetailBadge extends StatelessWidget {
  final String text;
  final Color color;
  const _DetailBadge(this.text, this.color);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(7),
      ),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          color: Colors.white,
        ),
      ),
    );
  }
}

class _PreferenceDropdown extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final List<String> options;
  final ValueChanged<String> onChanged;

  const _PreferenceDropdown({
    required this.icon,
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 20, color: Colors.white70),
        const SizedBox(width: 10),
        Text(
          '$label:',
          style: const TextStyle(fontSize: 13.5, color: Colors.white70),
        ),
        const SizedBox(width: 10),
        DropdownButtonHideUnderline(
          child: DropdownButton<String>(
            value: value,
            dropdownColor: const Color(0xFF1C1C1E),
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: Colors.white,
            ),
            items: [
              for (final opt in options)
                DropdownMenuItem(value: opt, child: Text(opt)),
            ],
            onChanged: (v) {
              if (v != null) onChanged(v);
            },
          ),
        ),
      ],
    );
  }
}
