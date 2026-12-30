import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/models/iptv_models.dart';
import '../../core/input/tv_device_layout.dart';
import '../../core/download/download_manager.dart';
import '../../core/download/video_download_service.dart';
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
  final VoidCallback? onBack;
  final ValueChanged<IptvItem>? onSelectMovie;

  const MovieDetailScreen({
    super.key,
    required this.movie,
    this.onBack,
    this.onSelectMovie,
  });

  @override
  ConsumerState<MovieDetailScreen> createState() => _MovieDetailScreenState();
}

class _MovieDetailScreenState extends ConsumerState<MovieDetailScreen> {
  late IptvItem _selectedVariant;
  String _preferredAudioLang = 'Automático';
  String _preferredSubLang = 'Desativadas';
  bool _downloading = false;
  bool _openingPlayback = false;
  final FocusNode _playFocus = FocusNode(debugLabel: 'movie_play');

  static const _audioOptions = ['Automático', 'Português (BR)', 'Inglês (Original)', 'Espanhol'];
  static const _subOptions = ['Desativadas', 'Português (BR)', 'Inglês', 'Espanhol'];

  @override
  void initState() {
    super.initState();
    _selectedVariant = widget.movie;
    _fetchSynopsis();
    if (TvDeviceLayout.fixedSidebar) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _playFocus.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _playFocus.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant MovieDetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.movie.id != widget.movie.id ||
        oldWidget.movie.streamUrl != widget.movie.streamUrl) {
      _selectedVariant = widget.movie;
      _fetchSynopsis();
    }
  }

  void _goBack() {
    if (widget.onBack != null) {
      widget.onBack!();
    } else {
      Navigator.of(context).maybePop();
    }
  }

  Future<void> _downloadMovie() async {
    if (_downloading) return;
    setState(() => _downloading = true);
    try {
      final settings = ref.read(appStateProvider).avSettings;
      final directory = await VideoDownloadService.resolveDirectory(
        settings.videoDownloadDirectory,
      );
      await ref.read(downloadManagerProvider.notifier).enqueue(
            _selectedVariant,
            directory: directory.path,
          );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Filme adicionado à fila de downloads.')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Não foi possível baixar o filme: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _downloading = false);
    }
  }

  Future<void> _addToCollection() async {
    final collections = ref.read(appStateProvider).activeUser.favoriteCollections;
    final selected = collections.entries
        .where((entry) => entry.value.contains(_selectedVariant.id))
        .map((entry) => entry.key)
        .toSet();
    final result = await showDialog<Set<String>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xEE09090B),
          title: const Text('Adicionar a uma lista'),
          content: SizedBox(
            width: 400,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final name in collections.keys)
                    CheckboxListTile(
                      value: selected.contains(name),
                      title: Text(name),
                      activeColor: AppleTvColors.atmosPurple,
                      onChanged: (value) => setDialogState(() {
                        if (value == true) {
                          selected.add(name);
                        } else {
                          selected.remove(name);
                        }
                      }),
                    ),
                  ListTile(
                    leading: const Icon(Icons.add_rounded),
                    title: const Text('Criar nova lista'),
                    onTap: () => Navigator.pop(dialogContext, <String>{'__create__'}),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, selected),
              child: const Text('Salvar'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || result == null) return;

    Set<String> memberships = result;
    if (result.contains('__create__')) {
      final controller = TextEditingController();
      final name = await showDialog<String>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          backgroundColor: const Color(0xEE09090B),
          title: const Text('Nova lista'),
          content: TextField(
            controller: controller,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Nome da lista'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, controller.text.trim()),
              child: const Text('Criar'),
            ),
          ],
        ),
      );
      controller.dispose();
      if (name == null || name.trim().isEmpty || !mounted) return;
      await ref.read(appStateProvider.notifier).createFavoriteCollection(name.trim());
      memberships = {name.trim()};
    }

    final notifier = ref.read(appStateProvider.notifier);
    for (final name in {
      ...collections.keys,
      ...memberships,
    }) {
      await notifier.setFavoriteCollectionMembership(
        collection: name,
        itemId: _selectedVariant.id,
        included: memberships.contains(name),
      );
    }
  }

  Future<void> _fetchSynopsis() async {
    if (_selectedVariant.synopsis != null && _selectedVariant.synopsis!.trim().length > 20) {
      return;
    }
    final requested = _selectedVariant;
    final enriched = await ref
        .read(appStateProvider.notifier)
        .loadMovieDetailsIfNeeded(requested);
    if (mounted && identical(_selectedVariant, requested)) {
      setState(() => _selectedVariant = enriched);
    }
  }

  Future<void> _startPlayback({bool startFromBeginning = false}) async {
    if (_openingPlayback) return;
    final selected = _selectedVariant;
    if (selected.streamUrl.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Este filme não possui um endereço de reprodução válido.')),
      );
      return;
    }
    _openingPlayback = true;
    try {
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => CinemaPlayerScreen(
            item: selected,
            preferredAudioLang: _preferredAudioLang,
            preferredSubtitleLang: _preferredSubLang,
            startFromBeginning: startFromBeginning,
          ),
        ),
      );
    } finally {
      _openingPlayback = false;
      if (mounted && TvDeviceLayout.fixedSidebar) {
        _playFocus.requestFocus();
      }
    }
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
                                ? const Color(0x339B6DFF)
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
                              color: focused ? AppleTvColors.accentPurple : AppleTvColors.hdrCyan,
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

  Widget _heroAction({
    required IconData icon,
    String? label,
    required VoidCallback onActivate,
    bool primary = false,
    bool autofocus = false,
    Color? iconColor,
  }) {
    final compact = label == null;
    final width = compact ? 42.0 : (primary ? 124.0 : 116.0);
    return TvFocusable(
      autofocus: autofocus,
      focusNode: primary ? _playFocus : null,
      borderRadius: 12,
      focusScale: 1.045,
      onActivate: onActivate,
      builder: (_, focused) {
        final foreground = primary || focused ? const Color(0xFF17151B) : Colors.white;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          width: width,
          height: 42,
          decoration: BoxDecoration(
            color: primary
                ? const Color(0xFFF7F6F8)
                : focused
                    ? const Color(0xFFF7F6F8)
                    : const Color(0x8806070A),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: primary || focused ? Colors.white : const Color(0x55FFFFFF),
              width: focused ? 2 : 1,
            ),
            boxShadow: focused
                ? [
                    BoxShadow(
                      color: Colors.white.withOpacity(0.20),
                      blurRadius: 16,
                      spreadRadius: 1,
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: compact ? 19 : 18, color: iconColor ?? foreground),
              if (label != null) ...[
                const SizedBox(width: 7),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: foreground,
                    ),
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final appState = ref.watch(appStateProvider);
    final variants = ref.read(appStateProvider.notifier).findMovieVariants(widget.movie);
    final isFav = appState.activeUser.favoriteIds.contains(_selectedVariant.id);
    final progress = appState.activeUser.watchHistory[_selectedVariant.id];
    final posterUrl = _selectedVariant.logoUrl ?? _selectedVariant.backdropUrl;
    final bgUrl = _selectedVariant.backdropUrl ?? _selectedVariant.logoUrl;
    final year = RegExp(r'\b(?:19|20)\d{2}\b')
        .firstMatch('${_selectedVariant.title} ${_selectedVariant.groupTitle}')
        ?.group(0);
    final rating = _selectedVariant.rating > 0
        ? 'TMDB ${_selectedVariant.rating.toStringAsFixed(1)}'
        : 'Filme';
    final wallItems = appState.visibleItems
        .where((item) =>
            item.contentType == MediaContentType.movie &&
            item.id != _selectedVariant.id &&
            ((item.backdropUrl ?? '').trim().isNotEmpty ||
                (item.logoUrl ?? '').trim().isNotEmpty))
        .toList()
      ..sort((a, b) {
        final ratingOrder = b.rating.compareTo(a.rating);
        return ratingOrder != 0
            ? ratingOrder
            : b.addedTimestamp.compareTo(a.addedTimestamp);
      });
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
            ((item.director?.trim().isNotEmpty == true &&
                    selectedCredits.contains(item.director!.trim().toLowerCase())) ||
                item.castNames.any((name) =>
                    selectedCredits.contains(name.trim().toLowerCase()))))
        .toList()
      ..sort((a, b) => b.rating.compareTo(a.rating));

    return CallbackShortcuts(
      bindings: {
        SingleActivator(LogicalKeyboardKey.escape): _goBack,
        SingleActivator(LogicalKeyboardKey.goBack): _goBack,
        SingleActivator(LogicalKeyboardKey.browserBack): _goBack,
        SingleActivator(LogicalKeyboardKey.backspace): _goBack,
        SingleActivator(LogicalKeyboardKey.arrowLeft, alt: true): _goBack,
        SingleActivator(LogicalKeyboardKey.gameButtonB): _goBack,
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final heroHeight = constraints.maxHeight;
              final heroWidth = constraints.maxWidth;
              final posterWidth =
                  (heroWidth * 0.071).clamp(82.0, 112.0).toDouble();
              final posterHeight = posterWidth * 1.5;

              return SingleChildScrollView(
                physics: const ClampingScrollPhysics(),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      height: heroHeight,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          const ColoredBox(color: Color(0xFF080A10)),
                          if (bgUrl != null && bgUrl.isNotEmpty)
                            Positioned.fill(
                              child: Opacity(
                                opacity: 0.28,
                                child: Image.network(
                                  bgUrl,
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                                ),
                              ),
                            ),
                          Positioned(
                            top: 0,
                            bottom: 0,
                            right: -18,
                            width: heroWidth * 0.72,
                            child: ClipRect(
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  if (wallItems.isNotEmpty)
                                    GridView.builder(
                                      padding: const EdgeInsets.all(3),
                                      physics: const NeverScrollableScrollPhysics(),
                                      gridDelegate:
                                          const SliverGridDelegateWithFixedCrossAxisCount(
                                        crossAxisCount: 5,
                                        childAspectRatio: 1.58,
                                        crossAxisSpacing: 4,
                                        mainAxisSpacing: 4,
                                      ),
                                      itemCount: 35,
                                      itemBuilder: (_, index) {
                                        final item = wallItems[index % wallItems.length];
                                        final imageUrl = item.backdropUrl ?? item.logoUrl;
                                        return ClipRRect(
                                          borderRadius: BorderRadius.circular(3),
                                          child: imageUrl == null || imageUrl.isEmpty
                                              ? const ColoredBox(color: Color(0xFF171923))
                                              : Image.network(
                                                  imageUrl,
                                                  fit: BoxFit.cover,
                                                  errorBuilder: (_, __, ___) =>
                                                      const ColoredBox(
                                                    color: Color(0xFF171923),
                                                  ),
                                                ),
                                        );
                                      },
                                    ),
                                  DecoratedBox(
                                    decoration: BoxDecoration(
                                      gradient: LinearGradient(
                                        begin: Alignment.centerLeft,
                                        end: Alignment.centerRight,
                                        colors: [
                                          const Color(0xFF080A10),
                                          const Color(0xE6080A10),
                                          const Color(0x88080A10),
                                          const Color(0x18080A10),
                                        ],
                                        stops: const [0, 0.27, 0.58, 1],
                                      ),
                                    ),
                                  ),
                                  const DecoratedBox(
                                    decoration: BoxDecoration(
                                      gradient: LinearGradient(
                                        begin: Alignment.topCenter,
                                        end: Alignment.bottomCenter,
                                        colors: [
                                          Color(0x18000000),
                                          Colors.transparent,
                                          Color(0x52000000),
                                        ],
                                        stops: [0, 0.58, 1],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const Positioned.fill(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.centerLeft,
                                  end: Alignment.centerRight,
                                  colors: [
                                    Color(0xFF080A10),
                                    Color(0xF2080A10),
                                    Color(0xA0080A10),
                                    Color(0x28080A10),
                                  ],
                                  stops: [0, 0.43, 0.67, 1],
                                ),
                              ),
                            ),
                          ),
                          Positioned(
                            left: 14,
                            top: 12,
                            child: _heroAction(
                              icon: Icons.arrow_back_rounded,
                              onActivate: _goBack,
                            ),
                          ),
                          Positioned(
                            left: 56,
                            right: 34,
                            top: 24,
                            child: Text(
                              _selectedVariant.title.toUpperCase(),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize:
                                    (heroWidth * 0.046).clamp(30.0, 58.0).toDouble(),
                                height: 1.04,
                                fontWeight: FontWeight.w900,
                                letterSpacing: -1.7,
                                color: Colors.white,
                                shadows: const [
                                  Shadow(color: Colors.black54, blurRadius: 24),
                                ],
                              ),
                            ),
                          ),
                          Positioned(
                            left: 32,
                            bottom:
                                (heroHeight * 0.085).clamp(34.0, 90.0).toDouble(),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(9),
                                  child: Container(
                                    width: posterWidth,
                                    height: posterHeight,
                                    color: const Color(0xFF171923),
                                    child: posterUrl == null || posterUrl.isEmpty
                                        ? const Icon(
                                            Icons.movie_rounded,
                                            size: 44,
                                            color: Colors.white38,
                                          )
                                        : Image.network(
                                            posterUrl,
                                            fit: BoxFit.cover,
                                            errorBuilder: (_, __, ___) => const Icon(
                                              Icons.movie_rounded,
                                              size: 44,
                                              color: Colors.white38,
                                            ),
                                          ),
                                  ),
                                ),
                                SizedBox(width: heroWidth < 760 ? 12 : 18),
                                ConstrainedBox(
                                  constraints: BoxConstraints(
                                    maxWidth: heroWidth - posterWidth - 78,
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      FocusTraversalGroup(
                                        child: Wrap(
                                          spacing: 8,
                                          runSpacing: 8,
                                          crossAxisAlignment: WrapCrossAlignment.center,
                                          children: [
                                            _heroAction(
                                              icon: Icons.play_arrow_rounded,
                                              label: 'Assistir agora',
                                              primary: true,
                                              autofocus: true,
                                              onActivate: () => _startPlayback(
                                                startFromBeginning: false,
                                              ),
                                            ),
                                            _heroAction(
                                              icon: isFav
                                                  ? Icons.favorite_rounded
                                                  : Icons.favorite_border_rounded,
                                              iconColor: isFav
                                                  ? AppleTvColors.liveRed
                                                  : null,
                                              onActivate: () => ref
                                                  .read(appStateProvider.notifier)
                                                  .toggleFavorite(_selectedVariant.id),
                                            ),
                                            _heroAction(
                                              icon: Icons.playlist_add_rounded,
                                              onActivate: _addToCollection,
                                            ),
                                            _heroAction(
                                              icon: _downloading
                                                  ? Icons.downloading_rounded
                                                  : Icons.cloud_download_outlined,
                                              label: _downloading
                                                  ? 'Baixando...'
                                                  : 'Baixar filme',
                                              onActivate: _downloadMovie,
                                            ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(height: 10),
                                      Text(
                                        [
                                          if (year != null) year,
                                          _selectedVariant.groupTitle,
                                          rating,
                                        ].join('  •  '),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w600,
                                          color: Color(0xCCFFFFFF),
                                        ),
                                      ),
                                      const SizedBox(height: 7),
                                      Row(
                                        children: [
                                          const Icon(
                                            Icons.play_circle_outline_rounded,
                                            size: 14,
                                            color: Color(0xB3FFFFFF),
                                          ),
                                          const SizedBox(width: 5),
                                          Text(
                                            '${variants.length} ${variants.length == 1 ? 'versão disponível' : 'versões disponíveis'}',
                                            style: const TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w600,
                                              color: Color(0xB3FFFFFF),
                                            ),
                                          ),
                                        ],
                                      ),
                                      if (progress != null && progress.isResumable) ...[
                                        const SizedBox(height: 5),
                                        Text(
                                          'Retomar de ${progress.formattedPosition}',
                                          style: const TextStyle(
                                            fontSize: 11,
                                            color: Colors.white60,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Positioned(
                            left: 40,
                            right: 40,
                            bottom: 0,
                            height: 27,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 12),
                              decoration: BoxDecoration(
                                color: const Color(0xCC17191E),
                                borderRadius: BorderRadius.circular(7),
                                border: Border.all(color: const Color(0x22FFFFFF)),
                              ),
                              child: Row(
                                children: [
                                  const Icon(
                                    Icons.movie_creation_outlined,
                                    size: 14,
                                    color: Colors.white70,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      'Showing local library details for ${_selectedVariant.title} [${_selectedVariant.groupTitle}]${year == null ? '' : ' ($year)'}.',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        color: Colors.white70,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(42, 28, 42, 64),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (_selectedVariant.synopsis?.trim().isNotEmpty == true) ...[
                            const Text(
                              'Sinopse',
                              style: TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              _selectedVariant.synopsis!,
                              style: const TextStyle(
                                fontSize: 14,
                                height: 1.55,
                                color: Colors.white70,
                              ),
                            ),
                            const SizedBox(height: 24),
                          ],
                          FocusTraversalGroup(
                            child: Wrap(
                              spacing: 12,
                              runSpacing: 10,
                              children: [
                                _TvPreferenceButton(
                                  icon: Icons.surround_sound_rounded,
                                  label: 'Idioma de Áudio',
                                  value: _preferredAudioLang,
                                  onTap: () => _pickOption(
                                    title: 'Idioma de Áudio Preferido',
                                    options: _audioOptions,
                                    current: _preferredAudioLang,
                                    onSelected: (value) =>
                                        setState(() => _preferredAudioLang = value),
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
                                    onSelected: (value) =>
                                        setState(() => _preferredSubLang = value),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (variants.length > 1) ...[
                            const SizedBox(height: 28),
                            Text(
                              'Outras versões disponíveis (${variants.length})',
                              style: const TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(height: 12),
                            Wrap(
                              spacing: 10,
                              runSpacing: 10,
                              children: [
                                for (final variant in variants)
                                  TvFocusable(
                                    borderRadius: 11,
                                    onActivate: () => setState(() {
                                      _selectedVariant = variant;
                                    }),
                                    builder: (_, focused) {
                                      final selected =
                                          variant.id == _selectedVariant.id;
                                      return Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 14,
                                          vertical: 10,
                                        ),
                                        decoration: BoxDecoration(
                                          color: focused
                                              ? Colors.white
                                              : const Color(0x44101010),
                                          borderRadius: BorderRadius.circular(11),
                                          border: Border.all(
                                            color: selected || focused
                                                ? Colors.white
                                                : Colors.white24,
                                          ),
                                        ),
                                        child: Text(
                                          variant.title,
                                          style: TextStyle(
                                            color: focused
                                                ? Colors.black
                                                : Colors.white,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                              ],
                            ),
                          ],
                          if (_selectedVariant.castNames.isNotEmpty) ...[
                            const SizedBox(height: 28),
                            CastCarousel(castNames: _selectedVariant.castNames),
                          ],
                          for (final section in [
                            ('Títulos parecidos', similarTitles),
                            ('Recomendações', recommendations),
                          ])
                            if (section.$2.isNotEmpty) ...[
                              const SizedBox(height: 28),
                              Text(
                                section.$1,
                                style: const TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white,
                                ),
                              ),
                              const SizedBox(height: 12),
                              SizedBox(
                                height: 248,
                                child: ListView.separated(
                                  scrollDirection: Axis.horizontal,
                                  itemCount: section.$2.length,
                                  separatorBuilder: (_, __) =>
                                      const SizedBox(width: 16),
                                  itemBuilder: (_, index) {
                                    final item = section.$2[index];
                                    return AppleTvFocusCard(
                                      item: item,
                                      width: 148,
                                      height: 218,
                                      isPortraitPoster: true,
                                      isFavorite: appState.activeUser.favoriteIds
                                          .contains(item.id),
                                      onSelect: () {
                                        if (widget.onSelectMovie != null) {
                                          widget.onSelectMovie!(item);
                                        } else {
                                          Navigator.of(context).push(
                                            MaterialPageRoute(
                                              builder: (_) => MovieDetailScreen(
                                                movie: item,
                                              ),
                                            ),
                                          );
                                        }
                                      },
                                    );
                                  },
                                ),
                              ),
                            ],
                        ],
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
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
