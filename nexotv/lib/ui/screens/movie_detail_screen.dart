import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/models/iptv_models.dart';
import '../../core/storage/playlist_repository.dart';
import '../../core/theme/apple_tv_theme.dart';
import '../widgets/apple_tv_focus_card.dart';
import '../widgets/cast_carousel.dart';
import '../widgets/tv_focusable.dart';
import 'cinema_player_screen.dart';

/// Tela de Detalhes do Filme estilo Apple TV+ (100% operável por controle remoto):
/// - Informações completas, capa/backdrop em tela cheia e badges 4K/HDR/Áudio
/// - Botões Reproduzir + Favorito com foco de alto contraste
/// - Seletores de Áudio e Legenda clicáveis/cicláveis por controle remoto (com modal TV)
/// - Seletor automático de OUTRAS VERSÕES do mesmo filme com TvFocusable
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
  bool _loadingSynopsis = false;

  static const _audioOptions = ['Automático', 'Português (BR)', 'Inglês (Original)', 'Espanhol'];
  static const _subOptions = ['Desativadas', 'Português (BR)', 'Inglês', 'Espanhol'];

  @override
  void initState() {
    super.initState();
    _selectedVariant = widget.movie;
    _fetchSynopsis();
  }

  Future<void> _fetchSynopsis() async {
    if (_selectedVariant.synopsis != null && _selectedVariant.synopsis!.trim().length > 20) {
      return;
    }
    setState(() => _loadingSynopsis = true);
    final enriched = await ref
        .read(appStateProvider.notifier)
        .loadMovieDetailsIfNeeded(_selectedVariant);
    if (mounted) {
      setState(() {
        _selectedVariant = enriched;
        _loadingSynopsis = false;
      });
    }
  }

  void _startPlayback({bool startFromBeginning = false}) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => CinemaPlayerScreen(
          item: _selectedVariant,
          preferredAudioLang: _preferredAudioLang,
          preferredSubtitleLang: _preferredSubLang,
          startFromBeginning: startFromBeginning,
        ),
      ),
    );
  }

  Future<void> _pickOption({
    required String title,
    required List<String> options,
    required String current,
    required ValueChanged<String> onSelected,
  }) async {
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF181A22),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        title: Text(title),
        content: SizedBox(
          width: 360,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (int i = 0; i < options.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: TvFocusable(
                    autofocus: options[i] == current,
                    borderRadius: 12,
                    focusScale: 1.03,
                    onActivate: () {
                      onSelected(options[i]);
                      Navigator.pop(ctx);
                    },
                    builder: (_, focused) => Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                      decoration: BoxDecoration(
                        color: focused
                            ? const Color(0xFFF5F5F7)
                            : (options[i] == current
                                ? const Color(0x330A84FF)
                                : const Color(0x18FFFFFF)),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              options[i],
                              style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w700,
                                color: focused ? const Color(0xFF111114) : Colors.white,
                              ),
                            ),
                          ),
                          if (options[i] == current)
                            Icon(
                              Icons.check_circle_rounded,
                              size: 19,
                              color: focused ? AppleTvColors.accentBlue : AppleTvColors.hdrCyan,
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
    );
  }

  @override
  Widget build(BuildContext context) {
    final appState = ref.watch(appStateProvider);
    final variants = ref.read(appStateProvider.notifier).findMovieVariants(widget.movie);
    final isFav = appState.activeUser.favoriteIds.contains(_selectedVariant.id);
    final progress = appState.activeUser.watchHistory[_selectedVariant.id];
    final bgUrl = _selectedVariant.backdropUrl ?? _selectedVariant.logoUrl;
    final variantIds = variants.map((item) => item.id).toSet();
    final similarTitles = appState.visibleItems
        .where((item) =>
            item.contentType == MediaContentType.movie &&
            !variantIds.contains(item.id) &&
            item.groupTitle.trim().toLowerCase() ==
                _selectedVariant.groupTitle.trim().toLowerCase())
        .toList()
      ..sort((a, b) {
        final ratingOrder = b.rating.compareTo(a.rating);
        return ratingOrder != 0
            ? ratingOrder
            : b.addedTimestamp.compareTo(a.addedTimestamp);
      });
    final selectedCredits = {
      ..._selectedVariant.castNames.map((name) => name.trim().toLowerCase()),
      if (_selectedVariant.director?.trim().isNotEmpty == true)
        _selectedVariant.director!.trim().toLowerCase(),
    };
    final recommendations = appState.visibleItems
        .where((item) =>
            item.contentType == MediaContentType.movie &&
            !variantIds.contains(item.id) &&
            !similarTitles.any((similar) => similar.id == item.id) &&
            selectedCredits.isNotEmpty &&
            (item.director?.trim().isNotEmpty == true &&
                selectedCredits.contains(item.director!.trim().toLowerCase()) ||
                item.castNames.any((name) =>
                    selectedCredits.contains(name.trim().toLowerCase()))))
        .toList()
      ..sort((a, b) => b.rating.compareTo(a.rating));

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.of(context).pop(),
        const SingleActivator(LogicalKeyboardKey.goBack): () => Navigator.of(context).pop(),
        const SingleActivator(LogicalKeyboardKey.gameButtonB): () => Navigator.of(context).pop(),
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          fit: StackFit.expand,
          children: [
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
              child: FocusTraversalGroup(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(52, 24, 52, 56),
                  children: [
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TvFocusable(
                        borderRadius: 12,
                        focusScale: 1.05,
                        onActivate: () => Navigator.of(context).pop(),
                        builder: (_, focused) => Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          decoration: BoxDecoration(
                            color: focused ? const Color(0xFFF5F5F7) : Colors.white12,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.arrow_back_rounded,
                                size: 20,
                                color: focused ? const Color(0xFF111114) : Colors.white,
                              ),
                              const SizedBox(width: 8),
                              Text(
                                'Voltar',
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: focused ? const Color(0xFF111114) : Colors.white,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 28),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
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
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.all(16),
                                decoration: BoxDecoration(
                                  color: const Color(0x22FFFFFF),
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(color: const Color(0x24FFFFFF)),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        const Text(
                                          'SINOPSE',
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w800,
                                            letterSpacing: 0.9,
                                            color: AppleTvColors.hdrCyan,
                                          ),
                                        ),
                                        if (_loadingSynopsis) ...[
                                          const SizedBox(width: 10),
                                          const SizedBox(
                                            width: 12,
                                            height: 12,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                              color: AppleTvColors.hdrCyan,
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                    const SizedBox(height: 8),
                                    Text(
                                      (_selectedVariant.synopsis != null &&
                                              _selectedVariant.synopsis!.trim().isNotEmpty)
                                          ? _selectedVariant.synopsis!
                                          : 'Sinopse não informada pelo provedor IPTV para este título.',
                                      style: const TextStyle(
                                        fontSize: 14.5,
                                        height: 1.5,
                                        color: Color(0xE6FFFFFF),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (_selectedVariant.director?.trim().isNotEmpty == true) ...[
                                const SizedBox(height: 14),
                                Text.rich(
                                  TextSpan(
                                    children: [
                                      const TextSpan(
                                        text: 'Diretor: ',
                                        style: TextStyle(
                                          color: Colors.white60,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      TextSpan(
                                        text: _selectedVariant.director!.trim(),
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ],
                                  ),
                                  style: const TextStyle(fontSize: 13),
                                ),
                              ],
                              if (progress != null && (progress.isResumable || progress.isCompleted)) ...[
                                const SizedBox(height: 16),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                  decoration: BoxDecoration(
                                    color: const Color(0x1EFFFFFF),
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: progress.isCompleted
                                          ? const Color(0x6630D158)
                                          : const Color(0x550A84FF),
                                    ),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            progress.isCompleted
                                                ? Icons.check_circle_rounded
                                                : Icons.history_rounded,
                                            size: 16,
                                            color: progress.isCompleted
                                                ? const Color(0xFF30D158)
                                                : AppleTvColors.hdrCyan,
                                          ),
                                          const SizedBox(width: 8),
                                          Text(
                                            progress.isCompleted
                                                ? 'Assistido'
                                                : 'Parou em ${progress.formattedPosition}${progress.durationMs > 0 ? ' de ${progress.formattedDuration}' : ''} • ${progress.remainingLabel}',
                                            style: const TextStyle(
                                              fontSize: 13,
                                              fontWeight: FontWeight.w700,
                                              color: Colors.white,
                                            ),
                                          ),
                                        ],
                                      ),
                                      if (progress.isResumable && progress.ratio > 0) ...[
                                        const SizedBox(height: 8),
                                        ClipRRect(
                                          borderRadius: BorderRadius.circular(99),
                                          child: LinearProgressIndicator(
                                            value: progress.ratio,
                                            minHeight: 5,
                                            backgroundColor: Colors.white12,
                                            valueColor: const AlwaysStoppedAnimation(
                                              AppleTvColors.accentBlue,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ],
                              const SizedBox(height: 22),
                              FocusTraversalGroup(
                                child: Wrap(
                                  spacing: 12,
                                  runSpacing: 10,
                                  children: [
                                    FilledButton.icon(
                                      autofocus: true,
                                      onPressed: () => _startPlayback(startFromBeginning: false),
                                      style: FilledButton.styleFrom(
                                        backgroundColor: const Color(0xFFF5F5F7),
                                        foregroundColor: const Color(0xFF111114),
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 28,
                                          vertical: 17,
                                        ),
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(13),
                                        ),
                                      ),
                                      icon: const Icon(Icons.play_arrow_rounded, size: 24),
                                      label: Text(
                                        progress != null && progress.isResumable
                                            ? 'Retomar de ${progress.formattedPosition}'
                                            : 'Reproduzir Filme',
                                        style: const TextStyle(
                                          fontSize: 15.5,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                    if (progress != null && progress.isResumable)
                                      OutlinedButton.icon(
                                        onPressed: () => _startPlayback(startFromBeginning: true),
                                        style: OutlinedButton.styleFrom(
                                          foregroundColor: Colors.white,
                                          side: const BorderSide(color: Colors.white30),
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 20,
                                            vertical: 17,
                                          ),
                                          shape: RoundedRectangleBorder(
                                            borderRadius: BorderRadius.circular(13),
                                          ),
                                        ),
                                        icon: const Icon(Icons.replay_rounded, size: 20),
                                        label: const Text(
                                          'Do Início',
                                          style: TextStyle(fontWeight: FontWeight.w600),
                                        ),
                                      ),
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
                              ),
                              const SizedBox(height: 24),
                              // Preferências de Áudio & Legenda 100% focáveis por controle remoto
                              FocusTraversalGroup(
                                child: Wrap(
                                  spacing: 14,
                                  runSpacing: 12,
                                  children: [
                                    _TvPreferenceButton(
                                      icon: Icons.surround_sound_rounded,
                                      label: 'Idioma de Áudio',
                                      value: _preferredAudioLang,
                                      onTap: () => _pickOption(
                                        title: 'Idioma de Áudio Preferido',
                                        options: _audioOptions,
                                        current: _preferredAudioLang,
                                        onSelected: (v) => setState(() => _preferredAudioLang = v),
                                      ),
                                    ),
                                    _TvPreferenceButton(
                                      icon: Icons.closed_caption_rounded,
                                      label: 'Idioma de Legenda',
                                      value: _preferredSubLang,
                                      onTap: () => _pickOption(
                                        title: 'Idioma de Legenda Preferido',
                                        options: _subOptions,
                                        current: _preferredSubLang,
                                        onSelected: (v) => setState(() => _preferredSubLang = v),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: 36),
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
                    FocusTraversalGroup(
                      child: Wrap(
                        spacing: 12,
                        runSpacing: 12,
                        children: [
                          for (final variant in variants)
                            TvFocusable(
                              borderRadius: 14,
                              focusScale: 1.04,
                              onActivate: () => setState(() => _selectedVariant = variant),
                              builder: (_, focused) {
                                final active = variant.id == _selectedVariant.id || focused;
                                return AnimatedContainer(
                                  duration: const Duration(milliseconds: 160),
                                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                                  decoration: BoxDecoration(
                                    color: active
                                        ? const Color(0xFFF5F5F7)
                                        : const Color(0xFF1A1C24),
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(
                                      color: active ? Colors.white : const Color(0x26FFFFFF),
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
                                          color: active
                                              ? const Color(0xFF111114)
                                              : Colors.white,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        '${variant.groupTitle}${variant.qualityBadges.isNotEmpty ? ' • ${variant.qualityBadges.join(' · ')}' : ''}',
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: active
                                              ? const Color(0xAA111114)
                                              : Colors.white60,
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                        ],
                      ),
                    ),
                    if (_selectedVariant.castNames.isNotEmpty) ...[
                      const SizedBox(height: 36),
                      CastCarousel(castNames: _selectedVariant.castNames),
                    ],
                    if (similarTitles.isNotEmpty) ...[
                      const SizedBox(height: 36),
                      const Text(
                        'Títulos parecidos',
                        style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        height: 248,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: similarTitles.length,
                          separatorBuilder: (_, __) => const SizedBox(width: 16),
                          itemBuilder: (_, index) {
                            final item = similarTitles[index];
                            return AppleTvFocusCard(
                              item: item,
                              width: 148,
                              height: 218,
                              isPortraitPoster: true,
                              isFavorite: appState.activeUser.favoriteIds.contains(item.id),
                              onSelect: () => Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => MovieDetailScreen(movie: item),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                    if (recommendations.isNotEmpty) ...[
                      const SizedBox(height: 28),
                      const Text(
                        'Recomendações',
                        style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        height: 248,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: recommendations.length,
                          separatorBuilder: (_, __) => const SizedBox(width: 16),
                          itemBuilder: (_, index) {
                            final item = recommendations[index];
                            return AppleTvFocusCard(
                              item: item,
                              width: 148,
                              height: 218,
                              isPortraitPoster: true,
                              isFavorite: appState.activeUser.favoriteIds.contains(item.id),
                              onSelect: () => Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => MovieDetailScreen(movie: item),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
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

class _TvPreferenceButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final VoidCallback onTap;

  const _TvPreferenceButton({
    required this.icon,
    required this.label,
    required this.value,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return TvFocusable(
      borderRadius: 16,
      focusScale: 1.04,
      onActivate: onTap,
      builder: (_, focused) => ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: focused ? const Color(0xFFF5F5F7) : const Color(0x28FFFFFF),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: focused ? Colors.white : const Color(0x24FFFFFF),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: 20,
                  color: focused ? const Color(0xFF111114) : AppleTvColors.hdrCyan,
                ),
                const SizedBox(width: 10),
                Text(
                  '$label: ',
                  style: TextStyle(
                    fontSize: 13.5,
                    color: focused ? const Color(0xAA111114) : Colors.white70,
                  ),
                ),
                Text(
                  value,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: focused ? const Color(0xFF111114) : Colors.white,
                  ),
                ),
                const SizedBox(width: 6),
                Icon(
                  Icons.unfold_more_rounded,
                  size: 18,
                  color: focused ? const Color(0xFF111114) : Colors.white60,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
