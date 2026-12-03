import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/models/iptv_models.dart';
import '../../core/player/aura_player_engine.dart';
import '../../core/storage/playlist_repository.dart';
import '../../core/theme/apple_tv_theme.dart';

/// Modo Multi-View (2 ou 4 canais ao vivo simultâneos) com troca de áudio por foco/clique.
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

    final appState = ref.read(appStateProvider);
    final live = appState.visibleItems
        .where((i) => i.contentType == MediaContentType.live)
        .take(count)
        .toList();

    for (final ch in live) {
      final eng = AuraPlayerEngine.createForCurrentPlatform(
        appState.avSettings.copyWith(audioPassthrough: false),
      );
      await eng.initialize(appState.avSettings.copyWith(audioPassthrough: false));
      await eng.open(ch);
      _engines.add(eng);
      _channels.add(ch);
    }
    if (mounted) setState(() {});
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
        title: const Text('AuraTV Multi-View'),
        actions: [
          TextButton(
            onPressed: () => _initSlots(2),
            child: const Text('2 Telas', style: TextStyle(color: Colors.white)),
          ),
          TextButton(
            onPressed: () => _initSlots(4),
            child: const Text('4 Telas', style: TextStyle(color: Colors.white)),
          ),
          const SizedBox(width: 12),
        ],
      ),
      body: _engines.isEmpty
          ? const Center(child: CircularProgressIndicator())
          : GridView.builder(
              padding: const EdgeInsets.all(10),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: _engines.length <= 2 ? 2 : 2,
                childAspectRatio: 16 / 9,
                crossAxisSpacing: 10,
                mainAxisSpacing: 10,
              ),
              itemCount: _engines.length,
              itemBuilder: (_, idx) {
                final active = idx == _activeAudioSlot;
                return GestureDetector(
                  onTap: () => setState(() => _activeAudioSlot = idx),
                  child: Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: active ? AppleTvColors.accentBlue : AppleTvColors.glassBorder,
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
                                    color: active ? AppleTvColors.accentBlue : Colors.white54,
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    _channels[idx].title,
                                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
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
    );
  }
}
