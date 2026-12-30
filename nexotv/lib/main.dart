import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:window_manager/window_manager.dart';
import 'core/input/console_input_controller.dart';
import 'core/input/spatial_focus_helper.dart';
import 'core/input/tv_device_layout.dart';
import 'core/theme/apple_tv_theme.dart';
import 'ui/screens/home_shell.dart';

final GlobalKey<NavigatorState> nexoNavigatorKey = GlobalKey<NavigatorState>();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  if (Platform.isWindows) {
    try {
      MediaKit.ensureInitialized();
    } catch (e) {
      debugPrint('MediaKit init error: $e');
    }
    await windowManager.ensureInitialized();
    const windowOptions = WindowOptions(
      size: Size(1440, 840),
      minimumSize: Size(1024, 640),
      center: true,
      backgroundColor: AppleTvColors.obsidian,
      title: 'Nexo TV',
    );
    windowManager.waitUntilReadyToShow(windowOptions, () async {
      await windowManager.show();
      await windowManager.focus();
    });
  } else if (Platform.isAndroid) {
    try {
      const deviceChannel = MethodChannel('nexotv/device');
      final androidTvResult =
          await deviceChannel.invokeMethod<bool>('isAndroidTv');
      final isAndroidTv = androidTvResult ?? false;
      TvDeviceLayout.isAndroidTv = isAndroidTv;
      await SystemChrome.setEnabledSystemUIMode(
        isAndroidTv ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
      );
    } catch (_) {
      // If the platform channel is unavailable, prefer standard phone system
      // bars instead of trapping mobile users in an immersive TV-only layout.
      try {
        await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      } catch (_) {}
    }
  }

  runApp(const ProviderScope(child: NexoTvApp()));
}

class NexoTvApp extends ConsumerStatefulWidget {
  const NexoTvApp({super.key});

  @override
  ConsumerState<NexoTvApp> createState() => _NexoTvAppState();
}

class _NexoTvAppState extends ConsumerState<NexoTvApp> {
  StreamSubscription<GamepadCommand>? _gpSub;
  Offset? _lastMousePos;
  final ValueNotifier<Offset?> _mousePosition = ValueNotifier<Offset?>(null);

  @override
  void initState() {
    super.initState();
    _gpSub = ref
        .read(consoleInputProvider.notifier)
        .commands
        .listen(_dispatchGamepadCommand);
    // Direcionais, confirmar e voltar também chegam como teclas nativas no Windows.
    HardwareKeyboard.instance.addHandler(_onGlobalKeyEvent);
  }

  bool _onGlobalKeyEvent(KeyEvent event) {
    if (event is KeyDownEvent) {
      ref.read(consoleInputProvider.notifier).notifyRemoteKeyPressed();
      if (event.logicalKey == LogicalKeyboardKey.f11) {
        ref.read(consoleInputProvider.notifier).toggleBigPictureMode();
        return true;
      }
    }
    return false;
  }

  /// Despacha comandos de controle Xbox One / DualShock 4 / DualSense globalmente
  /// estilo Steam Big Picture / Xbox App para qualquer tela, diálogo ou player!
  void _dispatchGamepadCommand(GamepadCommand cmd) {
    final primary = FocusManager.instance.primaryFocus;
    final ctx = primary?.context ?? nexoNavigatorKey.currentContext;
    if (ctx == null) return;

    switch (cmd) {
      case GamepadCommand.up:
        _invokeKeyOrDirection(primary, ctx, LogicalKeyboardKey.arrowUp);
      case GamepadCommand.down:
        _invokeKeyOrDirection(primary, ctx, LogicalKeyboardKey.arrowDown);
      case GamepadCommand.left:
        _invokeKeyOrDirection(primary, ctx, LogicalKeyboardKey.arrowLeft);
      case GamepadCommand.right:
        _invokeKeyOrDirection(primary, ctx, LogicalKeyboardKey.arrowRight);
      case GamepadCommand.confirm:
        final handled = _sendSyntheticKey(primary, LogicalKeyboardKey.select);
        if (!handled) {
          Actions.maybeInvoke<Intent>(ctx, const ActivateIntent());
        }
      case GamepadCommand.back:
        final handled = _sendSyntheticKey(primary, LogicalKeyboardKey.goBack);
        if (!handled) {
          final nav = nexoNavigatorKey.currentState;
          if (nav != null && nav.canPop()) {
            nav.maybePop();
          } else {
            Actions.maybeInvoke<Intent>(ctx, const DismissIntent());
          }
        }
      case GamepadCommand.rewind:
        _sendSyntheticKey(primary, LogicalKeyboardKey.mediaRewind);
      case GamepadCommand.fastForward:
        _sendSyntheticKey(primary, LogicalKeyboardKey.mediaFastForward);
      case GamepadCommand.search:
      case GamepadCommand.options:
      case GamepadCommand.prevTab:
      case GamepadCommand.nextTab:
      case GamepadCommand.menu:
        // Tratados diretamente pelo HomeShell / CinemaPlayerScreen via stream
        break;
    }
  }

  /// Tenta entregar a tecla diretamente ao `onKeyEvent` do foco ativo e seus ancestrais
  /// (para que `onMoveRight`, `onMoveLeft`, `TvScrubberBar`, `TvTimeshiftBar` e OSD respondam ao gamepad!).
  bool _sendSyntheticKey(FocusNode? startNode, LogicalKeyboardKey key) {
    if (startNode == null) return false;
    final event = KeyDownEvent(
      physicalKey: PhysicalKeyboardKey.enter,
      logicalKey: key,
      timeStamp: Duration.zero,
    );
    FocusNode? cur = startNode;
    while (cur != null) {
      if (cur.onKeyEvent != null) {
        final res = cur.onKeyEvent!(cur, event);
        if (res == KeyEventResult.handled) return true;
      }
      cur = cur.parent;
    }
    return false;
  }

