import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../iptv/epg_service.dart';
import '../iptv/iptv_http_loader.dart';
import '../iptv/m3u_parser.dart';
import '../iptv/stalker_client.dart';
import '../iptv/xtream_client.dart';
import '../models/iptv_models.dart';
import '../models/user_profile_models.dart';

String _encodeUserProfilesJson(List<Map<String, dynamic>> profiles) =>
    jsonEncode(profiles);

class AppState {
  final List<PlaylistProfile> profiles;
  final List<UserProfile> userProfiles;
  final String activeUserProfileId;
  final List<IptvItem> items;
  final List<SeriesShow> seriesShows;
  final Map<String, List<EpgProgram>> epgByChannel;
  final String? activeEpgUrl;
  final PlayerAudioVideoSettings avSettings;
  final bool isLoading;
  final String? statusMessage;

  const AppState({
    this.profiles = const [],
    this.userProfiles = const [],
    this.activeUserProfileId = 'user_main',
    this.items = const [],
    this.seriesShows = const [],
    this.epgByChannel = const {},
    this.activeEpgUrl,
    this.avSettings = const PlayerAudioVideoSettings(),
    this.isLoading = false,
    this.statusMessage,
  });

  UserProfile get activeUser => userProfiles.firstWhere(
        (u) => u.id == activeUserProfileId,
        orElse: () => const UserProfile(
          id: 'user_main',
          name: 'Principal',
          colorValue: 0xFF9B6DFF,
        ),
      );

  /// Aplica filtro parental automaticamente quando o perfil ativo é Kids.
  List<IptvItem> get visibleItems => items.where((item) {
        if (activeUser.isKids && _isRestrictedForKids(item.title, item.groupTitle)) return false;
        final sourceId = item.sourceProfileId ?? (profiles.length == 1 ? profiles.first.id : null);
        final source = profiles.where((profile) => profile.id == sourceId).firstOrNull;
        return source == null || !source.excludedCategories.contains(item.groupTitle);
      }).toList();

  List<SeriesShow> get visibleSeries => seriesShows.where((show) {
        if (activeUser.isKids && _isRestrictedForKids(show.title, show.groupTitle)) return false;
        final sourceId = show.sourceProfileId ?? (profiles.length == 1 ? profiles.first.id : null);
        final source = profiles.where((profile) => profile.id == sourceId).firstOrNull;
        return source == null || !source.excludedCategories.contains(show.groupTitle);
      }).toList();

  List<IptvItem> get favoriteItems {
    final favs = activeUser.favoriteIds.toSet();
    return visibleItems.where((i) => favs.contains(i.id)).toList();
  }

  List<IptvItem> get continueWatchingItems {
    final hist = activeUser.watchHistory;
    final matched = visibleItems
        .where((i) => i.contentType != MediaContentType.live && hist[i.id]?.isResumable == true)
        .toList()
      ..sort((a, b) => hist[b.id]!.updatedAt.compareTo(hist[a.id]!.updatedAt));
    return matched;
  }

  /// Retorna o progresso mais recente de uma série (qualquer episódio assistido).
  WatchProgress? latestProgressForSeries(SeriesShow show) {
    final hist = activeUser.watchHistory;
    WatchProgress? best = hist[show.id];
    for (final entry in hist.values) {
      if (entry.seriesId == show.id) {
        if (best == null || entry.updatedAt.isAfter(best.updatedAt)) {
          best = entry;
        }
      }
    }
    if (best == null && show.seasons.isNotEmpty) {
      for (final se in show.seasons) {
        for (final ep in se.episodes) {
          final p = hist[ep.id];
          if (p != null && (best == null || p.updatedAt.isAfter(best.updatedAt))) {
            best = p;
          }
        }
      }
    }
    return best;
  }

  /// Filmes em andamento ("Continue Assistindo — Filmes"), mais recente primeiro.
  List<({IptvItem movie, WatchProgress progress})> get continueWatchingMovies {
    final hist = activeUser.watchHistory;
    final out = <({IptvItem movie, WatchProgress progress})>[];
    for (final m in visibleItems) {
      if (m.contentType != MediaContentType.movie) continue;
      final prog = hist[m.id];
      if (prog != null && prog.isResumable) {
        out.add((movie: m, progress: prog));
      }
    }
    out.sort((a, b) => b.progress.updatedAt.compareTo(a.progress.updatedAt));
    return out;
  }

  /// Histórico completo de Filmes assistidos (em andamento + concluídos), mais recente primeiro.
  List<({IptvItem movie, WatchProgress progress})> get watchedMoviesHistory {
    final hist = activeUser.watchHistory;
    final out = <({IptvItem movie, WatchProgress progress})>[];
    for (final m in visibleItems) {
      if (m.contentType != MediaContentType.movie) continue;
      final prog = hist[m.id];
      if (prog != null) {
        out.add((movie: m, progress: prog));
      }
    }
    out.sort((a, b) => b.progress.updatedAt.compareTo(a.progress.updatedAt));
    return out;
  }

  /// Séries em andamento ("Continue Assistindo — Séries"), deduplicadas por série, mais recente primeiro.
  List<({SeriesShow series, WatchProgress progress})> get continueWatchingSeries {
    final out = <({SeriesShow series, WatchProgress progress})>[];
    for (final s in visibleSeries) {
      final prog = latestProgressForSeries(s);
      if (prog != null && prog.isResumable) {
        out.add((series: s, progress: prog));
      }
    }
    out.sort((a, b) => b.progress.updatedAt.compareTo(a.progress.updatedAt));
    return out;
  }

  /// Histórico completo de Séries assistidas (em andamento + concluídas), mais recente primeiro.
  List<({SeriesShow series, WatchProgress progress})> get watchedSeriesHistory {
    final out = <({SeriesShow series, WatchProgress progress})>[];
    for (final s in visibleSeries) {
      final prog = latestProgressForSeries(s);
      if (prog != null) {
        out.add((series: s, progress: prog));
      }
    }
    out.sort((a, b) => b.progress.updatedAt.compareTo(a.progress.updatedAt));
    return out;
  }

