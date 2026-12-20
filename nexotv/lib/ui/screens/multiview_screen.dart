import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/models/iptv_models.dart';
import '../../core/player/aura_player_engine.dart';
import '../../core/storage/playlist_repository.dart';
import '../../core/theme/apple_tv_theme.dart';
import '../widgets/tv_focusable.dart';

/// Modo Multi-View (2 ou 4 canais ao vivo simultâneos) 100% operável por controle remoto:
/// - Setas navegam entre as telas; OK ativa o áudio da tela selecionada e silencia as demais.
class MultiViewScreen extends ConsumerStatefulWidget {
  const MultiViewScreen({super.key});

  @override
  ConsumerState<MultiViewScreen> createState() => _MultiViewScreenState();
}

class _MultiViewScreenState extends ConsumerState<MultiViewScreen> {
  final List<AuraPlayerEngine> _engines = [];
  final List<IptvItem> _channels = [];
  int _activeAudioSlot = 0;

  @override
  void initState() {
    super.initState();
    _initSlots(2);
  }

  Future<void> _initSlots(int count) async {
    for (final e in _engines) {
      await e.dispose();
    }
    _engines.clear();
    _channels.clear();
    _activeAudioSlot = 0;

    final appState = ref.read(appStateProvider);
    final live = appState.visibleItems
        .where((i) => i.contentType == MediaContentType.live)
        .take(count)
        .toList();

    for (int idx = 0; idx < live.length; idx++) {
      final ch = live[idx];
      final eng = AuraPlayerEngine.createForCurrentPlatform(
        appState.avSettings.copyWith(audioPassthrough: false),
      );
      await eng.initialize(appState.avSettings.copyWith(audioPassthrough: false));
      await eng.open(ch);
      await eng.setVolume(idx == 0 ? 100 : 0);
      _engines.add(eng);
      _channels.add(ch);
    }
    if (mounted) setState(() {});
  }

  Future<void> _selectAudioSlot(int idx) async {
    setState(() => _activeAudioSlot = idx);
    for (int i = 0; i < _engines.length; i++) {
      await _engines[i].setVolume(i == idx ? 100 : 0);
    }
  }

  @override
  void dispose() {
    for (final e in _engines) {
      e.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: AppleTvColors.obsidian,
        automaticallyImplyLeading: false,
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Nexo TV Multi-View'),
            Text(
              'Setas: escolher tela • OK: ativar áudio',
              style: TextStyle(fontSize: 12, color: Colors.white54),
            ),
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: TvFocusable(
              borderRadius: 10,
              focusScale: 1.05,
              onActivate: () => _initSlots(2),
              builder: (_, focused) => Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                decoration: BoxDecoration(
                  color: focused || _engines.length == 2
                      ? const Color(0xFFF5F5F7)
                      : const Color(0x22FFFFFF),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '2 Telas',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: focused || _engines.length == 2
                        ? const Color(0xFF111114)
                        : Colors.white,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: TvFocusable(
              borderRadius: 10,
              focusScale: 1.05,
              onActivate: () => _initSlots(4),
              builder: (_, focused) => Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                decoration: BoxDecoration(
                  color: focused || _engines.length == 4
                      ? const Color(0xFFF5F5F7)
                      : const Color(0x22FFFFFF),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '4 Telas',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: focused || _engines.length == 4
                        ? const Color(0xFF111114)
                        : Colors.white,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 16),
        ],
      ),
      body: _engines.isEmpty
          ? const Center(child: CircularProgressIndicator())
          : FocusTraversalGroup(
              child: GridView.builder(
                padding: const EdgeInsets.all(14),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  childAspectRatio: 16 / 9,
                  crossAxisSpacing: 14,
                  mainAxisSpacing: 14,
                ),
                itemCount: _engines.length,
                itemBuilder: (_, idx) {
                  final active = idx == _activeAudioSlot;
                  return TvFocusable(
                    autofocus: idx == 0,
                    borderRadius: 14,
                    focusScale: 1.02,
                    onActivate: () => _selectAudioSlot(idx),
                    builder: (_, focused) => Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: active
                              ? AppleTvColors.accentPurple
                              : AppleTvColors.glassBorder,
                          width: active ? 3 : 1,
                        ),
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            _engines[idx].buildVideoSurface(context),
                            Positioned(
                              left: 12,
                              bottom: 12,
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                decoration: BoxDecoration(
                                  color: Colors.black87,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      active ? Icons.volume_up_rounded : Icons.volume_off_rounded,
                                      size: 16,
                                      color: active ? AppleTvColors.accentPurple : Colors.white54,
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      _channels[idx].title,
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
    );
  }
}
