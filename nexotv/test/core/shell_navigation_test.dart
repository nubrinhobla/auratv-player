import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nexotv_player/core/models/iptv_models.dart';
import 'package:nexotv_player/core/models/user_profile_models.dart';
import 'package:nexotv_player/core/storage/playlist_repository.dart';
import 'package:nexotv_player/main.dart';
import 'package:nexotv_player/core/input/tv_device_layout.dart';
import 'package:nexotv_player/ui/screens/category_browser_screen.dart';
import 'package:nexotv_player/ui/widgets/nexo_nav_rail.dart';

/// Estado de teste: dois filmes, uma série e um canal, sem depender de rede.
class _TestNotifier extends AppStateNotifier {
  _TestNotifier() : super() {
    state = state.copyWith(
      items: const [
        IptvItem(
          id: 'c1',
          title: 'Canal Um',
          streamUrl: 'http://exemplo/c1.ts',
          groupTitle: 'Variedades',
          logoUrl: 'http://exemplo/c1.png',
        ),
        IptvItem(
          id: 'm1',
          title: 'Filme Um',
          streamUrl: 'http://exemplo/m1.m3u8',
          groupTitle: 'Lançamentos 2026',
          contentType: MediaContentType.movie,
          backdropUrl: 'http://exemplo/m1.jpg',
          logoUrl: 'http://exemplo/m1p.jpg',
          qualityBadges: ['4K'],
          addedTimestamp: 200,
          rating: 8.5,
        ),
        IptvItem(
          id: 'm2',
          title: 'Filme Dois',
          streamUrl: 'http://exemplo/m2.m3u8',
          groupTitle: 'Ação',
          contentType: MediaContentType.movie,
          backdropUrl: 'http://exemplo/m2.jpg',
          logoUrl: 'http://exemplo/m2p.jpg',
          addedTimestamp: 100,
          rating: 7.0,
        ),
      ],
      seriesShows: const [
        SeriesShow(
          id: 's1',
          title: 'Série Um',
          groupTitle: 'Séries',
          posterUrl: 'http://exemplo/s1.jpg',
          backdropUrl: 'http://exemplo/s1b.jpg',
          addedTimestamp: 150,
          seasons: [
            SeriesSeason(
              seasonNumber: 1,
              title: 'Temporada 1',
              episodes: [
                SeriesEpisode(
                  id: 'e1',
                  seasonNumber: 1,
                  episodeNumber: 1,
                  title: 'Piloto',
                  streamUrl: 'http://exemplo/e1.m3u8',
                ),
              ],
            ),
          ],
        ),
      ],
      userProfiles: const [
        UserProfile(
          id: 'user_main',
          name: 'Principal',
          colorValue: 0xFF9B6DFF,
          favoriteIds: ['m1'],
        ),
      ],
      activeUserProfileId: 'user_main',
    );
  }
}

Future<void> _pumpApp(WidgetTester tester, {Size size = const Size(1920, 1080), bool tv = true}) async {
  TvDeviceLayout.isAndroidTv = tv;
  addTearDown(() => TvDeviceLayout.isAndroidTv = false);
  // Define o tamanho real da tela (a MediaQuery vem daqui no Flutter atual).
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});

  await tester.pumpWidget(
    ProviderScope(
      overrides: [appStateProvider.overrideWith((ref) => _TestNotifier())],
      child: const NexoTvApp(),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

/// Encerra a árvore (cancela os timers de relógio e do destaque) antes de fechar.
Future<void> _dispose(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(milliseconds: 50));
}

/// Envia uma tecla e avança o relógio o suficiente para aplicar a troca de
/// foco e terminar a animação de abrir/recolher a barra.
Future<void> _key(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 60));
  await tester.pump(const Duration(milliseconds: 120));
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 300));
}

double _railWidth(WidgetTester tester) => tester.getSize(find.byType(NexoNavRail)).width;

String? _focusLabel() => FocusManager.instance.primaryFocus?.debugLabel;

bool _focusInsideRail(WidgetTester tester) {
  final roots = tester.widgetList<Focus>(
    find.descendant(of: find.byType(NexoNavRail), matching: find.byType(Focus)),
  );
  return roots.any((f) => f.focusNode?.hasFocus ?? false);
}

