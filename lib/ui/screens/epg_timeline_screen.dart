import 'dart:async';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../core/dvr/dvr_recording_service.dart';
import '../../core/iptv/catchup_url_builder.dart';
import '../../core/iptv/epg_service.dart';
import '../../core/models/iptv_models.dart';
import '../../core/storage/playlist_repository.dart';
import '../../core/theme/apple_tv_theme.dart';

/// Grade visual de EPG em Timeline no estilo Apple TV (tvOS):
/// - Cabeçalho cinematográfico em Liquid Glass que atualiza ao focar qualquer programa
/// - Eixo de tempo sincronizado (intervalos de 30 min, -2h a +12h)
/// - Linha vertical luminosa "Agora" atualizada em tempo real
/// - Navegação fluida via D-Pad (Android TV 14) e Mouse/Teclado (Windows)
class EpgTimelineScreen extends ConsumerStatefulWidget {
  final ValueChanged<IptvItem> onPlayChannel;

  const EpgTimelineScreen({super.key, required this.onPlayChannel});

  @override
  ConsumerState<EpgTimelineScreen> createState() => _EpgTimelineScreenState();
}

class _EpgTimelineScreenState extends ConsumerState<EpgTimelineScreen> {
  static const double _pixelsPerMinute = 4.6;
  static const double _channelColumnWidth = 224;
  static const double _rowHeight = 76;
  static const int _hoursBefore = 2;
  static const int _hoursAfter = 12;

  late DateTime _now;
  late DateTime _timelineStart;
  late DateTime _timelineEnd;
  Timer? _clockTimer;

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
    final visibleChannels = _selectedGroup == 'Todos'
        ? liveChannels
        : liveChannels.where((c) => c.groupTitle == _selectedGroup).toList();

    // Inicializa foco padrão no primeiro canal/programa atual
    if (_focusedChannel == null && visibleChannels.isNotEmpty) {
      final first = visibleChannels.first;
      final progs = EpgService.programsForChannel(first, appState.epgByChannel);
      _focusedChannel = first;
      _focusedProgram = EpgService.currentProgram(progs, _now) ??
          (progs.isNotEmpty ? progs.first : null);
    }