  /// Histórico de Canais ao Vivo assistidos, mais recente primeiro.
  List<({IptvItem channel, WatchProgress progress})> get watchedLiveChannelsHistory {
    final hist = activeUser.watchHistory;
    final out = <({IptvItem channel, WatchProgress progress})>[];
    for (final c in visibleItems) {
      if (c.contentType != MediaContentType.live) continue;
      final prog = hist[c.id];
      if (prog != null) {
        out.add((channel: c, progress: prog));
      }
    }
    out.sort((a, b) => b.progress.updatedAt.compareTo(a.progress.updatedAt));
    return out;
  }

  /// Lista unificada de "Continue Assistindo" (Filmes + Séries em andamento), mais recente primeiro.
  List<({IptvItem? movie, SeriesShow? series, WatchProgress progress})> get continueWatchingUnified {
    final hist = activeUser.watchHistory;
    final moviesById = {
      for (final i in visibleItems)
        if (i.contentType == MediaContentType.movie) i.id: i,
    };
    final seriesById = {for (final s in visibleSeries) s.id: s};
    final out = <({IptvItem? movie, SeriesShow? series, WatchProgress progress})>[];
    final seenSeries = <String>{};

    final sortedEntries = hist.values
        .where((e) => e.contentType != 'live' && e.isResumable)
        .toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

    for (final entry in sortedEntries) {
      if (entry.isSeriesEpisode) {
        final sid = entry.seriesId;
        if (sid != null && seenSeries.contains(sid)) continue;
        final show = sid != null ? seriesById[sid] : null;
        if (show != null) {
          seenSeries.add(sid!);
          out.add((movie: null, series: show, progress: entry));
        }
      } else {
        final mov = moviesById[entry.itemId];
        if (mov != null) {
          out.add((movie: mov, series: null, progress: entry));
        }
      }
    }
    return out;
  }

  /// Histórico completo de visualização (Filmes + Séries, em andamento e já concluídos), mais recente primeiro.
  List<({IptvItem? movie, SeriesShow? series, WatchProgress progress})> get fullWatchHistoryUnified {
    final hist = activeUser.watchHistory;
    final moviesById = {
      for (final i in visibleItems)
        if (i.contentType == MediaContentType.movie) i.id: i,
    };
    final seriesById = {for (final s in visibleSeries) s.id: s};
    final out = <({IptvItem? movie, SeriesShow? series, WatchProgress progress})>[];
    final seenSeries = <String>{};

    final sortedEntries = hist.values
        .where((e) => e.contentType != 'live')
        .toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

    for (final entry in sortedEntries) {
      if (entry.isSeriesEpisode) {
        final sid = entry.seriesId;
        if (sid != null && seenSeries.contains(sid)) continue;
        final show = sid != null ? seriesById[sid] : null;
        if (show != null) {
          seenSeries.add(sid!);
          out.add((movie: null, series: show, progress: entry));
        }
      } else {
        final mov = moviesById[entry.itemId];
        if (mov != null) {
          out.add((movie: mov, series: null, progress: entry));
        }
      }
    }
    return out;
  }

  static bool _isRestrictedForKids(String title, String group) {
    final hay = '$title $group'.toLowerCase();
    return hay.contains('adult') ||
        hay.contains('+18') ||
        hay.contains('xxx') ||
        hay.contains('terror') ||
        hay.contains('horror');
  }

  AppState copyWith({
    List<PlaylistProfile>? profiles,
    List<UserProfile>? userProfiles,
    String? activeUserProfileId,
    List<IptvItem>? items,
    List<SeriesShow>? seriesShows,
    Map<String, List<EpgProgram>>? epgByChannel,
    String? activeEpgUrl,
    PlayerAudioVideoSettings? avSettings,
    bool? isLoading,
    String? statusMessage,
  }) =>
      AppState(
        profiles: profiles ?? this.profiles,
        userProfiles: userProfiles ?? this.userProfiles,
        activeUserProfileId: activeUserProfileId ?? this.activeUserProfileId,
        items: items ?? this.items,
        seriesShows: seriesShows ?? this.seriesShows,
        epgByChannel: epgByChannel ?? this.epgByChannel,
        activeEpgUrl: activeEpgUrl ?? this.activeEpgUrl,
        avSettings: avSettings ?? this.avSettings,
        isLoading: isLoading ?? this.isLoading,
        statusMessage: statusMessage,
      );
}

class AppStateNotifier extends StateNotifier<AppState> {
  static const _profilesKey = 'nexotv_profiles_v1';
  static const _usersKey = 'nexotv_users_v1';
  static const _activeUserKey = 'nexotv_active_user_v1';
  static const _epgUrlKey = 'nexotv_epg_url_v1';
  static const _avSettingsKey = 'nexotv_av_settings_v1';

  static String _profileKey(PlaylistProfile p) =>
      '${p.type.trim().toLowerCase()}|${p.url.trim().replaceAll(RegExp(r'/+$'), '').toLowerCase()}|${(p.username ?? '').trim().toLowerCase()}';