  void _invokeKeyOrDirection(
    FocusNode? primary,
    BuildContext ctx,
    LogicalKeyboardKey key,
  ) {
    if (_sendSyntheticKey(primary, key)) return;
    // Match the physical mini-keyboard and remote D-pad path. The native
    // DirectionalFocusIntent policy otherwise picks a different target than
    // our screen-wide navigation and can cross focus groups unpredictably.
    // If no neighbor exists, this is intentionally a no-op rather than falling
    // through to a second, unrelated traversal algorithm.
    SpatialFocusHelper.moveFocusInDirection(key, ctx);
  }

  @override
  void dispose() {
    _gpSub?.cancel();
    _mousePosition.dispose();
    HardwareKeyboard.instance.removeHandler(_onGlobalKeyEvent);
    super.dispose();
  }

  Widget _scalePlatformUi(BuildContext context, Widget? child) {
    // Ajuste experimental de escala para telas de sala: reduz o Android TV em 40%
    // e amplia a interface do Windows em 20%. O layout recebe a área lógica
    // correspondente para continuar responsivo; toque e foco seguem a transformação.
    final media = MediaQuery.of(context);
    final isLargeAndroidDisplay = Platform.isAndroid &&
        (TvDeviceLayout.isAndroidTv || media.size.shortestSide >= 600);
    final scale = isLargeAndroidDisplay ? 0.60 : (Platform.isWindows ? 1.20 : 1.0);
    final content = child ?? const SizedBox.shrink();
    if (scale == 1.0) {
      return Platform.isAndroid && !isLargeAndroidDisplay
          ? SafeArea(child: content)
          : content;
    }

    final designSize = Size(media.size.width / scale, media.size.height / scale);
    return ClipRect(
      child: FittedBox(
        fit: BoxFit.fill,
        alignment: Alignment.topLeft,
        child: SizedBox.fromSize(
          size: designSize,
          child: MediaQuery(
            data: media.copyWith(size: designSize),
            child: content,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hideCursor = ref.watch(consoleInputProvider.select((s) => s.hideMouseCursor));
    final bigPictureMode =
        ref.watch(consoleInputProvider.select((s) => s.bigPictureMode));
    final useFlutterMousePointer = Platform.isAndroid && bigPictureMode;

    return Shortcuts(
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.select): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.gameButtonA): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.goBack): DismissIntent(),
        SingleActivator(LogicalKeyboardKey.gameButtonB): DismissIntent(),
        SingleActivator(LogicalKeyboardKey.escape): DismissIntent(),
        SingleActivator(LogicalKeyboardKey.arrowUp):
            DirectionalFocusIntent(TraversalDirection.up),
        SingleActivator(LogicalKeyboardKey.arrowDown):
            DirectionalFocusIntent(TraversalDirection.down),
        SingleActivator(LogicalKeyboardKey.arrowLeft):
            DirectionalFocusIntent(TraversalDirection.left),
        SingleActivator(LogicalKeyboardKey.arrowRight):
            DirectionalFocusIntent(TraversalDirection.right),
      },
      child: MouseRegion(
        // O Android TV pode não exibir o cursor de sistema em tela imersiva;
        // nesse caso desenhamos um ponteiro Flutter por cima, sem capturar eventos.
        cursor: hideCursor || useFlutterMousePointer
            ? SystemMouseCursors.none
            : SystemMouseCursors.basic,
        onHover: (event) {
          _mousePosition.value = event.position;
          if (_lastMousePos == null) {
            _lastMousePos = event.position;
            ref.read(consoleInputProvider.notifier).notifyMouseMoved();
            return;
          }
          if ((event.position - _lastMousePos!).distance > 14) {
            _lastMousePos = event.position;
            ref.read(consoleInputProvider.notifier).notifyMouseMoved();
          }
        },
        // O Stack fica acima do MaterialApp, então precisa da direção de texto
        // explícita (sem ela o app não abre em modo de depuração).
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Stack(
          fit: StackFit.expand,
          children: [
            MaterialApp(
              navigatorKey: nexoNavigatorKey,
              title: 'Nexo TV',
              debugShowCheckedModeBanner: false,
              theme: AppleTvTheme.dark(),
              builder: _scalePlatformUi,
              home: const HomeShell(),
            ),
            if (useFlutterMousePointer)
              ValueListenableBuilder<Offset?>(
                valueListenable: _mousePosition,
                builder: (context, position, _) {
                  if (position == null) return const SizedBox.shrink();
                  return Positioned(
                    left: position.dx,
                    top: position.dy,
                    child: const IgnorePointer(
                      child: SizedBox(
                        width: 20,
                        height: 26,
                        child: CustomPaint(painter: _BigPicturePointerPainter()),
                      ),
                    ),
                  );
                },
              ),
          ],
          ),
        ),
      ),
    );
  }
}

class _BigPicturePointerPainter extends CustomPainter {
  const _BigPicturePointerPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final pointer = Path()
      ..moveTo(1, 1)
      ..lineTo(1, 21)
      ..lineTo(6, 16)
      ..lineTo(9, 23)
      ..lineTo(13, 21)
      ..lineTo(9, 14)
      ..lineTo(17, 14)
      ..close();
    canvas.drawPath(pointer, Paint()..color = Colors.white);
    canvas.drawPath(
      pointer,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..color = Colors.black,
    );
  }

  @override
  bool shouldRepaint(covariant _BigPicturePointerPainter oldDelegate) => false;
}