    return Focus(
      focusNode: _epgFocusNode,
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        // Só o foco que está dentro da grade é tratado aqui. Os controles
        // superiores mantêm a navegação direcional nativa dos chips e botões.
        if (!_epgTimelineFocusNode.hasFocus || _epgControlsFocusScopeNode.hasFocus) {
          return KeyEventResult.ignored;
        }
        final k = event.logicalKey;
        if (k == LogicalKeyboardKey.arrowDown) {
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
          _epgTimelineFocusNode.requestFocus();
          _moveEpgSelection(rowDelta: 0, programDelta: 1, channels: visibleChannels, epgMap: appState.epgByChannel);
          return KeyEventResult.handled;
        } else if (k == LogicalKeyboardKey.arrowLeft) {
          _epgTimelineFocusNode.requestFocus();
          _moveEpgSelection(rowDelta: 0, programDelta: -1, channels: visibleChannels, epgMap: appState.epgByChannel);
          return KeyEventResult.handled;
        } else if (k == LogicalKeyboardKey.enter ||
            k == LogicalKeyboardKey.select ||
            k == LogicalKeyboardKey.numpadEnter ||
            k == LogicalKeyboardKey.gameButtonA) {
          if (_focusedChannel != null) widget.onPlayChannel(_focusedChannel!);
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
                Focus(
                  onKeyEvent: (_, event) {
                    if (event is KeyDownEvent &&
                        event.logicalKey == LogicalKeyboardKey.arrowDown) {
                      _epgTimelineFocusNode.requestFocus();
                      return KeyEventResult.handled;
                    }
                    return KeyEventResult.ignored;
                  },
                  child: _buildCategoryAndActionBar(groups),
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
    final ch = _focusedChannel;
    final prog = _focusedProgram;
    final isLive = prog != null && prog.isAiringAt(_now);
    final isPast = prog != null && prog.end.isBefore(_now);
    final hasCatchup = isPast && (ch?.catchupDays ?? 0) > 0;

    return Padding(
      padding: const EdgeInsets.fromLTRB(40, 6, 40, 14),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(22),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 20),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xCC161C2E), Color(0xCC0C0E16)],
              ),
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: AppleTvColors.glassBorder),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          if (isLive)
                            _StatusPill('AO VIVO', AppleTvColors.liveRed)
                          else if (hasCatchup)
                            _StatusPill('CATCH-UP DISPONÍVEL', AppleTvColors.accentBlue)
                          else if (prog != null)
                            _StatusPill('EM BREVE', AppleTvColors.glassFillFocused),
                          if (ch != null) ...[
                            const SizedBox(width: 10),
                            Text(
                              ch.title,
                              style: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: AppleTvColors.textSecondary,
                              ),
                            ),
                            ...ch.qualityBadges.take(3).map(
                                  (b) => Padding(
                                    padding: const EdgeInsets.only(left: 8),
                                    child: _StatusPill(
                                      b,
                                      b.contains('Vision')
                                          ? AppleTvColors.dolbyGold
                                          : b.contains('Atmos')
                                              ? AppleTvColors.atmosPurple
                                              : AppleTvColors.glassFill,
                                    ),
                                  ),
                                ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        prog?.title ?? ch?.title ?? 'Selecione um programa na grade',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.headlineMedium,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        prog?.description ??
                            ch?.synopsis ??
                            'Use as setas (D-Pad) ou o mouse para navegar pela programação.',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                      if (prog != null) ...[
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Text(
                              '${_timeFmt.format(prog.start)} – ${_timeFmt.format(prog.end)}',
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: AppleTvColors.textPrimary,
                              ),
                            ),
                            if (isLive) ...[
                              const SizedBox(width: 14),
                              SizedBox(
                                width: 180,
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(99),
                                  child: LinearProgressIndicator(
                                    value: prog.progressAt(_now),
                                    minHeight: 5,
                                    backgroundColor: Colors.white12,
                                    color: AppleTvColors.accentBlue,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 24),
                if (ch != null)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (prog != null && !isPast)
                        Padding(
                          padding: const EdgeInsets.only(right: 10),
                          child: OutlinedButton.icon(
                            onPressed: () async {
                              await ref.read(dvrControllerProvider.notifier).scheduleFromEpg(ch, prog);
                              if (mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text('Gravação DVR agendada: ${prog.title}')),
                                );
                              }
                            },
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppleTvColors.liveRed,
                              side: const BorderSide(color: AppleTvColors.liveRed),
                              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                            ),
                            icon: const Icon(Icons.fiber_manual_record_rounded, size: 18),
                            label: const Text('Gravar DVR'),
                          ),
                        ),
                      FilledButton.icon(
                        onPressed: () {
                          if (hasCatchup && prog != null) {
                            final profiles = ref.read(appStateProvider).profiles;
                            final prof = profiles.where((p) => p.id == ch.sourceProfileId).firstOrNull;
                            final replayUrl = CatchupUrlBuilder.buildReplayUrl(
                              channel: ch,
                              program: prog,
                              profile: prof,
                            );
                            if (replayUrl != null) {
                              widget.onPlayChannel(IptvItem(
                                id: '${ch.id}_replay_${prog.start.millisecondsSinceEpoch}',
                                title: '[Replay] ${prog.title} • ${ch.title}',
                                streamUrl: replayUrl,
                                groupTitle: ch.groupTitle,
                                contentType: MediaContentType.movie,
                                userAgent: ch.userAgent,
                                referrer: ch.referrer,
                                qualityBadges: [...ch.qualityBadges, 'Catch-Up 7d'],
                              ));
                              return;
                            }
                          }
                          widget.onPlayChannel(ch);
                        },
                    style: FilledButton.styleFrom(
                      backgroundColor: AppleTvColors.textPrimary,
                      foregroundColor: AppleTvColors.obsidian,
                      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    icon: Icon(
                      hasCatchup ? Icons.history_rounded : Icons.play_arrow_rounded,
                    ),
                    label: Text(
                          hasCatchup ? 'Assistir Replay (${ch?.catchupDays ?? 3}d)' : 'Assistir Canal',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCategoryAndActionBar(List<String> groups) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 40),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final g in groups)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        focusNode: g == groups.first ? _epgFirstGroupFocusNode : null,
                        label: Text(g),
                        selected: g == _selectedGroup,
                        onSelected: (_) {
                          setState(() {
                            _selectedGroup = g;
                            _focusedRowIdx = 0;
                            _focusedChannel = null;
                            _focusedProgram = null;
                          });
                          // A seleção do grupo apenas filtra a grade e leva o foco
                          // ao primeiro canal/programa, sem ativar reprodução.
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            if (mounted) _epgTimelineFocusNode.requestFocus();
                          });
                        },
                        selectedColor: AppleTvColors.textPrimary,
                        backgroundColor: AppleTvColors.elevatedCard,
                        labelStyle: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: g == _selectedGroup
                              ? AppleTvColors.obsidian
                              : AppleTvColors.textSecondary,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(999),
                          side: const BorderSide(color: AppleTvColors.glassBorder),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 12),
          DropdownButtonHideUnderline(
            child: DropdownButton<int>(
              value: _dayOffset,
              dropdownColor: AppleTvColors.elevatedCard,
              items: [
                const DropdownMenuItem(value: 0, child: Text('Hoje')),
                const DropdownMenuItem(value: -1, child: Text('Ontem (-1d)')),
                for (int d = -2; d >= -7; d--)
                  DropdownMenuItem(value: d, child: Text('Há ${-d} dias')),
              ],
              onChanged: (v) {
                if (v == null) return;
                setState(() {
                  _dayOffset = v;
                  _recomputeWindow();
                });
                if (v == 0) _jumpToNow(animate: true);
              },
            ),
          ),
          const SizedBox(width: 10),
          OutlinedButton.icon(
            onPressed: () {
              setState(() {
                _dayOffset = 0;
                _recomputeWindow();
              });
              _jumpToNow(animate: true);
            },
            style: OutlinedButton.styleFrom(
              foregroundColor: AppleTvColors.textPrimary,
              side: const BorderSide(color: AppleTvColors.glassBorder),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
            ),
            icon: const Icon(Icons.schedule_rounded, size: 17),
            label: const Text('Agora'),
          ),
          const SizedBox(width: 8),
          OutlinedButton.icon(
            onPressed: _showEpgUrlDialog,
            style: OutlinedButton.styleFrom(
              foregroundColor: AppleTvColors.textPrimary,
              side: const BorderSide(color: AppleTvColors.glassBorder),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
            ),
            icon: const Icon(Icons.sync_rounded, size: 17),
            label: const Text('XMLTV'),
          ),
        ],
      ),
    );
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
    final slotCount = _timelineEnd.difference(_timelineStart).inMinutes ~/ 30;
    final slotWidth = 30 * _pixelsPerMinute;

    return Padding(
      padding: const EdgeInsets.fromLTRB(40, 4, 40, 20),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: Container(
          decoration: BoxDecoration(
            color: AppleTvColors.cinemaSurface,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AppleTvColors.glassBorder),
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
                        'CANAIS (${channels.length})',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.0,
                          color: AppleTvColors.textMuted,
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
                            onTap: () => widget.onPlayChannel(ch),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 160),
                              padding: const EdgeInsets.symmetric(horizontal: 14),
                              decoration: BoxDecoration(
                                color: isSelected
                                    ? const Color(0x280A84FF)
                                    : Colors.transparent,
                                border: const Border(
                                  right: BorderSide(color: AppleTvColors.glassBorder),
                                  bottom: BorderSide(color: Color(0x14FFFFFF)),
                                ),
                              ),
                              child: Row(
                                children: [
                                  Container(
                                    width: 36,
                                    height: 36,
                                    decoration: BoxDecoration(
                                      color: AppleTvColors.glassFill,
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    alignment: Alignment.center,
                                    child: Text(
                                      '${idx + 1}',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                        color: AppleTvColors.textPrimary,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          ch.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w600,
                                            color: AppleTvColors.textPrimary,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          ch.groupTitle,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 11,
                                            color: AppleTvColors.textMuted,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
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
                                  return _buildChannelTimelineRow(ch, programs);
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
      ),
    );
  }

  Widget _buildChannelTimelineRow(IptvItem channel, List<EpgProgram> programs) {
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
          for (final prog in visible) _buildProgramCell(channel, prog),
        ],
      ),
    );
  }

  Widget _buildProgramCell(IptvItem channel, EpgProgram prog) {
    final clampedStart = prog.start.isBefore(_timelineStart) ? _timelineStart : prog.start;
    final clampedEnd = prog.end.isAfter(_timelineEnd) ? _timelineEnd : prog.end;
    final left = clampedStart.difference(_timelineStart).inMinutes * _pixelsPerMinute;
    final width = (clampedEnd.difference(clampedStart).inMinutes * _pixelsPerMinute)
        .clamp(44.0, _totalTimelineWidth);

    final isLive = prog.isAiringAt(_now);
    final isPast = prog.end.isBefore(_now);
    final hasCatchup = isPast && (channel.catchupDays ?? 0) > 0;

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
        progress: isLive ? prog.progressAt(_now) : 0,
        timeLabel: '${_timeFmt.format(prog.start)} – ${_timeFmt.format(prog.end)}',
        onFocused: () {
          setState(() {
            _focusedChannel = channel;
            _focusedProgram = prog;
          });
        },
        onActivate: () => widget.onPlayChannel(channel),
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
  final double progress;
  final String timeLabel;
  final VoidCallback onFocused;
  final VoidCallback onActivate;

  const _EpgProgramTile({
    required this.program,
    this.externallySelected = false,
    required this.isLive,
    required this.isPast,
    required this.hasCatchup,
    required this.progress,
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
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          decoration: BoxDecoration(
            color: _active
                ? AppleTvColors.glassFillFocused
                : widget.isLive
                    ? const Color(0x2E0A84FF)
                    : widget.isPast
                        ? const Color(0x14FFFFFF)
                        : AppleTvColors.elevatedCard,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: _active
                  ? AppleTvColors.glassBorderFocused
                  : widget.isLive
                      ? AppleTvColors.accentBlue.withOpacity(0.7)
                      : AppleTvColors.glassBorder,
              width: _active ? 2.0 : 1.0,
            ),
            boxShadow: _active
                ? [
                    BoxShadow(
                      color: AppleTvColors.accentBlue.withOpacity(0.32),
                      blurRadius: 16,
                      offset: const Offset(0, 4),
                    ),
                  ]
                : null,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.program.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: widget.isPast && !_active
                            ? AppleTvColors.textMuted
                            : AppleTvColors.textPrimary,
                      ),
                    ),
                  ),
                  if (widget.hasCatchup)
                    const Padding(
                      padding: EdgeInsets.only(left: 6),
                      child: Icon(
                        Icons.history_rounded,
                        size: 14,
                        color: AppleTvColors.hdrCyan,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 3),
              Text(
                widget.timeLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 11,
                  color: AppleTvColors.textMuted,
                ),
              ),
              if (widget.isLive) ...[
                const SizedBox(height: 5),
                ClipRRect(
                  borderRadius: BorderRadius.circular(99),
                  child: LinearProgressIndicator(
                    value: widget.progress,
                    minHeight: 3,
                    backgroundColor: Colors.white12,
                    color: AppleTvColors.accentBlue,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  final String text;
  final Color color;

  const _StatusPill(this.text, this.color);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withOpacity(0.85),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.4,
          color: Colors.white,
        ),
      ),
    );
  }
}
