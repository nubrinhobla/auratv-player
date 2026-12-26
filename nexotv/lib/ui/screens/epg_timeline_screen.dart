import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../core/dvr/dvr_recording_service.dart';
import '../../core/iptv/catchup_url_builder.dart';
import '../../core/iptv/epg_service.dart';
import '../../core/models/iptv_models.dart';
import '../../core/player/aura_player_engine.dart';
import '../../core/storage/playlist_repository.dart';
import '../../core/theme/apple_tv_theme.dart';

/// Grade visual de EPG em Timeline no estilo Apple TV (tvOS):
/// - Cabeçalho cinematográfico em Liquid Glass que atualiza ao focar qualquer programa
/// - Eixo de tempo sincronizado (intervalos de 30 min, -2h a +12h)
/// - Linha vertical luminosa "Agora" atualizada em tempo real
/// - Navegação fluida via D-Pad (Android TV 14) e Mouse/Teclado (Windows)
class EpgTimelineScreen extends ConsumerStatefulWidget {
  final ValueChanged<IptvItem> onPlayChannel;
  final VoidCallback onRequestSidebarFocus;
  final bool Function(LogicalKeyboardKey) onMoveFocusGlobally;

  const EpgTimelineScreen({
    super.key,
    required this.onPlayChannel,
    required this.onRequestSidebarFocus,
    required this.onMoveFocusGlobally,
  });

  @override
  ConsumerState<EpgTimelineScreen> createState() => _EpgTimelineScreenState();
}

class _EpgTimelineScreenState extends ConsumerState<EpgTimelineScreen> {
  static const double _pixelsPerMinute = 4.6;
  static const double _channelColumnWidth = 88;
  static const double _rowHeight = 68;
  static const int _hoursBefore = 2;
  static const int _hoursAfter = 12;

  late DateTime _now;
  late DateTime _timelineStart;
  late DateTime _timelineEnd;
  Timer? _clockTimer;
  Timer? _previewDebounce;
  final TextEditingController _channelSearchController = TextEditingController();
  String _channelSearch = '';
  AuraPlayerEngine? _previewEngine;
  IptvItem? _previewChannel;
  bool _previewLoading = false;
  String? _previewError;
  int _previewGeneration = 0;

  final ScrollController _headerHorizontalCtrl = ScrollController();
  final ScrollController _gridHorizontalCtrl = ScrollController();
  final ScrollController _channelVerticalCtrl = ScrollController();
  final ScrollController _gridVerticalCtrl = ScrollController();
  bool _syncingH = false;
  bool _syncingV = false;

  String _selectedGroup = 'Todos';
  int _dayOffset = 0; // 0 = Hoje, -1..-7 = Voltar até 7 dias (Catch-Up)
  IptvItem? _focusedChannel;
  EpgProgram? _focusedProgram;
  int _focusedRowIdx = 0;
  final FocusNode _epgFocusNode = FocusNode(debugLabel: 'epg_navigation');
  final FocusNode _epgTimelineFocusNode = FocusNode(debugLabel: 'epg_timeline');
  final FocusNode _epgFirstGroupFocusNode = FocusNode(debugLabel: 'epg_first_group');
  final FocusScopeNode _epgControlsFocusScopeNode =
      FocusScopeNode(debugLabel: 'epg_filters_and_actions');

  final DateFormat _timeFmt = DateFormat('HH:mm');