  Future<File> _catalogCacheFile() async {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}${Platform.pathSeparator}nexotv_catalog_cache_v1.json');
  }

  Future<void> _saveCatalogCache(List<IptvItem> items, List<SeriesShow> series) async {
    try {
      final f = await _catalogCacheFile();
      await f.writeAsString(jsonEncode({
        'items': items.map((e) => e.toJson()).toList(),
        'series': series.map((e) => e.toJson()).toList(),
      }));
    } catch (_) {}
  }

  Future<({List<IptvItem> items, List<SeriesShow> series})?> _loadCatalogCache() async {
    try {
      final f = await _catalogCacheFile();
      if (!await f.exists()) return null;
      final raw = await f.readAsString();
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final items = (decoded['items'] as List? ?? const [])
          .whereType<Map>()
          .map((m) => IptvItem.fromJson(Map<String, dynamic>.from(m)))
          .toList();
      final series = (decoded['series'] as List? ?? const [])
          .whereType<Map>()
          .map((m) => SeriesShow.fromJson(Map<String, dynamic>.from(m)))
          .toList();
      return (items: items, series: series);
    } catch (_) {
      return null;
    }
  }

  List<PlaylistProfile> _upsertProfile(
    List<PlaylistProfile> existing,
    PlaylistProfile incoming,
  ) {
    final key = _profileKey(incoming);
    final idx = existing.indexWhere((p) => _profileKey(p) == key);
    final stamped = PlaylistProfile(
      id: idx >= 0 ? existing[idx].id : incoming.id,
      name: incoming.name,
      type: incoming.type,
      url: incoming.url,
      username: incoming.username,
      password: incoming.password,
      epgUrl: incoming.epgUrl,
      lastUpdatedIso: DateTime.now().toIso8601String(),
      excludedCategories: idx >= 0
          ? existing[idx].excludedCategories
          : incoming.excludedCategories,
    );
    final out = <PlaylistProfile>[];
    final seen = <String>{};
    for (int i = 0; i < existing.length; i++) {
      final p = i == idx ? stamped : existing[i];
      if (seen.add(_profileKey(p))) out.add(p);
    }
    if (idx < 0 && seen.add(key)) {
      out.add(stamped);
    }
    return out;
  }

  bool _shouldAutoRefresh(PlaylistProfile p, String interval) {
    if (interval == 'manual') return false;
    final last = p.lastUpdatedIso != null ? DateTime.tryParse(p.lastUpdatedIso!) : null;
    if (last == null) return true;
    final diff = DateTime.now().difference(last);
    return switch (interval) {
      'daily' => diff.inHours >= 24,
      'weekly' => diff.inDays >= 7,
      'monthly' => diff.inDays >= 30,
      _ => false,
    };
  }

  AppStateNotifier()
      : super(
          AppState(
            userProfiles: _defaultUsers,
            activeUserProfileId: _defaultUsers.first.id,
            items: _demoShowcaseItems,
            seriesShows: _demoSeriesShows,
            epgByChannel: EpgService.buildDemoSchedule(
              _demoShowcaseItems
                  .where((i) => i.contentType == MediaContentType.live)
                  .toList(),
            ),
          ),
        ) {
    _loadSavedState();
  }

  static const List<UserProfile> _defaultUsers = [
    UserProfile(
      id: 'user_main',
      name: 'Principal',
      colorValue: 0xFF9B6DFF,
      isKids: false,
    ),
    UserProfile(
      id: 'user_kids',
      name: 'Kids',
      colorValue: 0xFF30D158,
      isKids: true,
    ),
  ];

  static const List<IptvItem> _demoShowcaseItems = [
    IptvItem(
      id: 'demo_cinema_4k_live',
      tvgId: 'aura.cinema.4k',
      title: 'Tears of Steel — 4K Cinema',
      streamUrl:
          'https://demo.unified-streaming.com/k8s/features/stable/video/tears-of-steel/tears-of-steel.ism/.m3u8',
      groupTitle: 'Destaques 4K HDR',
      contentType: MediaContentType.movie,
      logoUrl: 'https://upload.wikimedia.org/wikipedia/commons/thumb/7/70/Tears_of_Steel_poster.jpg/800px-Tears_of_Steel_poster.jpg',
      backdropUrl: 'https://mango.blender.org/wp-content/uploads/2012/09/01_thom_celia_bridge.jpg',
      synopsis:
          'Em uma Amsterdã futurista, um grupo de guerreiros e cientistas tenta salvar a humanidade de robôs destrutivos em uma produção cinematográfica de referência.',
      qualityBadges: ['4K', 'HDR10', '5.1'],
      catchupDays: 7,
    ),
    IptvItem(
      id: 'demo_bbb_live',
      tvgId: 'aura.sports.uhd',
      title: 'Big Buck Bunny — Ao Vivo 60fps',
      streamUrl: 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8',
      groupTitle: 'TV ao Vivo',
      contentType: MediaContentType.live,
      logoUrl: 'https://upload.wikimedia.org/wikipedia/commons/thumb/c/c5/Big_buck_bunny_poster_big.jpg/800px-Big_buck_bunny_poster_big.jpg',
      backdropUrl: 'https://peach.blender.org/wp-content/uploads/bbb-splash.png',
      synopsis:
          'Transmissão contínua em alta fluidez para testar zapping instantâneo, gravação DVR ao vivo e guia EPG sincronizado.',
      qualityBadges: ['4K', '60fps', 'Dolby Atmos'],
      catchupDays: 7,
    ),
    IptvItem(
      id: 'demo_apple_bipbop_4k',
      tvgId: 'aura.news.24h',
      title: 'Apple Reference Stream fMP4',
      streamUrl:
          'https://devstreaming-cdn.apple.com/videos/streaming/examples/img_bipbop_adv_example_fmp4/master.m3u8',
      groupTitle: 'TV ao Vivo',
      contentType: MediaContentType.live,
      logoUrl: 'https://images.unsplash.com/photo-1536440136628-849c177e76a1?auto=format&fit=crop&w=900&q=80',
      backdropUrl: 'https://images.unsplash.com/photo-1489599849927-2ee91cede3ba?auto=format&fit=crop&w=1600&q=80',
      synopsis:
          'Stream oficial de referência HLS fMP4 com múltiplas faixas de áudio e legendas para validação completa do motor de reprodução.',
      qualityBadges: ['4K', 'Dolby Vision', 'Multi-Áudio'],
      catchupDays: 3,
    ),
    IptvItem(
      id: 'demo_sintel_4k',
      title: 'Sintel — Animação Cinematográfica',
      streamUrl: 'https://bitdash-a.akamaihd.net/content/sintel/hls/playlist.m3u8',
      groupTitle: 'Filmes em Destaque',
      contentType: MediaContentType.movie,
      logoUrl: 'https://upload.wikimedia.org/wikipedia/commons/thumb/8/8f/Sintel_poster.jpg/800px-Sintel_poster.jpg',
      backdropUrl: 'https://durian.blender.org/wp-content/uploads/2010/09/sintel_trailer_1080.jpg',
      synopsis:
          'Uma jovem solitária atravessa terras perigosas em busca de um filhote de dragão que ela resgatou e chamou de Scales.',
      qualityBadges: ['4K', 'HDR10', '5.1'],
    ),
    IptvItem(
      id: 'demo_sports_arena',
      tvgId: 'aura.arena.4k',
      title: 'Aura Sports Arena UHD',
      streamUrl: 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8',
      groupTitle: 'Esportes',
      contentType: MediaContentType.live,
      logoUrl: 'https://images.unsplash.com/photo-1574629810360-7efbbe195018?auto=format&fit=crop&w=900&q=80',
      backdropUrl: 'https://images.unsplash.com/photo-1522778119026-d647f0596c20?auto=format&fit=crop&w=1600&q=80',
      synopsis:
          'Cobertura esportiva em alta taxa de quadros com áudio imersivo 5.1 e suporte a replay de 7 dias.',
      qualityBadges: ['4K', '60fps', '5.1'],
      catchupDays: 7,
    ),
  ];

  static const List<SeriesShow> _demoSeriesShows = [
    SeriesShow(
      id: 'demo_series_horizons',
      title: 'Horizontes em Ultra HD',
      groupTitle: 'Séries Originais 4K',
      year: '2026',
      synopsis:
          'Série demonstrativa estruturada em temporadas e episódios para validar navegação estilo Apple TV, troca automática de episódio e reprodução 4K HDR.',
      qualityBadges: ['4K', 'Dolby Vision', 'Dolby Atmos'],
      seasons: [
        SeriesSeason(
          seasonNumber: 1,
          title: 'Temporada 1',
          episodes: [
            SeriesEpisode(
              id: 'demo_ep_1_1',
              seasonNumber: 1,
              episodeNumber: 1,
              title: 'O Despertar do Sinal',
              durationLabel: '42 min',
              synopsis: 'Primeiro episódio de referência com stream HLS fMP4 multi-áudio.',
              streamUrl:
                  'https://devstreaming-cdn.apple.com/videos/streaming/examples/img_bipbop_adv_example_fmp4/master.m3u8',
              qualityBadges: ['4K', 'HDR10', 'Atmos'],
            ),
            SeriesEpisode(
              id: 'demo_ep_1_2',
              seasonNumber: 1,
              episodeNumber: 2,
              title: 'Cidades de Aço',
              durationLabel: '48 min',
              synopsis: 'Continuação da jornada com foco em dinâmica de contraste e som 5.1.',
              streamUrl:
                  'https://demo.unified-streaming.com/k8s/features/stable/video/tears-of-steel/tears-of-steel.ism/.m3u8',
              qualityBadges: ['4K', '5.1'],
            ),
          ],
        ),
        SeriesSeason(
          seasonNumber: 2,
          title: 'Temporada 2',
          episodes: [
            SeriesEpisode(
              id: 'demo_ep_2_1',
              seasonNumber: 2,
              episodeNumber: 1,
              title: 'Nova Frequência',
              durationLabel: '51 min',
              synopsis: 'Abertura da segunda temporada em 60fps fluido.',
              streamUrl: 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8',
              qualityBadges: ['4K', '60fps'],
            ),
          ],
        ),
      ],
    ),
  ];

  Future<void> _loadSavedState() async {
    final prefs = await SharedPreferences.getInstance();
    final rawProfiles = prefs.getString(_profilesKey);
    final rawUsers = prefs.getString(_usersKey);
    final activeUserId = prefs.getString(_activeUserKey);
    final savedEpg = prefs.getString(_epgUrlKey);

    List<PlaylistProfile> playlists = state.profiles;
    if (rawProfiles != null) {
      playlists = (jsonDecode(rawProfiles) as List)
          .map((e) => PlaylistProfile.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    }

    List<UserProfile> users = state.userProfiles;
    if (rawUsers != null) {
      final decoded = (jsonDecode(rawUsers) as List)
          .map((e) => UserProfile.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
      if (decoded.isNotEmpty) users = decoded;
    }

    final dedupPlaylists = <PlaylistProfile>[];
    final seenBoot = <String>{};
    for (final p in playlists) {
      if (seenBoot.add(_profileKey(p))) dedupPlaylists.add(p);
    }
    if (dedupPlaylists.length != playlists.length) {
      await _persistProfiles(dedupPlaylists);
    }
    PlayerAudioVideoSettings loadedAv = state.avSettings;
    final savedAv = prefs.getString(_avSettingsKey);
    if (savedAv != null && savedAv.isNotEmpty) {
      try {
        loadedAv = PlayerAudioVideoSettings.fromJson(
          Map<String, dynamic>.from(jsonDecode(savedAv) as Map),
        );
      } catch (_) {}
    }

    final cached = await _loadCatalogCache();
    state = state.copyWith(
      profiles: dedupPlaylists,
      userProfiles: users,
      activeUserProfileId: activeUserId ?? users.first.id,
      activeEpgUrl: savedEpg,
      avSettings: loadedAv,
      items: (cached != null && cached.items.isNotEmpty) ? cached.items : state.items,
      seriesShows: (cached != null && cached.series.isNotEmpty)
          ? cached.series
          : state.seriesShows,
    );

    if (dedupPlaylists.isNotEmpty) {
      final hasCache = cached != null && (cached.items.isNotEmpty || cached.series.isNotEmpty);
      if (!hasCache) {
        await reloadSavedPlaylist(dedupPlaylists.last);
      } else if (_shouldAutoRefresh(dedupPlaylists.last, loadedAv.autoUpdateInterval)) {
        await reloadSavedPlaylist(dedupPlaylists.last);
      }
    }
  }

  Future<void> selectUserProfile(String profileId) async {
    state = state.copyWith(activeUserProfileId: profileId);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_activeUserKey, profileId);
  }

  Future<void> createUserProfile({
    required String name,
    required int colorValue,
    required bool isKids,
    String? pinCode,
  }) async {
    final profile = UserProfile(
      id: 'user_${DateTime.now().millisecondsSinceEpoch}',
      name: name,
      colorValue: colorValue,
      isKids: isKids,
      pinCode: (pinCode != null && pinCode.length == 4) ? pinCode : null,
    );
    final updated = [...state.userProfiles, profile];
    state = state.copyWith(
      userProfiles: updated,
      activeUserProfileId: profile.id,
    );
    await _persistUsers(updated, profile.id);
  }

  Future<void> toggleFavorite(String itemId) async {
    final current = state.activeUser;
    final favs = [...current.favoriteIds];
    if (favs.contains(itemId)) {
      favs.remove(itemId);
    } else {
      favs.insert(0, itemId);
    }
    await _updateActiveUser(current.copyWith(favoriteIds: favs));
  }

  Future<void> createFavoriteCollection(String rawName) async {
    final name = rawName.trim();
    if (name.isEmpty || const {'todos', 'filmes', 'séries'}.contains(name.toLowerCase())) return;
    final current = state.activeUser;
    if (current.favoriteCollections.keys.any(
      (existing) => existing.toLowerCase() == name.toLowerCase(),
    )) return;
    final collections = Map<String, List<String>>.from(current.favoriteCollections)
      ..[name] = <String>[];
    await _updateActiveUser(current.copyWith(favoriteCollections: collections));
  }

  Future<void> deleteFavoriteCollection(String name) async {
    final current = state.activeUser;
    final collections = Map<String, List<String>>.from(current.favoriteCollections)
      ..remove(name);
    await _updateActiveUser(current.copyWith(favoriteCollections: collections));
  }

  Future<void> setFavoriteCollectionMembership({
    required String collection,
    required String itemId,
    required bool included,
  }) async {
    final current = state.activeUser;
    final collections = Map<String, List<String>>.from(current.favoriteCollections);
    final ids = [...(collections[collection] ?? const <String>[])];
    if (included && !ids.contains(itemId)) {
      ids.add(itemId);
    } else if (!included) {
      ids.remove(itemId);
    }
    collections[collection] = ids;
    await _updateActiveUser(current.copyWith(favoriteCollections: collections));
  }

  Future<void> recordWatchProgress({
    required String itemId,
    required int positionMs,
    required int durationMs,
    IptvItem? item,
  }) async {
    final isLive = item?.contentType == MediaContentType.live;
    if (!isLive && positionMs < 3000) return;
    final current = state.activeUser;
    final nextHist = Map<String, WatchProgress>.from(current.watchHistory);
    final prev = nextHist[itemId];
    final ratio = durationMs > 0 ? (positionMs / durationMs).clamp(0.0, 1.0) : 0.0;
    final isDone = !isLive && durationMs > 0 && ratio >= 0.94;
    final progress = WatchProgress(
      itemId: itemId,
      positionMs: positionMs,
      durationMs: durationMs,
      updatedAt: DateTime.now(),
      completed: isDone,
      contentType: item?.contentType.name ?? prev?.contentType ?? 'movie',
      title: item?.title ?? prev?.title,
      posterUrl: item?.logoUrl ?? item?.backdropUrl ?? prev?.posterUrl,
      groupTitle: item?.groupTitle ?? prev?.groupTitle,
      seriesId: item?.seriesId ?? prev?.seriesId,
      seriesTitle: item?.seriesTitle ?? prev?.seriesTitle,
      seasonNumber: item?.seasonNumber ?? prev?.seasonNumber,
      episodeNumber: item?.episodeNumber ?? prev?.episodeNumber,
      episodeTitle: item?.episodeTitle ?? prev?.episodeTitle,
      streamUrl: item?.streamUrl ?? prev?.streamUrl,
    );
    // Mantém tanto itens em andamento quanto concluídos no histórico de visualização!
    nextHist[itemId] = progress;
    await _updateActiveUser(current.copyWith(watchHistory: nextHist));
  }

  Future<void> removeWatchHistoryEntry(String itemId, {String? seriesId}) async {
    final current = state.activeUser;
    final nextHist = Map<String, WatchProgress>.from(current.watchHistory);
    nextHist.remove(itemId);
    if (seriesId != null && seriesId.isNotEmpty) {
      nextHist.removeWhere((_, v) => v.seriesId == seriesId);
    }
    await _updateActiveUser(current.copyWith(watchHistory: nextHist));
  }

  Future<void> clearWatchHistory() async {
    final current = state.activeUser;
    await _updateActiveUser(current.copyWith(watchHistory: const {}));
  }

  Future<void> _updateActiveUser(UserProfile updatedUser) async {
    final updatedList = state.userProfiles
        .map((u) => u.id == updatedUser.id ? updatedUser : u)
        .toList();
    state = state.copyWith(userProfiles: updatedList);
    await _persistUsers(updatedList, state.activeUserProfileId);
  }

  Future<void> _persistUsers(List<UserProfile> users, String activeId) async {
    final prefs = await SharedPreferences.getInstance();
    // Profile/history JSON can be large; keep encoding off the UI isolate.
    final profileJson = await compute(
      _encodeUserProfilesJson,
      users.map((user) => user.toJson()).toList(growable: false),
    );
    await prefs.setString(_usersKey, profileJson);
    await prefs.setString(_activeUserKey, activeId);
  }

  Future<void> loadEpgFromUrl(String url) async {
    state = state.copyWith(isLoading: true, statusMessage: 'Baixando guia XMLTV...');
    try {
      final parsed = await EpgService.fetchAndParse(url);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_epgUrlKey, url);
      state = state.copyWith(
        epgByChannel: parsed,
        activeEpgUrl: url,
        isLoading: false,
        statusMessage: 'EPG atualizado (${parsed.length} canais sincronizados).',
      );
    } catch (e) {
      state = state.copyWith(isLoading: false, statusMessage: 'Erro ao carregar EPG: $e');
    }
  }

  Future<void> addM3uPlaylist(String name, String url, {String? epgUrl}) async {
    final cleanName = name.trim().isEmpty ? 'Lista IPTV' : name.trim();
    final cleanUrl = url.trim();

    // Auto-detecção universal: se o link M3U for de painel Xtream (get.php?username=...&password=...),
    // carrega direto via API Xtream para obter 100% das categorias, capas e séries organizadas!
    try {
      final uri = Uri.tryParse(cleanUrl);
      if (uri != null &&
          uri.hasScheme &&
          uri.host.isNotEmpty &&
          uri.path.toLowerCase().contains('get.php') &&
          (uri.queryParameters['username']?.isNotEmpty == true) &&
          (uri.queryParameters['password']?.isNotEmpty == true)) {
        final serverOrigin = '${uri.scheme}://${uri.host}${uri.hasPort ? ':${uri.port}' : ''}';
        final prevCount = state.items.length;
        await addXtreamProfile(
          name: cleanName,
          serverUrl: serverOrigin,
          username: uri.queryParameters['username']!,
          password: uri.queryParameters['password']!,
        );
        if (!(state.statusMessage ?? '').startsWith('Erro') && state.items.length >= prevCount) {
          return;
        }
      }
    } catch (_) {
      // Se o servidor não liberar player_api.php, segue normalmente via parser M3U universal!
    }

    state = state.copyWith(
      isLoading: true,
      statusMessage: 'Baixando lista "$cleanName"...',
    );
    try {
      final rawText = await IptvHttpLoader.loadTextSource(cleanUrl);
      state = state.copyWith(
        isLoading: true,
        statusMessage: 'Processando canais e filmes...',
      );

      final parsed = await compute(_parseM3uIsolate, rawText);
      if (parsed.isEmpty) {
        throw Exception(
          'Nenhum canal encontrado. Verifique se o link é uma lista M3U/M3U8 válida (começa com #EXTM3U ou #EXTINF).',
        );
      }

      final groupedSeries = _groupM3uSeries(parsed);
      final profile = PlaylistProfile(
        id: 'm3u_${DateTime.now().millisecondsSinceEpoch}',
        name: cleanName,
        type: 'm3u',
        url: cleanUrl,
        epgUrl: (epgUrl != null && epgUrl.trim().isNotEmpty) ? epgUrl.trim() : null,
      );
      final updatedProfiles = _upsertProfile(state.profiles, profile);
      final nextItems = [...parsed, ..._demoShowcaseItems];
      final nextSeries = [...groupedSeries, ..._demoSeriesShows];
      await _persistProfiles(updatedProfiles);
      await _saveCatalogCache(nextItems, nextSeries);

      state = state.copyWith(
        profiles: updatedProfiles,
        items: nextItems,
        seriesShows: nextSeries,
        isLoading: false,
        statusMessage: '${parsed.length} itens carregados de "$cleanName"!',
      );

      if (epgUrl != null && epgUrl.trim().isNotEmpty) {
        await loadEpgFromUrl(epgUrl.trim());
      }
    } catch (e) {
      state = state.copyWith(
        isLoading: false,
        statusMessage: 'Erro ao carregar M3U: $e',
      );
    }
  }

  Future<void> reloadSavedPlaylist(PlaylistProfile profile) async {
    if (profile.type == 'xtream' && profile.username != null && profile.password != null) {
      await addXtreamProfile(
        name: profile.name,
        serverUrl: profile.url,
        username: profile.username!,
        password: profile.password!,
      );
    } else if (profile.type == 'stalker' && profile.username != null) {
      await addStalkerPortal(
        name: profile.name,
        portalUrl: profile.url,
        macAddress: profile.username!,
      );
    } else {
      await addM3uPlaylist(profile.name, profile.url, epgUrl: profile.epgUrl);
    }
  }

  Future<void> updatePlaylistProfile(PlaylistProfile updated) async {
    final nextProfiles = state.profiles
        .map((p) => p.id == updated.id ? updated : p)
        .toList();
    await _persistProfiles(nextProfiles);
    state = state.copyWith(
      profiles: nextProfiles,
      statusMessage: 'Lista "${updated.name}" atualizada. Recarregando...',
    );
    await reloadSavedPlaylist(updated);
  }

  Future<void> deletePlaylistProfile(String profileId) async {
    final removed = state.profiles.where((p) => p.id == profileId).firstOrNull;
    final nextProfiles = state.profiles.where((p) => p.id != profileId).toList();
    await _persistProfiles(nextProfiles);

    if (nextProfiles.isEmpty) {
      state = state.copyWith(
        profiles: nextProfiles,
        items: _demoShowcaseItems,
        seriesShows: _demoSeriesShows,
        statusMessage: 'Lista "${removed?.name ?? ''}" excluída.',
      );
    } else {
      state = state.copyWith(
        profiles: nextProfiles,
        statusMessage: 'Lista "${removed?.name ?? ''}" excluída. Recarregando lista ativa...',
      );
      await reloadSavedPlaylist(nextProfiles.last);
    }
  }

  void clearStatusMessage() {
    state = state.copyWith(statusMessage: null);
  }

  Future<void> addXtreamProfile({
    required String name,
    required String serverUrl,
    required String username,
    required String password,
  }) async {
    state = state.copyWith(isLoading: true, statusMessage: 'Conectando ao servidor Xtream...');
    try {
      final client = XtreamClient(
        serverUrl: serverUrl,
        username: username,
        password: password,
      );
      final incomingProbe = PlaylistProfile(
        id: 'xt_${DateTime.now().millisecondsSinceEpoch}',
        name: name,
        type: 'xtream',
        url: client.baseUrl,
        username: username,
        password: password,
      );
      final existingIdx = state.profiles.indexWhere(
        (p) => _profileKey(p) == _profileKey(incomingProbe),
      );
      final profileId =
          existingIdx >= 0 ? state.profiles[existingIdx].id : incomingProbe.id;

      await client.authenticate();
      final live = await client.fetchLiveStreams(profileId: profileId);
      final vod = await client.fetchVodMovies(profileId: profileId);
      final series = await client.fetchSeries(profileId: profileId);

      final profile = PlaylistProfile(
        id: profileId,
        name: name,
        type: 'xtream',
        url: client.baseUrl,
        username: username,
        password: password,
        epgUrl: client.xmltvEpgUrl,
      );
      final updatedProfiles = _upsertProfile(state.profiles, profile);
      final nextItems = [...live, ...vod, ..._demoShowcaseItems];
      final nextSeries = [...series, ..._demoSeriesShows];
      await _persistProfiles(updatedProfiles);
      await _saveCatalogCache(nextItems, nextSeries);

      state = state.copyWith(
        profiles: updatedProfiles,
        items: nextItems,
        seriesShows: nextSeries,
        isLoading: false,
        statusMessage: '${live.length} canais, ${vod.length} filmes e ${series.length} séries carregados.',
      );

      await loadEpgFromUrl(client.xmltvEpgUrl);
    } catch (e) {
      state = state.copyWith(isLoading: false, statusMessage: 'Erro Xtream: $e');
    }
  }

  Future<void> addStalkerPortal({
    required String name,
    required String portalUrl,
    required String macAddress,
  }) async {
    state = state.copyWith(isLoading: true, statusMessage: 'Autenticando portal Stalker/MAC...');
    try {
      final client = StalkerClient(portalUrl: portalUrl, macAddress: macAddress);
      await client.handshake();
      final live = await client.fetchLiveChannels();

      final profile = PlaylistProfile(
        id: 'stk_${DateTime.now().millisecondsSinceEpoch}',
        name: name,
        type: 'stalker',
        url: portalUrl,
        username: macAddress.trim().toUpperCase(),
      );
      final updatedProfiles = _upsertProfile(state.profiles, profile);
      final nextItems = [...live, ..._demoShowcaseItems];
      await _persistProfiles(updatedProfiles);
      await _saveCatalogCache(nextItems, state.seriesShows);

      state = state.copyWith(
        profiles: updatedProfiles,
        items: nextItems,
        isLoading: false,
        statusMessage: '${live.length} canais carregados do portal Stalker.',
      );
    } catch (e) {
      state = state.copyWith(isLoading: false, statusMessage: 'Erro Stalker/MAC: $e');
    }
  }

  Future<SeriesShow> loadSeriesSeasonsIfNeeded(SeriesShow show) async {
    if (show.seasons.isNotEmpty) return show;

    List<SeriesSeason> seasons = const [];
    Object? lastError;
    final xtreamId = show.xtreamSeriesId?.trim();

    if (xtreamId != null && xtreamId.isNotEmpty) {
      final candidates = state.profiles
          .where((p) =>
              p.type == 'xtream' &&
              p.url.isNotEmpty &&
              p.username != null &&
              p.password != null)
          .toList();
      if (candidates.isEmpty) {
        lastError =
            'Nenhuma lista Xtream configurada para buscar os episódios desta série.';
      } else {
        // Tenta primeiro a lista de origem da série; depois as outras, se houver.
        candidates.sort((a, b) => (a.id == show.sourceProfileId ? 0 : 1)
            .compareTo(b.id == show.sourceProfileId ? 0 : 1));
        for (final profile in candidates) {
          try {
            final client = XtreamClient(
              serverUrl: profile.url,
              username: profile.username!,
              password: profile.password!,
            );
            seasons = await client.fetchSeriesSeasons(xtreamId);
            if (seasons.isNotEmpty) break;
          } catch (e) {
            lastError = e;
          }
        }
      }
    }

    // Fallback M3U / cache antigo: reconstrói temporadas a partir dos itens de série carregados.
    if (seasons.isEmpty) {
      final targetTitle = normalizeMovieKey(show.title);
      final regrouped = _groupM3uSeries(state.items);
      for (final candidate in regrouped) {
        if (candidate.id == show.id ||
            (targetTitle.isNotEmpty &&
                normalizeMovieKey(candidate.title) == targetTitle)) {
          seasons = candidate.seasons;
          if (seasons.isNotEmpty) break;
        }
      }
    }

    if (seasons.isEmpty && lastError != null) {
      throw Exception('$lastError');
    }
    if (seasons.isEmpty) return show;

    final updated = show.copyWith(seasons: seasons);
    final nextSeries =
        state.seriesShows.map((s) => s.id == show.id ? updated : s).toList();
    state = state.copyWith(seriesShows: nextSeries);
    await _saveCatalogCache(state.items, nextSeries);
    return updated;
  }

  List<SeriesShow> _groupM3uSeries(List<IptvItem> parsed) {
    final patterns = [
      RegExp(r'^(.*?)[\s\-|:]+?[ST](\d{1,2})\s*[-_.]?\s*E(?:P(?:IS[OÓ]DIO)?\.?)?\s*(\d{1,3})', caseSensitive: false),
      RegExp(r'^(.*?)[\s\-|:]+?(\d{1,2})\s*[xX]\s*(\d{1,3})', caseSensitive: false),
      RegExp(r'^(.*?)[\s\-|:]+?TEMPORADA\s*(\d{1,2})\s*[\-–|:\s]+EP(?:IS[OÓ]DIO)?\.?\s*(\d{1,3})', caseSensitive: false),
      RegExp(r'^(.*?)[\s\-|:]+?EP(?:IS[OÓ]DIO)?\.?\s*(\d{1,3})', caseSensitive: false),
    ];

    final byShow = <String, Map<int, List<SeriesEpisode>>>{};
    final displayTitle = <String, String>{};
    final bestLogo = <String, String>{};
    final maxAdded = <String, int>{};
    final meta = <String, IptvItem>{};

    for (final item in parsed.where((i) => i.contentType == MediaContentType.series)) {
      String showName = item.title;
      int seasonNum = 1;
      int epNum = 1;
      bool matched = false;

      for (int pIdx = 0; pIdx < patterns.length; pIdx++) {
        final m = patterns[pIdx].firstMatch(item.title);
        if (m != null) {
          showName = m.group(1)!.replaceAll(RegExp(r'[\-\|:\s]+$'), '').trim();
          if (pIdx < 3) {
            seasonNum = int.tryParse(m.group(2)!) ?? 1;
            epNum = int.tryParse(m.group(3)!) ?? 1;
          } else {
            seasonNum = 1;
            epNum = int.tryParse(m.group(2)!) ?? 1;
          }
          matched = true;
          break;
        }
      }

      if (!matched || showName.isEmpty) {
        showName = item.title.trim();
      }

      final normKey = '${item.groupTitle.trim().toLowerCase()}::${showName.toLowerCase()}';
      meta.putIfAbsent(normKey, () => item);
      displayTitle.putIfAbsent(normKey, () => showName);
      if (item.logoUrl != null && item.logoUrl!.isNotEmpty && !bestLogo.containsKey(normKey)) {
        bestLogo[normKey] = item.logoUrl!;
      }
      final prevAdded = maxAdded[normKey] ?? 0;
      if (item.addedTimestamp > prevAdded) {
        maxAdded[normKey] = item.addedTimestamp;
      }

      final epList = byShow.putIfAbsent(normKey, () => {}).putIfAbsent(seasonNum, () => []);
      epList.add(
        SeriesEpisode(
          id: item.id,
          seasonNumber: seasonNum,
          episodeNumber: matched ? epNum : (epList.length + 1),
          title: item.title,
          streamUrl: item.streamUrl,
          thumbnailUrl: item.logoUrl ?? bestLogo[normKey],
          qualityBadges: item.qualityBadges,
        ),
      );
    }

    return byShow.entries.map((entry) {
      final base = meta[entry.key]!;
      final cleanTitle = displayTitle[entry.key] ?? base.title;
      final poster = bestLogo[entry.key] ?? base.logoUrl;
      final seasons = entry.value.entries
          .map((se) => SeriesSeason(
                seasonNumber: se.key,
                title: 'Temporada ${se.key}',
                episodes: se.value..sort((a, b) => a.episodeNumber.compareTo(b.episodeNumber)),
              ))
          .toList()
        ..sort((a, b) => a.seasonNumber.compareTo(b.seasonNumber));
      return SeriesShow(
        id: 'm3u_show_${entry.key.hashCode}',
        title: cleanTitle,
        groupTitle: base.groupTitle,
        posterUrl: poster,
        backdropUrl: poster,
        qualityBadges: base.qualityBadges,
        seasons: seasons,
        addedTimestamp: maxAdded[entry.key] ?? base.addedTimestamp,
      );
    }).toList();
  }

  /// Normaliza título de filme para localizar automaticamente outras versões/formatos
  /// do MESMO filme em toda a lista IPTV (ex: 4K, FHD, Dublado, Legendado, H265).
  static String normalizeMovieKey(String rawTitle) {
    var s = rawTitle.toLowerCase();
    // Remove tags entre colchetes/parênteses como [4K], (2024), (LEG), [L], [HDR]
    s = s.replaceAll(RegExp(r'\[[^\]]*\]|\([^)]*\)'), ' ');
    // Remove marcadores comuns de formato/áudio/qualidade
    s = s.replaceAll(
      RegExp(
        r'\b(4k|uhd|2160p|fhd|1080p|hd|720p|sd|h265|h264|hevc|hdr10\+?|hdr|dolby|vision|atmos|5\.1|7\.1|dublado|dub|legendado|leg|dual|cam|ts|web-dl|bluray|nacional)\b',
        caseSensitive: false,
      ),
      ' ',
    );
    s = s.replaceAll(RegExp(r'[^a-z0-9áàâãéêíóôõúç]+'), ' ').trim();
    return s;
  }

  /// Localiza todas as versões da mesma série em qualquer categoria da lista IPTV
  /// (ex: Dublado, Legendado [L], 4K, FHD) comparando o título normalizado.
  List<SeriesShow> findSeriesVariants(SeriesShow show) {
    final targetKey = normalizeMovieKey(show.title);
    if (targetKey.isEmpty) return [show];
    final matches = state.visibleSeries
        .where((s) => normalizeMovieKey(s.title) == targetKey)
        .toList();
    if (!matches.any((s) => s.id == show.id)) {
      matches.insert(0, show);
    }
    return matches;
  }

  List<IptvItem> findMovieVariants(IptvItem movie) {
    final targetKey = normalizeMovieKey(movie.title);
    if (targetKey.length < 2) return [movie];
    final matches = state.visibleItems.where((candidate) {
      if (candidate.contentType != MediaContentType.movie) return false;
      return normalizeMovieKey(candidate.title) == targetKey;
    }).toList();
    if (!matches.any((m) => m.id == movie.id)) {
      matches.insert(0, movie);
    }
    return matches;
  }

  Future<void> updateAvSettings(PlayerAudioVideoSettings next) async {
    state = state.copyWith(avSettings: next);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_avSettingsKey, jsonEncode(next.toJson()));
  }

  /// Carrega sinopse e ficha técnica completa do filme via Xtream `get_vod_info`
  Future<IptvItem> loadMovieDetailsIfNeeded(IptvItem movie) async {
    if (movie.synopsis != null && movie.synopsis!.trim().length > 20) {
      return movie;
    }
    if (!movie.id.startsWith('xt_vod_')) return movie;
    final vodId = movie.id.replaceFirst('xt_vod_', '');
    final candidates = state.profiles.where(
      (p) => p.type == 'xtream' && p.username != null && p.password != null,
    ).toList();
    final profile = candidates.firstWhere(
      (p) => p.id == movie.sourceProfileId,
      orElse: () => candidates.length == 1
          ? candidates.single
          : const PlaylistProfile(id: '', name: '', type: '', url: ''),
    );
    if (profile.url.isEmpty || profile.username == null || profile.password == null) {
      return movie;
    }
    try {
      final client = XtreamClient(
        serverUrl: profile.url,
        username: profile.username!,
        password: profile.password!,
      );
      final info = await client.fetchVodInfo(vodId);
      final parts = <String>[];
      final meta = <String>[
        if ((info['releaseDate'] ?? '').isNotEmpty) info['releaseDate']!,
        if ((info['duration'] ?? '').isNotEmpty) info['duration']!,
        if ((info['genre'] ?? '').isNotEmpty) info['genre']!,
        if ((info['rating'] ?? '').isNotEmpty) '★ ${info['rating']}',
      ];
      if (meta.isNotEmpty) parts.add(meta.join('  •  '));
      if ((info['synopsis'] ?? '').isNotEmpty) parts.add(info['synopsis']!);
      if ((info['director'] ?? '').isNotEmpty) parts.add('Direção: ${info['director']}');
      if ((info['cast'] ?? '').isNotEmpty) parts.add('Elenco: ${info['cast']}');

      if (parts.isEmpty) return movie;
      final updated = movie.copyWith(
        synopsis: parts.join('\n\n'),
        backdropUrl: info['backdropUrl'] ?? movie.backdropUrl,
        castNames: XtreamClient.parseCastList(info['cast']),
        director: info['director'],
      );
      state = state.copyWith(
        items: state.items.map((i) => i.id == movie.id && i.streamUrl == movie.streamUrl ? updated : i).toList(),
      );
      return updated;
    } catch (_) {
      return movie;
    }
  }

  Future<void> _persistProfiles(List<PlaylistProfile> profiles) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _profilesKey,
      jsonEncode(profiles.map((p) => p.toJson()).toList()),
    );
  }
}

final appStateProvider =
    StateNotifierProvider<AppStateNotifier, AppState>((ref) => AppStateNotifier());


List<IptvItem> _parseM3uIsolate(String content) {
  return M3uParser.parse(content);
}