void main() {
  testWidgets('na TV o app abre com a barra aberta e o foco em Início', (tester) async {
    await _pumpApp(tester);

    expect(find.byType(NexoNavRail), findsOneWidget);
    expect(_railWidth(tester), NexoNavRail.pinnedWidth);
    expect(_focusLabel(), 'sidebar_0');
    expect(_focusInsideRail(tester), isTrue);

    await _dispose(tester);
  });

  testWidgets('seta para a direita leva o foco ao conteúdo e a barra permanece fixa', (tester) async {
    await _pumpApp(tester);
    expect(_railWidth(tester), NexoNavRail.pinnedWidth);

    await _key(tester, LogicalKeyboardKey.arrowRight);

    expect(_railWidth(tester), NexoNavRail.pinnedWidth);
    expect(_focusInsideRail(tester), isFalse);
    expect(_focusLabel(), 'home_first_content',
        reason: 'o foco deve cair no botão principal do destaque');

    await _dispose(tester);
  });

  testWidgets('seta para a esquerda na borda do conteúdo foca a barra fixa', (tester) async {
    await _pumpApp(tester);
    await _key(tester, LogicalKeyboardKey.arrowRight);
    expect(_railWidth(tester), NexoNavRail.pinnedWidth);

    await _key(tester, LogicalKeyboardKey.arrowLeft);

    expect(_railWidth(tester), NexoNavRail.pinnedWidth);
    expect(_focusLabel(), 'sidebar_0');

    await _dispose(tester);
  });

  testWidgets('escolher uma seção leva o foco ao conteúdo e a barra permanece fixa', (tester) async {
    await _pumpApp(tester);

    // Início -> Favoritos, depois OK
    await _key(tester, LogicalKeyboardKey.arrowDown);
    expect(_focusLabel(), 'sidebar_9');
    await _key(tester, LogicalKeyboardKey.enter);

    expect(_railWidth(tester), NexoNavRail.pinnedWidth,
        reason: 'ao escolher uma seção, o foco vai para o conteúdo sem recolher a barra');
    expect(_focusInsideRail(tester), isFalse);

    await _dispose(tester);
  });

  testWidgets('a barra continua presente na seção Filmes e a borda esquerda retorna o foco', (tester) async {
    await _pumpApp(tester);

    // Início -> Favoritos -> Guia -> TV ao vivo -> Reprises -> Séries -> Filmes
    for (int i = 0; i < 6; i++) {
      await _key(tester, LogicalKeyboardKey.arrowDown);
    }
    expect(_focusLabel(), 'sidebar_2');
    await _key(tester, LogicalKeyboardKey.enter);

    expect(find.byType(CategoryBrowserScreen), findsOneWidget);
    expect(find.byType(NexoNavRail), findsOneWidget,
        reason: 'a barra global não pode sumir nas seções de conteúdo');
    expect(_railWidth(tester), NexoNavRail.pinnedWidth);

    // Na coluna de grupos (borda esquerda), a seta ◀ abre a barra de novo.
    await _key(tester, LogicalKeyboardKey.arrowLeft);
    expect(_railWidth(tester), NexoNavRail.pinnedWidth);
    expect(_focusLabel(), 'sidebar_2');

    await _dispose(tester);
  });

  testWidgets('voltar do conteúdo foca a barra e voltar de novo volta ao Início', (tester) async {
    await _pumpApp(tester);

    await _key(tester, LogicalKeyboardKey.arrowDown); // Favoritos
    await _key(tester, LogicalKeyboardKey.enter);
    expect(_focusInsideRail(tester), isFalse);

    await _key(tester, LogicalKeyboardKey.escape);
    expect(_focusLabel(), 'sidebar_9',
        reason: 'o primeiro Voltar, a partir do conteúdo, foca a seção atual na barra');
    expect(_railWidth(tester), NexoNavRail.pinnedWidth);

    await _key(tester, LogicalKeyboardKey.escape);
    expect(_focusLabel(), 'sidebar_0',
        reason: 'o segundo Voltar, a partir da barra, volta para o Início');

    await _dispose(tester);
  });

  testWidgets('o destaque troca sozinho depois de alguns segundos', (tester) async {
    await _pumpApp(tester);
    // Tira o foco da barra e dos botões do destaque: o destaque só gira sozinho
    // quando o controle está em outro lugar.
    await _key(tester, LogicalKeyboardKey.arrowRight);
    await _key(tester, LogicalKeyboardKey.arrowDown);

    expect(find.text('SÉRIE UM'), findsOneWidget);

    await tester.pump(const Duration(seconds: 9));
    await tester.pump(const Duration(milliseconds: 600));

    expect(find.text('SÉRIE UM'), findsNothing,
        reason: 'o destaque deveria ter avançado sozinho');
    expect(find.text('FILME UM'), findsOneWidget);

    await _dispose(tester);
  });

  testWidgets('com o foco nos botões do destaque, a troca automática pausa', (tester) async {
    await _pumpApp(tester);
    await _key(tester, LogicalKeyboardKey.arrowRight);
    expect(_focusLabel(), 'home_first_content');

    await tester.pump(const Duration(seconds: 9));
    await tester.pump(const Duration(milliseconds: 600));

    expect(find.text('SÉRIE UM'), findsOneWidget,
        reason: 'com o controle no destaque, ele não pode trocar sozinho');

    await _dispose(tester);
  });

  testWidgets('no celular o menu começa aberto e escolher uma seção fecha', (tester) async {
    await _pumpApp(tester, size: const Size(390, 844), tv: false);

    expect(find.byType(NexoNavRail), findsOneWidget,
        reason: 'o menu lateral deve iniciar aberto também no celular');
    expect(_railWidth(tester), NexoNavRail.expandedWidth);
    expect(_focusLabel(), 'sidebar_0');

    await _key(tester, LogicalKeyboardKey.arrowDown); // Favoritos
    await _key(tester, LogicalKeyboardKey.enter);

    expect(find.byType(NexoNavRail), findsNothing,
        reason: 'no celular, escolher uma seção fecha o menu');
    expect(find.text('Menu'), findsOneWidget);
    expect(_focusInsideRail(tester), isFalse);

    await _dispose(tester);
  });

  testWidgets('na barra, a seta para cima no topo não move para outra direção', (tester) async {
    await _pumpApp(tester);

    await _key(tester, LogicalKeyboardKey.arrowUp); // Perguntar
    await _key(tester, LogicalKeyboardKey.arrowUp); // Buscar
    final top = FocusManager.instance.primaryFocus;
    expect(top, isNotNull);

    await _key(tester, LogicalKeyboardKey.arrowUp);
    expect(FocusManager.instance.primaryFocus, same(top),
        reason: 'sem nada acima, o foco não pode ir para o lado');

    await _dispose(tester);
  });
}