  @override
  void initState() {
    super.initState();
    _recomputeWindow();
    _setupSyncedScroll();

    _clockTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) {
        setState(() => _now = DateTime.now());
      }
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _epgFirstGroupFocusNode.requestFocus();
      _jumpToNow(animate: false);
    });
  }

  void _recomputeWindow() {
    _now = DateTime.now();
    final anchor = _dayOffset == 0
        ? DateTime(_now.year, _now.month, _now.day, _now.hour, _now.minute >= 30 ? 30 : 0)
        : DateTime(_now.year, _now.month, _now.day).add(Duration(days: _dayOffset));
    _timelineStart = _dayOffset == 0 ? anchor.subtract(const Duration(hours: _hoursBefore)) : anchor;
    _timelineEnd = _dayOffset == 0 ? anchor.add(const Duration(hours: _hoursAfter)) : anchor.add(const Duration(hours: 24));
  }

  void _setupSyncedScroll() {
    _gridHorizontalCtrl.addListener(() {
      if (_syncingH) return;
      _syncingH = true;
      if (_headerHorizontalCtrl.hasClients) {
        _headerHorizontalCtrl.jumpTo(_gridHorizontalCtrl.offset);
      }
      _syncingH = false;
    });
    _headerHorizontalCtrl.addListener(() {
      if (_syncingH) return;
      _syncingH = true;
      if (_gridHorizontalCtrl.hasClients) {
        _gridHorizontalCtrl.jumpTo(_headerHorizontalCtrl.offset);
      }
      _syncingH = false;
    });
    _gridVerticalCtrl.addListener(() {
      if (_syncingV) return;
      _syncingV = true;
      if (_channelVerticalCtrl.hasClients) {
        _channelVerticalCtrl.jumpTo(_gridVerticalCtrl.offset);
      }
      _syncingV = false;
    });
    _channelVerticalCtrl.addListener(() {
      if (_syncingV) return;
      _syncingV = true;
      if (_gridVerticalCtrl.hasClients) {
        _gridVerticalCtrl.jumpTo(_channelVerticalCtrl.offset);
      }
      _syncingV = false;
    });
  }

  double get _totalTimelineWidth =>
      _timelineEnd.difference(_timelineStart).inMinutes * _pixelsPerMinute;

  double get _nowOffsetPx =>
      _now.difference(_timelineStart).inMinutes * _pixelsPerMinute;

  void _jumpToNow({bool animate = true}) {
    if (!_gridHorizontalCtrl.hasClients) return;
    final target = (_nowOffsetPx - 140).clamp(
      0.0,
      _gridHorizontalCtrl.position.maxScrollExtent,
    );
    if (animate) {
      _gridHorizontalCtrl.animateTo(
        target,
        duration: const Duration(milliseconds: 360),
        curve: Curves.easeOutCubic,
      );
    } else {
      _gridHorizontalCtrl.jumpTo(target);
    }
  }

  Future<void> _stopPreviewForPlayback() async {
    _previewGeneration++;
    _previewDebounce?.cancel();
    _previewDebounce = null;
    final engine = _previewEngine;
    _previewEngine = null;
    _previewChannel = null;
    _previewLoading = false;
    if (engine != null) {
      try {
        await engine.pause();
      } catch (_) {}
      try {
        await engine.dispose();
      } catch (_) {}
    }
  }

  Future<void> _playLiveChannel(IptvItem channel) async {
    await _stopPreviewForPlayback();
    widget.onPlayChannel(channel);
  }

  void _queueChannelPreview(IptvItem? channel) {
    if (!mounted) return;
    if (_previewChannel?.id == channel?.id &&
        (_previewEngine != null || _previewLoading)) return;

    _previewDebounce?.cancel();
    final generation = ++_previewGeneration;
    final oldEngine = _previewEngine;
    _previewEngine = null;
    setState(() {
      _previewChannel = channel;
      _previewLoading = channel != null;
      _previewError = null;
    });
    if (oldEngine != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(oldEngine.dispose());
      });
    }
    if (channel == null) return;
    _previewDebounce = Timer(const Duration(milliseconds: 350), () {
      unawaited(_loadChannelPreview(channel, generation));
    });
  }

  Future<void> _loadChannelPreview(IptvItem channel, int generation) async {
    if (!mounted || generation != _previewGeneration) return;
    if (channel.streamUrl.trim().isEmpty) {
      setState(() {
        _previewLoading = false;
        _previewError = 'Este canal não possui um endereço de transmissão.';
      });
      return;
    }

    final engine = AuraPlayerEngine.createForCurrentPlatform(
      ref.read(appStateProvider).avSettings,
    );
    try {
      await engine.initialize(ref.read(appStateProvider).avSettings);
      if (!mounted || generation != _previewGeneration) {
        await engine.dispose();
        return;
      }
      _previewEngine = engine;
      setState(() => _previewLoading = true);
      // Mute both before and after open: Windows used to force volume back to
      // 100% during open, while Android retains the player's current volume.
      await engine.setVolume(0);
      await engine.open(channel);
      await engine.setVolume(0);
      await engine.play();
      if (mounted && generation == _previewGeneration) {
        setState(() => _previewLoading = false);
      }
    } catch (error) {
      if (identical(_previewEngine, engine)) _previewEngine = null;
      await engine.dispose();
      if (mounted && generation == _previewGeneration) {
        setState(() {
          _previewLoading = false;
          _previewError = 'Prévia indisponível';
        });
      }
    }
  }

  void _showEpgUrlDialog() {
    final currentUrl = ref.read(appStateProvider).activeEpgUrl ?? '';
    final ctrl = TextEditingController(text: currentUrl);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppleTvColors.cinemaSurface,
        title: const Text('Configurar Fonte XMLTV (EPG)'),
        content: SizedBox(
          width: 480,
          child: TextField(
            controller: ctrl,
            decoration: const InputDecoration(
              labelText: 'URL do arquivo XMLTV (.xml ou .xml.gz)',
              hintText: 'https://exemplo.com/epg.xml.gz',
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () {
              final url = ctrl.text.trim();
              Navigator.pop(ctx);
              if (url.isNotEmpty) {
                ref.read(appStateProvider.notifier).loadEpgFromUrl(url);
              }
            },
            child: const Text('Sincronizar'),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    _previewDebounce?.cancel();
    _channelSearchController.dispose();
    final previewEngine = _previewEngine;
    _previewEngine = null;
    if (previewEngine != null) unawaited(previewEngine.dispose());
    _headerHorizontalCtrl.dispose();
    _gridHorizontalCtrl.dispose();
    _channelVerticalCtrl.dispose();
    _gridVerticalCtrl.dispose();
    _epgFocusNode.dispose();
    _epgTimelineFocusNode.dispose();
    _epgFirstGroupFocusNode.dispose();
    _epgControlsFocusScopeNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final appState = ref.watch(appStateProvider);
    final liveChannels = appState.items
        .where((i) => i.contentType == MediaContentType.live)
        .toList();

    final groups = <String>{'Todos', ...liveChannels.map((c) => c.groupTitle)}.toList();
    final maxCatchupDays = liveChannels
        .where(CatchupUrlBuilder.hasCatchupSupport)
        .map(CatchupUrlBuilder.retentionDays)
        .fold<int>(0, (maxDays, days) => days > maxDays ? days : maxDays)
        .clamp(0, 30)
        .toInt();
    if (_dayOffset < -maxCatchupDays) _dayOffset = -maxCatchupDays;
    final groupChannels = _selectedGroup == 'Todos'
        ? liveChannels
        : liveChannels.where((c) => c.groupTitle == _selectedGroup).toList();
    final searchTerm = _channelSearch.trim().toLowerCase();
    final visibleChannels = searchTerm.isEmpty
        ? groupChannels
        : groupChannels.where((channel) {
            final channelMatches = '${channel.title} ${channel.groupTitle}'
                .toLowerCase()
                .contains(searchTerm);
            final programMatches = EpgService.programsForChannel(channel, appState.epgByChannel)
                .any((program) => '${program.title} ${program.description}'.toLowerCase().contains(searchTerm));
            return channelMatches || programMatches;
          }).toList();

    // Inicializa foco padrão no primeiro canal/programa atual
    if (visibleChannels.isNotEmpty &&
        (_focusedChannel == null || !visibleChannels.any((channel) => channel.id == _focusedChannel!.id))) {
      final first = visibleChannels.first;
      _focusedRowIdx = 0;
      final progs = EpgService.programsForChannel(first, appState.epgByChannel);
      _focusedChannel = first;
      _focusedProgram = EpgService.currentProgram(progs, _now) ??
          (progs.isNotEmpty ? progs.first : null);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _queueChannelPreview(first);
      });
    }

    return Focus(
      focusNode: _epgFocusNode,
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        // Dentro da grade, setas movem a seleção do guia e escapam para os
        // controles/painéis nas bordas; fora dela, o shell faz a navegação global.
        if (!_epgTimelineFocusNode.hasFocus || _epgControlsFocusScopeNode.hasFocus) {
          return KeyEventResult.ignored;
        }
        final k = event.logicalKey;
        if (k == LogicalKeyboardKey.arrowDown) {
          if (_focusedRowIdx >= visibleChannels.length - 1) {
            return widget.onMoveFocusGlobally(k)
                ? KeyEventResult.handled
                : KeyEventResult.ignored;
          }
          _epgTimelineFocusNode.requestFocus();
          _moveEpgSelection(rowDelta: 1, programDelta: 0, channels: visibleChannels, epgMap: appState.epgByChannel);
          return KeyEventResult.handled;
        } else if (k == LogicalKeyboardKey.arrowUp) {
          if (_focusedRowIdx <= 0) {
            _epgFirstGroupFocusNode.requestFocus();
          } else {
            _epgTimelineFocusNode.requestFocus();
            _moveEpgSelection(rowDelta: -1, programDelta: 0, channels: visibleChannels, epgMap: appState.epgByChannel);
          }
          return KeyEventResult.handled;
        } else if (k == LogicalKeyboardKey.arrowRight) {
          if (_isAtLastProgram(visibleChannels, appState.epgByChannel)) {
            return widget.onMoveFocusGlobally(k)
                ? KeyEventResult.handled
                : KeyEventResult.ignored;
          }
          _epgTimelineFocusNode.requestFocus();
          _moveEpgSelection(rowDelta: 0, programDelta: 1, channels: visibleChannels, epgMap: appState.epgByChannel);
          return KeyEventResult.handled;
        } else if (k == LogicalKeyboardKey.arrowLeft) {
          if (_isAtFirstProgram(visibleChannels, appState.epgByChannel)) {
            widget.onRequestSidebarFocus();
          } else {
            _epgTimelineFocusNode.requestFocus();
            _moveEpgSelection(rowDelta: 0, programDelta: -1, channels: visibleChannels, epgMap: appState.epgByChannel);
          }
          return KeyEventResult.handled;
        } else if (k == LogicalKeyboardKey.enter ||
            k == LogicalKeyboardKey.select ||
            k == LogicalKeyboardKey.numpadEnter ||
            k == LogicalKeyboardKey.gameButtonA) {
          final channel = _focusedChannel;
          final program = _focusedProgram;
          if (channel != null) {
            unawaited(_playProgramChannel(
              channel,
              program,
              program != null &&
                  CatchupUrlBuilder.canReplay(channel, program, _now),
            ));
          }
          return KeyEventResult.handled;
        } else if (k == LogicalKeyboardKey.keyN) {
          setState(() {
            _dayOffset = 0;
            _recomputeWindow();
          });
          _jumpToNow(animate: true);
          return KeyEventResult.handled;
        } else if (k == LogicalKeyboardKey.keyR && _focusedChannel != null && _focusedProgram != null) {
          ref.read(dvrControllerProvider.notifier).scheduleFromEpg(_focusedChannel!, _focusedProgram!);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Padding(
      padding: const EdgeInsets.only(top: 24),
      child: Column(
        children: [
          FocusScope(
            node: _epgControlsFocusScopeNode,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _buildProgramPreviewHeader(),
                const SizedBox(height: 12),
                Focus(
                  onKeyEvent: (_, event) {
                    if (event is! KeyDownEvent) return KeyEventResult.ignored;
                    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
                      _epgTimelineFocusNode.requestFocus();
                      return KeyEventResult.handled;
                    }
                    if (event.logicalKey == LogicalKeyboardKey.arrowUp &&
                        _epgFirstGroupFocusNode.hasFocus) {
                      widget.onRequestSidebarFocus();
                      return KeyEventResult.handled;
                    }
                    return KeyEventResult.ignored;
                  },
                  child: _buildCategoryAndActionBar(groups, maxCatchupDays),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: Focus(
              focusNode: _epgTimelineFocusNode,
              child: visibleChannels.isEmpty
                  ? const Center(
                      child: Text(
                        'Nenhum canal ao vivo encontrado. Adicione uma lista M3U ou Xtream.',
                      ),
                    )
                  : _buildTimelineBody(visibleChannels, appState.epgByChannel),
            ),
          ),
        ],
      ),
    ),
    );
  }

  Widget _buildProgramPreviewHeader() {
    final channel = _focusedChannel;
    final program = _focusedProgram;
    final isLive = program != null && program.isAiringAt(_now);
    final isPast = program != null && program.end.isBefore(_now);
    final hasCatchup = channel != null &&
        program != null &&
        CatchupUrlBuilder.canReplay(channel, program, _now);
    final appState = ref.watch(appStateProvider);
    final favorite = channel != null && appState.activeUser.favoriteIds.contains(channel.id);
    final programs = channel == null
        ? const <EpgProgram>[]
        : EpgService.programsForChannel(channel, appState.epgByChannel);
    EpgProgram? nextProgram;
    final nextAfter = program?.end ?? _now;
    for (final candidate in programs) {
      if (candidate.start.isAfter(nextAfter)) {
        nextProgram = candidate;
        break;
      }
    }

    final timeLabel = program == null
        ? ''
        : '${_timeFmt.format(program.start)} - ${_timeFmt.format(program.end)}';
    final programStatus = program == null
        ? 'Guia de programação'
        : isLive
            ? 'No ar agora'
            : isPast
                ? 'Programa encerrado'
                : 'Começa em ${program.start.difference(_now).inMinutes.clamp(0, 999)} min';

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 760;
          if (compact) {
            return SizedBox(
              height: 176,
              child: _buildCompactProgramPanel(
                channel: channel,
                program: program,
                status: programStatus,
                timeLabel: timeLabel,
                hasCatchup: hasCatchup,
              ),
            );
          }
          final previewWidth =
              (constraints.maxWidth * 0.30).clamp(280.0, 405.0).toDouble();
          final showUpNext = constraints.maxWidth >= 1120;
          return SizedBox(
            height: 240,
            child: Row(
              children: [
                SizedBox(
                  width: previewWidth,
                  child: _buildLivePreviewPanel(channel),
                ),
                const SizedBox(width: 18),
                Expanded(
                  child: _buildCurrentProgramPanel(
                    channel: channel,
                    program: program,
                    isLive: isLive,
                    isPast: isPast,
                    hasCatchup: hasCatchup,
                    favorite: favorite,
                    status: programStatus,
                    timeLabel: timeLabel,
                  ),
                ),
                if (showUpNext) ...[
                  const SizedBox(width: 18),
                  SizedBox(
                    width: 292,
                    child: _buildUpNextPanel(channel, nextProgram),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildCompactProgramPanel({
    required IptvItem? channel,
    required EpgProgram? program,
    required String status,
    required String timeLabel,
    required bool hasCatchup,
  }) =>
      Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
        decoration: BoxDecoration(
          color: const Color(0xFF1A1A1B),
          border: Border.all(color: const Color(0xFF29292C)),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.live_tv_rounded,
                    size: 16, color: Color(0xFFB58BFF)),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    channel?.title ?? 'Guia de programação',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: Colors.white70),
                  ),
                ),
                if (timeLabel.isNotEmpty)
                  Text(timeLabel,
                      style: const TextStyle(
                          fontSize: 11, color: Colors.white60)),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              program?.title ?? channel?.title ?? 'Selecione um programa',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  fontSize: 19, fontWeight: FontWeight.w800, color: Colors.white),
            ),
            const SizedBox(height: 5),
            Text(status,
                style: const TextStyle(fontSize: 11, color: Colors.white60)),
            const Spacer(),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.icon(
                onPressed: channel == null
                    ? null
                    : () => unawaited(
                          _playProgramChannel(channel, program, hasCatchup),
                        ),
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: const Color(0xFF151515),
                  minimumSize: const Size(132, 36),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                ),
                icon: Icon(
                  hasCatchup ? Icons.replay_rounded : Icons.play_arrow_rounded,
                  size: 17,
                ),
                label: Text(hasCatchup ? 'Assistir reprise' : 'Assistir agora',
                    style: const TextStyle(
                        fontSize: 11, fontWeight: FontWeight.w800)),
              ),
            ),
          ],
        ),
      );

  Widget _buildLivePreviewPanel(IptvItem? channel) => ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Container(
          decoration: BoxDecoration(
            color: const Color(0xFF090909),
            border: Border.all(color: const Color(0xFF2C2C2F)),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (_previewEngine != null)
                _previewEngine!.buildVideoSurface(context)
              else
                Container(
                  color: const Color(0xFF050505),
                  alignment: Alignment.center,
                  child: _previewLoading
                      ? const SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white70),
                        )
                      : Icon(
                          channel == null ? Icons.live_tv_rounded : Icons.signal_wifi_connected_no_internet_4_rounded,
                          size: 38,
                          color: Colors.white38,
                        ),
                ),
              if (channel == null || _previewError != null)
                Positioned.fill(
                  child: Container(
                    color: const Color(0x66000000),
                    alignment: Alignment.center,
                    padding: const EdgeInsets.all(18),
                    child: Text(
                      _previewError ?? 'Selecione um canal na grade para ver a prévia ao vivo.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 12, color: Colors.white70),
                    ),
                  ),
                ),
              if (channel != null)
                Positioned(
                  top: 10,
                  right: 10,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFFE04443),
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: const Text('VIVO', style: TextStyle(fontSize: 9, fontWeight: FontWeight.w900)),
                  ),
                ),
              if (_previewLoading && _previewEngine != null)
                const Positioned(
                  top: 10,
                  left: 10,
                  child: SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white70),
                  ),
                ),
              if (channel != null)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(12, 20, 12, 10),
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Colors.transparent, Color(0xD9000000)],
                      ),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.volume_off_rounded, size: 14, color: Colors.white70),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'Prévia ao vivo · ${channel.title}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: Colors.white),
                          ),
                        ),
                        if (channel.qualityBadges.isNotEmpty)
                          Text(channel.qualityBadges.first, style: const TextStyle(fontSize: 9, color: Colors.white70)),
                      ],
                    ),
                  ),
                ),
              if (channel != null)
                Positioned.fill(
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      onTap: () => unawaited(_playLiveChannel(channel)),
                      child: const SizedBox.expand(),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );

  Widget _buildCurrentProgramPanel({
    required IptvItem? channel,
    required EpgProgram? program,
    required bool isLive,
    required bool isPast,
    required bool hasCatchup,
    required bool favorite,
    required String status,
    required String timeLabel,
  }) {
    final badges = <String>[
      if (channel != null) ...channel.qualityBadges.take(2),
    ];
    final detailLine = [
      if (channel != null) channel.title,
      ...badges,
      if (timeLabel.isNotEmpty) timeLabel,
      if (status.isNotEmpty) status,
    ].join(' · ');
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 13, 14, 12),
      decoration: BoxDecoration(
        color: const Color(0xFF1A1A1B),
        border: Border.all(color: const Color(0xFF29292C)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 20,
                height: 16,
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(4)),
                child: Icon(Icons.live_tv_rounded, size: 12, color: Colors.black.withOpacity(0.8)),
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  detailLine.isEmpty ? 'Selecione um programa na grade' : detailLine,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: Color(0xFFB6B6BA)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 9),
          Text(
            program?.title ?? channel?.title ?? 'Guia de programação',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 23, height: 1.1, fontWeight: FontWeight.w800, color: Colors.white),
          ),
          const SizedBox(height: 8),
          Container(height: 2, color: const Color(0xFF8C8C90)),
          const SizedBox(height: 9),
          Expanded(
            child: Text(
              program?.description ?? channel?.synopsis ?? 'Selecione um canal para acompanhar a programação.',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11.5, height: 1.3, color: Color(0xFFB6B6BA)),
            ),
          ),
          Row(
            children: [
              FilledButton.icon(
                onPressed: channel == null
                    ? null
                    : () => unawaited(
                          _playProgramChannel(channel, program, hasCatchup),
                        ),
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: const Color(0xFF151515),
                  minimumSize: const Size(122, 36),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                ),
                icon: Icon(
                  hasCatchup ? Icons.replay_rounded : Icons.play_arrow_rounded,
                  size: 18,
                ),
                label: Text(
                  hasCatchup ? 'Assistir reprise' : 'Assistir agora',
                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800),
                ),
              ),
              const SizedBox(width: 7),
              _epgIconButton(
                icon: favorite ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                tooltip: favorite ? 'Remover dos favoritos' : 'Favoritar canal',
                color: favorite ? const Color(0xFFE85865) : Colors.white,
                onPressed: channel == null ? null : () => ref.read(appStateProvider.notifier).toggleFavorite(channel.id),
              ),
              const SizedBox(width: 6),
              _epgIconButton(
                icon: Icons.playlist_add_rounded,
                tooltip: 'Adicionar a uma lista',
                onPressed: channel == null ? null : () => _showChannelCollectionDialog(channel),
              ),
              const SizedBox(width: 6),
              _epgIconButton(
                icon: Icons.notifications_none_rounded,
                tooltip: 'Criar lembrete',
                onPressed: () => _showReminderNotConfigured(),
              ),
              const SizedBox(width: 6),
              _epgIconButton(
                icon: Icons.fiber_manual_record_rounded,
                tooltip: 'Gravar programa',
                color: AppleTvColors.liveRed,
                onPressed: channel == null || program == null || isPast
                    ? null
                    : () async {
                        await ref.read(dvrControllerProvider.notifier).scheduleFromEpg(channel, program);
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('Gravação DVR agendada: ${program.title}')),
                          );
                        }
                      },
              ),
              const SizedBox(width: 6),
              _epgIconButton(
                icon: Icons.info_outline_rounded,
                tooltip: 'Informações do programa',
                onPressed: program == null ? null : () => _showProgramInformation(program),
              ),
              if (isLive && program != null) ...[
                const SizedBox(width: 10),
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(99),
                    child: LinearProgressIndicator(
                      value: program.progressAt(_now),
                      minHeight: 4,
                      backgroundColor: Colors.white12,
                      color: const Color(0xFFB58BFF),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _epgIconButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback? onPressed,
    Color color = Colors.white,
  }) => SizedBox(
        width: 38,
        height: 36,
        child: Tooltip(
          message: tooltip,
          child: IconButton(
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            onPressed: onPressed,
            icon: Icon(icon, size: 16, color: color),
            style: IconButton.styleFrom(
              foregroundColor: color,
              side: const BorderSide(color: Color(0xFF38383B)),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
          ),
        ),
      );

  Widget _buildUpNextPanel(IptvItem? channel, EpgProgram? nextProgram) => Container(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
        decoration: BoxDecoration(
          color: const Color(0xFF101011),
          border: Border.all(color: const Color(0xFF242427)),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              const Icon(Icons.skip_next_rounded, size: 14, color: Color(0xFFBBBBBF)),
              const SizedBox(width: 5),
              const Text('A seguir', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: Color(0xFFBBBBBF))),
            ]),
            const SizedBox(height: 10),
            Text(
              nextProgram?.title ?? 'Sem próximos programas',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 14, height: 1.2, fontWeight: FontWeight.w800, color: Colors.white),
            ),
            if (nextProgram != null) ...[
              const SizedBox(height: 8),
              Text(
                '${_timeFmt.format(nextProgram.start)} - ${_timeFmt.format(nextProgram.end)}',
                style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: Color(0xFF9F9FA3)),
              ),
              const SizedBox(height: 9),
              Expanded(
                child: Text(
                  nextProgram.description?.isNotEmpty == true
                      ? nextProgram.description!
                      : 'Na sequência em ${channel?.title ?? 'este canal'}.',
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11, height: 1.35, color: Color(0xFFB3B3B7)),
                ),
              ),
            ] else
              const Expanded(
                child: Text('A programação futura deste canal aparecerá aqui.', style: TextStyle(fontSize: 11, color: Color(0xFF858589), height: 1.35)),
              ),
          ],
        ),
      );

  Future<void> _playProgramChannel(
    IptvItem channel,
    EpgProgram? program,
    bool hasCatchup,
  ) async {
    final isPast = program != null && program.end.isBefore(_now);
    // canReplay is true for an airing program as well as a finished one.
    // Start-Over must use the archive URL for both; otherwise the EPG button
    // labelled "Assistir reprise" silently opens the live channel.
    if (program != null && hasCatchup) {
      final profiles = ref.read(appStateProvider).profiles;
      final profile = profiles
              .where((item) => item.id == channel.sourceProfileId)
              .firstOrNull ??
          (profiles.length == 1 ? profiles.first : null);
      final replayItem = CatchupUrlBuilder.buildReplayItem(
        channel: channel,
        program: program,
        profile: profile,
      );
      if (replayItem == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Não foi possível montar o endereço da reprise para este canal.'),
          ),
        );
        return;
      }
      await _stopPreviewForPlayback();
      widget.onPlayChannel(replayItem);
      return;
    }
    if (isPast) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Este canal ou programa não está disponível no arquivo de reprises.'),
        ),
      );
      return;
    }
    await _playLiveChannel(channel);
  }

  Future<void> _showChannelCollectionDialog(IptvItem channel) async {
    final collections = ref.read(appStateProvider).activeUser.favoriteCollections;
    if (collections.isEmpty) {
      _showReminderNotConfigured('Crie uma lista em Favoritos antes de adicionar canais.');
      return;
    }
    final selected = <String>{
      for (final entry in collections.entries)
        if (entry.value.contains(channel.id)) entry.key,
    };
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, refresh) => AlertDialog(
          backgroundColor: AppleTvColors.cinemaSurface,
          title: Text('Adicionar ${channel.title} a uma lista'),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final name in collections.keys)
                  CheckboxListTile(
                    dense: true,
                    value: selected.contains(name),
                    title: Text(name),
                    onChanged: (value) => refresh(() {
                      if (value == true) {
                        selected.add(name);
                      } else {
                        selected.remove(name);
                      }
                    }),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancelar')),
            FilledButton(
              onPressed: () async {
                for (final name in collections.keys) {
                  await ref.read(appStateProvider.notifier).setFavoriteCollectionMembership(
                        collection: name,
                        itemId: channel.id,
                        included: selected.contains(name),
                      );
                }
                if (dialogContext.mounted) Navigator.pop(dialogContext);
              },
              child: const Text('Salvar'),
            ),
          ],
        ),
      ),
    );
  }

  void _showReminderNotConfigured([String message = 'Lembretes de programas ainda não estão configurados neste player.']) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  void _showProgramInformation(EpgProgram program) {
    final description = program.description?.trim();
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppleTvColors.cinemaSurface,
        title: Text(program.title),
        content: Text(description != null && description.isNotEmpty ? description : 'Sem descrição do programa.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Fechar')),
        ],
      ),
    );
  }

  void _selectEpgDay(int dayOffset, List<IptvItem> channels) {
    setState(() {
      _dayOffset = dayOffset;
      _recomputeWindow();
      final channel = _focusedChannel ?? (channels.isEmpty ? null : channels.first);
      if (channel != null) {
        _focusedChannel = channel;
        final programs = EpgService.programsForChannel(
          channel,
          ref.read(appStateProvider).epgByChannel,
        ).where((program) =>
            program.end.isAfter(_timelineStart) &&
            program.start.isBefore(_timelineEnd)).toList();
        _focusedProgram = programs.isEmpty
            ? null
            : EpgService.currentProgram(programs, _timelineStart) ?? programs.first;
      }
    });
    if (_gridHorizontalCtrl.hasClients) _gridHorizontalCtrl.jumpTo(0);
    if (_headerHorizontalCtrl.hasClients) _headerHorizontalCtrl.jumpTo(0);
    if (_focusedChannel != null) _queueChannelPreview(_focusedChannel!);
    _epgTimelineFocusNode.requestFocus();
  }

  String _dayLabel(int dayOffset) {
    if (dayOffset == 0) return 'Hoje';
    final day = DateTime(_now.year, _now.month, _now.day)
        .add(Duration(days: dayOffset));
    if (dayOffset == -1) return 'Ontem · ${DateFormat('dd/MM').format(day)}';
    return DateFormat('dd/MM').format(day);
  }

  Widget _buildDayControls(
    int maxCatchupDays,
    List<IptvItem> channels,
  ) =>
      Row(
        children: [
          IconButton(
            tooltip: 'Dia anterior',
            onPressed: maxCatchupDays > 0 && _dayOffset > -maxCatchupDays
                ? () => _selectEpgDay(_dayOffset - 1, channels)
                : null,
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints.tightFor(width: 40, height: 44),
            icon: const Icon(Icons.chevron_left_rounded, size: 24),
          ),
          Expanded(child: _buildDayPicker(maxCatchupDays, channels)),
          IconButton(
            tooltip: 'Dia seguinte',
            onPressed: _dayOffset < 0
                ? () => _selectEpgDay(_dayOffset + 1, channels)
                : null,
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints.tightFor(width: 40, height: 44),
            icon: const Icon(Icons.chevron_right_rounded, size: 24),
          ),
        ],
      );

  Widget _buildDayPicker(int maxCatchupDays, List<IptvItem> channels) =>
      PopupMenuButton<int>(
        tooltip: 'Escolher dia da programação retroativa',
        enabled: maxCatchupDays > 0,
        onSelected: (day) => _selectEpgDay(day, channels),
        itemBuilder: (context) => [
          for (var day = 0; day >= -maxCatchupDays; day--)
            PopupMenuItem<int>(
              value: day,
              child: Row(
                children: [
                  Icon(
                    day == 0 ? Icons.today_rounded : Icons.history_rounded,
                    size: 17,
                    color: const Color(0xFFB58BFF),
                  ),
                  const SizedBox(width: 9),
                  Text(day == 0 ? 'Hoje' : _dayLabel(day)),
                  if (_dayOffset == day) ...[
                    const Spacer(),
                    const Icon(Icons.check_rounded, size: 16),
                  ],
                ],
              ),
            ),
        ],
        child: Container(
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 11),
          decoration: BoxDecoration(
            color: const Color(0xFF151516),
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: const Color(0xFF343438)),
          ),
          child: Row(
            children: [
              Icon(
                _dayOffset == 0 ? Icons.today_rounded : Icons.history_rounded,
                size: 16,
                color: const Color(0xFFB58BFF),
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  _dayLabel(_dayOffset),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
              ),
              const Icon(Icons.keyboard_arrow_down_rounded,
                  size: 18, color: Color(0xFFB58BFF)),
            ],
          ),
        ),
      );

  Widget _buildGroupPicker(List<String> groups) => Focus(
        focusNode: _epgFirstGroupFocusNode,
        child: PopupMenuButton<String>(
          initialValue: _selectedGroup,
          tooltip: 'Selecionar categoria de canais',
          color: const Color(0xFF171719),
          onSelected: (group) {
            setState(() {
              _selectedGroup = group;
              _focusedRowIdx = 0;
              _focusedChannel = null;
              _focusedProgram = null;
            });
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _epgTimelineFocusNode.requestFocus();
            });
          },
          itemBuilder: (_) => [
            for (final group in groups)
              PopupMenuItem<String>(value: group, child: Text(group)),
          ],
          child: Container(
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              color: const Color(0xFF151516),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Row(
              children: [
                const Icon(Icons.folder_open_rounded,
                    size: 17, color: Color(0xFFB5B5B9)),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _selectedGroup == 'Todos' ? 'Canais' : _selectedGroup,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Colors.white),
                  ),
                ),
                const Icon(Icons.keyboard_arrow_down_rounded,
                    size: 18, color: Color(0xFFB58BFF)),
              ],
            ),
          ),
        ),
      );

  Widget _buildEpgSearchField() => Container(
        height: 40,
        padding: const EdgeInsets.only(left: 11, right: 4),
        decoration: BoxDecoration(
          color: const Color(0xFF151516),
          borderRadius: BorderRadius.circular(9),
        ),
        child: Row(
          children: [
            const Icon(Icons.search_rounded,
                size: 18, color: Color(0xFFB5B5B9)),
            const SizedBox(width: 9),
            Expanded(
              child: TextField(
                controller: _channelSearchController,
                onChanged: (value) => setState(() => _channelSearch = value),
                style: const TextStyle(fontSize: 12, color: Colors.white),
                cursorColor: const Color(0xFFB58BFF),
                decoration: const InputDecoration(
                  border: InputBorder.none,
                  isDense: true,
                  hintText: 'Buscar canais ou programas',
                  hintStyle: TextStyle(fontSize: 12, color: Color(0xFF99999D)),
                ),
              ),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'Concluir busca',
              onPressed: () => FocusScope.of(context).unfocus(),
              icon: const Icon(Icons.arrow_forward_rounded,
                  size: 17, color: Colors.white70),
            ),
          ],
        ),
      );

  Widget _buildEpgActions() => Row(
        mainAxisAlignment: MainAxisAlignment.end,
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: 40,
            child: FilledButton.icon(
              onPressed: _showAskSearchDialog,
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF261733),
                foregroundColor: const Color(0xFFD4A8FF),
                side: const BorderSide(color: Color(0xFF573B6C)),
                padding: const EdgeInsets.symmetric(horizontal: 13),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(9)),
              ),
              icon: const Icon(Icons.auto_awesome_rounded, size: 15),
              label: const Text('Perguntar',
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
            ),
          ),
          const SizedBox(width: 8),
          _toolbarIcon(Icons.refresh_rounded, 'Atualizar guia', _refreshGuide),
          const SizedBox(width: 7),
          _toolbarIcon(Icons.notifications_none_rounded, 'Lembretes',
              _showReminderNotConfigured),
        ],
      );

  Widget _buildCategoryAndActionBar(
    List<String> groups,
    int maxCatchupDays,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 1000;
          final dayControlsWidth = constraints.maxWidth < 520 ? 164.0 : 204.0;
          final categoryWidth =
              (constraints.maxWidth * 0.29).clamp(210.0, 380.0).toDouble();
          final groupPicker = _buildGroupPicker(groups);
          final channels = ref
              .read(appStateProvider)
              .items
              .where((item) => item.contentType == MediaContentType.live)
              .toList();
          final dayControls = _buildDayControls(maxCatchupDays, channels);
          if (compact) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(child: groupPicker),
                    const SizedBox(width: 8),
                    SizedBox(width: dayControlsWidth, child: dayControls),
                  ],
                ),
                const SizedBox(height: 8),
                _buildEpgSearchField(),
                const SizedBox(height: 7),
                _buildEpgActions(),
              ],
            );
          }
          return Row(
            children: [
              SizedBox(width: categoryWidth, child: groupPicker),
              const SizedBox(width: 9),
              SizedBox(width: dayControlsWidth, child: dayControls),
              const SizedBox(width: 10),
              Expanded(child: _buildEpgSearchField()),
              const SizedBox(width: 9),
              _buildEpgActions(),
            ],
          );
        },
      ),
    );
  }

  Widget _toolbarIcon(IconData icon, String tooltip, VoidCallback onPressed) => SizedBox(
        width: 40,
        height: 40,
        child: IconButton(
          tooltip: tooltip,
          onPressed: onPressed,
          icon: Icon(icon, size: 17, color: Colors.white),
          style: IconButton.styleFrom(
            side: const BorderSide(color: Color(0xFF363639)),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
          ),
        ),
      );

  Future<void> _refreshGuide() async {
    final appState = ref.read(appStateProvider);
    final url = appState.activeEpgUrl ??
        appState.profiles.map((profile) => profile.epgUrl).whereType<String>().firstWhere(
              (value) => value.trim().isNotEmpty,
              orElse: () => '',
            );
    if (url.trim().isEmpty) {
      _showEpgUrlDialog();
      return;
    }
    await ref.read(appStateProvider.notifier).loadEpgFromUrl(url);
  }

  Future<void> _showAskSearchDialog() async {
    final controller = TextEditingController(text: _channelSearch);
    final query = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF18181A),
        title: const Text('Perguntar'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Ex.: canais de notícias ao vivo'),
          onSubmitted: (value) => Navigator.pop(dialogContext, value.trim()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, controller.text.trim()), child: const Text('Buscar')),
        ],
      ),
    );
    controller.dispose();
    if (query == null || !mounted) return;
    _channelSearchController.text = query;
    setState(() => _channelSearch = query);
  }

  bool _isAtFirstProgram(
    List<IptvItem> channels,
    Map<String, List<EpgProgram>> epgMap,
  ) {
    if (channels.isEmpty) return true;
    final row = _focusedRowIdx.clamp(0, channels.length - 1);
    final programs = EpgService.programsForChannel(channels[row], epgMap)
        .where((p) => p.end.isAfter(_timelineStart) && p.start.isBefore(_timelineEnd))
        .toList();
    if (programs.isEmpty || _focusedProgram == null) return true;
    final index = programs.indexWhere((p) => p.start == _focusedProgram!.start);
    return index <= 0;
  }

  bool _isAtLastProgram(
    List<IptvItem> channels,
    Map<String, List<EpgProgram>> epgMap,
  ) {
    if (channels.isEmpty) return true;
    final row = _focusedRowIdx.clamp(0, channels.length - 1);
    final programs = EpgService.programsForChannel(channels[row], epgMap)
        .where((p) => p.end.isAfter(_timelineStart) && p.start.isBefore(_timelineEnd))
        .toList();
    if (programs.isEmpty || _focusedProgram == null) return true;
    final index = programs.indexWhere((p) => p.start == _focusedProgram!.start);
    return index < 0 || index >= programs.length - 1;
  }

  void _moveEpgSelection({
    required int rowDelta,
    required int programDelta,
    required List<IptvItem> channels,
    required Map<String, List<EpgProgram>> epgMap,
  }) {
    if (channels.isEmpty) return;
    final nextRow = (_focusedRowIdx + rowDelta).clamp(0, channels.length - 1);
    final ch = channels[nextRow];
    final progs = EpgService.programsForChannel(ch, epgMap)
        .where((p) => p.end.isAfter(_timelineStart) && p.start.isBefore(_timelineEnd))
        .toList();

    EpgProgram? nextProg;
    if (progs.isNotEmpty) {
      if (rowDelta != 0) {
        final anchorTime = _focusedProgram?.start ?? _now;
        nextProg = progs.firstWhere(
          (p) => !p.end.isBefore(anchorTime),
          orElse: () => progs.first,
        );
      } else if (programDelta != 0 && _focusedProgram != null) {
        final curIdx = progs.indexWhere((p) => p.start == _focusedProgram!.start);
        final nextIdx = ((curIdx < 0 ? 0 : curIdx) + programDelta).clamp(0, progs.length - 1);
        nextProg = progs[nextIdx];
      } else {
        nextProg = EpgService.currentProgram(progs, _now) ?? progs.first;
      }
    }

    setState(() {
      _focusedRowIdx = nextRow;
      _focusedChannel = ch;
      _focusedProgram = nextProg;
    });
    _queueChannelPreview(ch);

    // Auto-scroll vertical suave para o canal focado
    if (_gridVerticalCtrl.hasClients) {
      final targetY = (nextRow * _rowHeight - _rowHeight).clamp(
        0.0,
        _gridVerticalCtrl.position.maxScrollExtent,
      );
      _gridVerticalCtrl.animateTo(
        targetY,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
      );
    }

    // Auto-scroll horizontal suave para o programa focado
    if (nextProg != null && _gridHorizontalCtrl.hasClients) {
      final progLeft = nextProg.start.difference(_timelineStart).inMinutes * _pixelsPerMinute;
      final targetX = (progLeft - 140).clamp(
        0.0,
        _gridHorizontalCtrl.position.maxScrollExtent,
      );
      _gridHorizontalCtrl.animateTo(
        targetX,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOutCubic,
      );
    }
  }

  Widget _buildTimelineBody(
    List<IptvItem> channels,
    Map<String, List<EpgProgram>> epgMap,
  ) {
    final hasProgramsInWindow = channels.any((channel) =>
        EpgService.programsForChannel(channel, epgMap).any((program) =>
            program.end.isAfter(_timelineStart) &&
            program.start.isBefore(_timelineEnd)));
    if (!hasProgramsInWindow) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.event_busy_rounded,
                  size: 36, color: Color(0xFF88888D)),
              const SizedBox(height: 12),
              Text(
                'Sem programação EPG para ${_dayLabel(_dayOffset)}',
                textAlign: TextAlign.center,
                style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: Colors.white),
              ),
              const SizedBox(height: 6),
              const Text(
                'A retenção de replay da lista não garante que a fonte XMLTV inclua dias anteriores. Atualize ou configure o EPG para verificar se há grade histórica.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: Colors.white60),
              ),
            ],
          ),
        ),
      );
    }

    final slotCount = _timelineEnd.difference(_timelineStart).inMinutes ~/ 30;
    final slotWidth = 30 * _pixelsPerMinute;

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 4, 14, 12),
      child: Container(
          decoration: const BoxDecoration(
            color: Colors.black,
          ),
          child: Column(
            children: [
              // Sticky Time Header Row
              SizedBox(
                height: 44,
                child: Row(
                  children: [
                    Container(
                      width: _channelColumnWidth,
                      alignment: Alignment.centerLeft,
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      decoration: const BoxDecoration(
                        color: AppleTvColors.elevatedCard,
                        border: Border(
                          right: BorderSide(color: AppleTvColors.glassBorder),
                          bottom: BorderSide(color: AppleTvColors.glassBorder),
                        ),
                      ),
                      child: Text(
                        _dayOffset == 0 ? 'Hoje' : _timeFmt.format(_timelineStart),
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: AppleTvColors.textPrimary,
                        ),
                      ),
                    ),
                    Expanded(
                      child: SingleChildScrollView(
                        controller: _headerHorizontalCtrl,
                        scrollDirection: Axis.horizontal,
                        child: Container(
                          width: _totalTimelineWidth,
                          decoration: const BoxDecoration(
                            color: AppleTvColors.elevatedCard,
                            border: Border(
                              bottom: BorderSide(color: AppleTvColors.glassBorder),
                            ),
                          ),
                          child: Stack(
                            children: [
                              Row(
                                children: [
                                  for (int i = 0; i < slotCount; i++)
                                    Container(
                                      width: slotWidth,
                                      padding: const EdgeInsets.only(left: 12),
                                      alignment: Alignment.centerLeft,
                                      decoration: const BoxDecoration(
                                        border: Border(
                                          left: BorderSide(color: Color(0x18FFFFFF)),
                                        ),
                                      ),
                                      child: Text(
                                        _timeFmt.format(
                                          _timelineStart.add(Duration(minutes: i * 30)),
                                        ),
                                        style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          color: AppleTvColors.textSecondary,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                              // Indicador "Agora" no cabeçalho
                              Positioned(
                                left: _nowOffsetPx - 26,
                                top: 10,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: AppleTvColors.liveRed,
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Text(
                                    _timeFmt.format(_now),
                                    style: const TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w800,
                                      color: Colors.white,
                                    ),
                                  ),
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
              // Main Synchronized Grid
              Expanded(
                child: Row(
                  children: [
                    // Fixed Left Channel Column
                    SizedBox(
                      width: _channelColumnWidth,
                      child: ListView.builder(
                        controller: _channelVerticalCtrl,
                        itemCount: channels.length,
                        itemExtent: _rowHeight,
                        itemBuilder: (_, idx) {
                          final ch = channels[idx];
                          final isSelected = _focusedChannel?.id == ch.id;
                          return InkWell(
                            onTap: () => unawaited(_playLiveChannel(ch)),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 160),
                              padding: const EdgeInsets.symmetric(horizontal: 5),
                              decoration: BoxDecoration(
                                color: isSelected
                                    ? const Color(0x289B6DFF)
                                    : Colors.transparent,
                                border: const Border(
                                  right: BorderSide(color: AppleTvColors.glassBorder),
                                  bottom: BorderSide(color: Color(0x14FFFFFF)),
                                ),
                              ),
                              child: Center(
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: Container(
                                    width: 68,
                                    height: 54,
                                    color: const Color(0xFFF2F2F4),
                                    alignment: Alignment.center,
                                    child: ch.logoUrl != null && ch.logoUrl!.trim().isNotEmpty
                                        ? Image.network(
                                            ch.logoUrl!,
                                            fit: BoxFit.contain,
                                            errorBuilder: (_, __, ___) => _channelLogoFallback(ch),
                                          )
                                        : _channelLogoFallback(ch),
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    // Right Scrollable Program Timeline with Live Playhead Line
                    Expanded(
                      child: SingleChildScrollView(
                        controller: _gridHorizontalCtrl,
                        scrollDirection: Axis.horizontal,
                        child: SizedBox(
                          width: _totalTimelineWidth,
                          child: Stack(
                            children: [
                              ListView.builder(
                                controller: _gridVerticalCtrl,
                                itemCount: channels.length,
                                itemExtent: _rowHeight,
                                itemBuilder: (_, idx) {
                                  final ch = channels[idx];
                                  final programs = EpgService.programsForChannel(ch, epgMap);
                                  return _buildChannelTimelineRow(ch, programs, rowIndex: idx);
                                },
                              ),
                              // Vertical Red Playhead Line ("Agora")
                              Positioned(
                                left: _nowOffsetPx,
                                top: 0,
                                bottom: 0,
                                child: IgnorePointer(
                                  child: Container(
                                    width: 2,
                                    decoration: BoxDecoration(
                                      color: AppleTvColors.liveRed,
                                      boxShadow: [
                                        BoxShadow(
                                          color: AppleTvColors.liveRed.withOpacity(0.65),
                                          blurRadius: 8,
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
                  ],
                ),
              ),
            ],
          ),
        ),
    );
  }

  Widget _channelLogoFallback(IptvItem channel) => Padding(
        padding: const EdgeInsets.all(5),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.live_tv_rounded, size: 19, color: Color(0xFF333338)),
            const SizedBox(height: 3),
            Text(
              channel.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 7, height: 1, fontWeight: FontWeight.w800, color: Color(0xFF333338)),
            ),
          ],
        ),
      );

  Widget _buildChannelTimelineRow(
    IptvItem channel,
    List<EpgProgram> programs, {
    required int rowIndex,
  }) {
    final visible = programs.where((p) {
      return p.end.isAfter(_timelineStart) && p.start.isBefore(_timelineEnd);
    }).toList();

    if (visible.isEmpty) {
      return Container(
        height: _rowHeight,
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: Color(0x14FFFFFF))),
        ),
        child: const Text(
          'Sem informações de programação (EPG) para este canal',
          style: TextStyle(fontSize: 12.5, color: AppleTvColors.textMuted),
        ),
      );
    }

    return Container(
      height: _rowHeight,
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Color(0x14FFFFFF))),
      ),
      child: Stack(
        children: [
          for (final prog in visible) _buildProgramCell(channel, prog, rowIndex),
        ],
      ),
    );
  }

  Widget _buildProgramCell(IptvItem channel, EpgProgram prog, int rowIndex) {
    final clampedStart = prog.start.isBefore(_timelineStart) ? _timelineStart : prog.start;
    final clampedEnd = prog.end.isAfter(_timelineEnd) ? _timelineEnd : prog.end;
    final left = clampedStart.difference(_timelineStart).inMinutes * _pixelsPerMinute;
    final width = (clampedEnd.difference(clampedStart).inMinutes * _pixelsPerMinute)
        .clamp(44.0, _totalTimelineWidth);

    final isLive = prog.isAiringAt(_now);
    final isPast = prog.end.isBefore(_now);
    final hasCatchup = CatchupUrlBuilder.canReplay(channel, prog, _now);

    return Positioned(
      left: left + 3,
      top: 7,
      width: width - 6,
      height: _rowHeight - 14,
      child: _EpgProgramTile(
        externallySelected: _focusedChannel?.id == channel.id && _focusedProgram?.start == prog.start,
        program: prog,
        isLive: isLive,
        isPast: isPast,
        hasCatchup: hasCatchup,
        timeLabel: '${_timeFmt.format(prog.start)} – ${_timeFmt.format(prog.end)}',
        onFocused: () {
          setState(() {
            _focusedChannel = channel;
            _focusedProgram = prog;
            _focusedRowIdx = rowIndex;
          });
          _queueChannelPreview(channel);
        },
        onActivate: () => unawaited(
          _playProgramChannel(channel, prog, hasCatchup),
        ),
      ),
    );
  }
}

class _EpgProgramTile extends StatefulWidget {
  final EpgProgram program;
  final bool externallySelected;
  final bool isLive;
  final bool isPast;
  final bool hasCatchup;
  final String timeLabel;
  final VoidCallback onFocused;
  final VoidCallback onActivate;

  const _EpgProgramTile({
    required this.program,
    this.externallySelected = false,
    required this.isLive,
    required this.isPast,
    required this.hasCatchup,
    required this.timeLabel,
    required this.onFocused,
    required this.onActivate,
  });

  @override
  State<_EpgProgramTile> createState() => _EpgProgramTileState();
}

class _EpgProgramTileState extends State<_EpgProgramTile> {
  bool _focused = false;
  bool _hovered = false;

  bool get _active => widget.externallySelected || _focused || _hovered;

  @override
  Widget build(BuildContext context) {
    return FocusableActionDetector(
      onShowFocusHighlight: (v) {
        setState(() => _focused = v);
        if (v) {
          widget.onFocused();
          Scrollable.ensureVisible(
            context,
            alignment: 0.35,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
          );
        }
      },
      onShowHoverHighlight: (v) {
        setState(() => _hovered = v);
        if (v) widget.onFocused();
      },
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.select): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
      },
      actions: <Type, Action<Intent>>{
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            widget.onActivate();
            return null;
          },
        ),
      },
      child: GestureDetector(
        onTap: () {
          widget.onFocused();
          widget.onActivate();
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.fromLTRB(9, 6, 9, 6),
          decoration: BoxDecoration(
            color: _active
                ? const Color(0xFF171419)
                : widget.isLive
                    ? const Color(0xFF211C24)
                    : widget.isPast
                        ? const Color(0xFF101011)
                        : const Color(0xFF1A1A1C),
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
              color: _active
                  ? const Color(0xFFB58BFF)
                  : const Color(0xFF252528),
              width: _active ? 1.5 : 1.0,
            ),
            boxShadow: _active
                ? [
                    BoxShadow(
                      color: const Color(0xFFB58BFF).withOpacity(0.16),
                      blurRadius: 8,
                    ),
                  ]
                : null,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                widget.timeLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF96969B),
                ),
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.program.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: widget.isPast && !_active
                            ? const Color(0xFF68686D)
                            : Colors.white,
                      ),
                    ),
                  ),
                  if (widget.hasCatchup)
                    const Padding(
                      padding: EdgeInsets.only(left: 5),
                      child: Icon(
                        Icons.history_rounded,
                        size: 12,
                        color: Color(0xFFB58BFF),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
