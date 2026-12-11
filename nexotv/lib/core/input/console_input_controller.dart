import 'dart:async';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/window_manager.dart';

enum ActiveInputDevice {
  remote,
  xbox,
  dualshock4,
  dualsense,
}

class ConsoleInputState {
  final ActiveInputDevice device;
  final String deviceLabel;
  final bool hideMouseCursor;
  final bool bigPictureMode;

  const ConsoleInputState({
    this.device = ActiveInputDevice.remote,
    this.deviceLabel = 'Controle Remoto',
    this.hideMouseCursor = true,
    this.bigPictureMode = false,
  });

  ConsoleInputState copyWith({
    ActiveInputDevice? device,
    String? deviceLabel,
    bool? hideMouseCursor,
    bool? bigPictureMode,
  }) =>
      ConsoleInputState(
        device: device ?? this.device,
        deviceLabel: deviceLabel ?? this.deviceLabel,
        hideMouseCursor: hideMouseCursor ?? this.hideMouseCursor,
        bigPictureMode: bigPictureMode ?? this.bigPictureMode,
      );
}

enum GamepadCommand {
  up,
  down,
  left,
  right,
  confirm,
  back,
  search,
  options,
  prevTab,
  nextTab,
  rewind,
  fastForward,
  menu,
}

// ============================================================================
// Native Windows FFI bindings:
// - xinput1_4.dll / xinput9_1_0.dll: Xbox One / Series X|S / 360
// - winmm.dll: Sony DualSense PS5 (VID 0x054C, PID 0x0CE6/0x0DF2) & DualShock 4 (PID 0x05C4/0x09CC)
// - user32.dll + kernel32.dll: Foreground window check + authentic OS keybd_event dispatch
//   so EVERY Flutter Focus, TvFocusable, Dialog, OSD, Scrubber, Timeshift & EPG responds 100%!
// ============================================================================

final class _XInputGamepad extends ffi.Struct {
  @ffi.Uint16()
  external int wButtons;
  @ffi.Uint8()
  external int bLeftTrigger;
  @ffi.Uint8()
  external int bRightTrigger;
  @ffi.Int16()
  external int sThumbLX;
  @ffi.Int16()
  external int sThumbLY;
  @ffi.Int16()
  external int sThumbRX;
  @ffi.Int16()
  external int sThumbRY;
}

final class _XInputState extends ffi.Struct {
  @ffi.Uint32()
  external int dwPacketNumber;
  external _XInputGamepad gamepad;
}

final class _JoyInfoEx extends ffi.Struct {
  @ffi.Uint32()
  external int dwSize;
  @ffi.Uint32()
  external int dwFlags;
  @ffi.Uint32()
  external int dwXpos;
  @ffi.Uint32()
  external int dwYpos;
  @ffi.Uint32()
  external int dwZpos;
  @ffi.Uint32()
  external int dwRpos;
  @ffi.Uint32()
  external int dwUpos;
  @ffi.Uint32()
  external int dwVpos;
  @ffi.Uint32()
  external int dwButtons;
  @ffi.Uint32()
  external int dwButtonNumber;
  @ffi.Uint32()
  external int dwPOV;
  @ffi.Uint32()
  external int dwReserved1;
  @ffi.Uint32()
  external int dwReserved2;
}

typedef _XInputGetStateNative = ffi.Uint32 Function(
    ffi.Uint32 dwUserIndex, ffi.Pointer<_XInputState> pState);
typedef _XInputGetStateDart = int Function(
    int dwUserIndex, ffi.Pointer<_XInputState> pState);

typedef _JoyGetPosExNative = ffi.Uint32 Function(
    ffi.Uint32 uJoyID, ffi.Pointer<_JoyInfoEx> pji);
typedef _JoyGetPosExDart = int Function(
    int uJoyID, ffi.Pointer<_JoyInfoEx> pji);

typedef _JoyGetDevCapsWNative = ffi.Uint32 Function(
    ffi.IntPtr uJoyID, ffi.Pointer<ffi.Uint8> pjc, ffi.Uint32 cbjc);
typedef _JoyGetDevCapsWDart = int Function(
    int uJoyID, ffi.Pointer<ffi.Uint8> pjc, int cbjc);

typedef _CallocNative = ffi.Pointer<ffi.Void> Function(
    ffi.IntPtr num, ffi.IntPtr size);
typedef _CallocDart = ffi.Pointer<ffi.Void> Function(int num, int size);
typedef _FreeNative = ffi.Void Function(ffi.Pointer<ffi.Void> ptr);
typedef _FreeDart = void Function(ffi.Pointer<ffi.Void> ptr);

typedef _KeybdEventNative = ffi.Void Function(
    ffi.Uint8 bVk, ffi.Uint8 bScan, ffi.Uint32 dwFlags, ffi.IntPtr dwExtraInfo);
typedef _KeybdEventDart = void Function(
    int bVk, int bScan, int dwFlags, int dwExtraInfo);

typedef _GetForegroundWindowNative = ffi.IntPtr Function();
typedef _GetForegroundWindowDart = int Function();

typedef _GetWindowThreadProcessIdNative = ffi.Uint32 Function(
    ffi.IntPtr hWnd, ffi.Pointer<ffi.Uint32> lpdwProcessId);
typedef _GetWindowThreadProcessIdDart = int Function(
    int hWnd, ffi.Pointer<ffi.Uint32> lpdwProcessId);

typedef _GetCurrentProcessIdNative = ffi.Uint32 Function();
typedef _GetCurrentProcessIdDart = int Function();

class ConsoleInputController extends StateNotifier<ConsoleInputState> {
  static const int _vkReturn = 0x0D;
  static const int _vkEscape = 0x1B;
  static const int _vkLeft = 0x25;
  static const int _vkUp = 0x26;
  static const int _vkRight = 0x27;
  static const int _vkDown = 0x28;
  static const int _keyEventFKeyUp = 0x0002;
  static const int _xInputThumbDeadzone = 10000;

  final _commandCtrl = StreamController<GamepadCommand>.broadcast();
  Stream<GamepadCommand> get commands => _commandCtrl.stream;

  Timer? _pollTimer;
  Timer? _detectTimer;

  _XInputGetStateDart? _xinputGetState;
  _JoyGetPosExDart? _joyGetPosEx;
  _JoyGetDevCapsWDart? _joyGetDevCapsW;
  _KeybdEventDart? _keybdEvent;
  _GetForegroundWindowDart? _getForegroundWindow;
  _GetWindowThreadProcessIdDart? _getWindowThreadProcessId;
  _GetCurrentProcessIdDart? _getCurrentProcessId;
  _CallocDart? _calloc;
  _FreeDart? _free;

  ffi.Pointer<_XInputState>? _xStatePtr;
  ffi.Pointer<_JoyInfoEx>? _joyInfoPtr;
  ffi.Pointer<ffi.Uint8>? _joyCapsPtr;
  ffi.Pointer<ffi.Uint32>? _pidPtr;
  int _myPid = 0;

  int _prevXButtons = 0;
  bool _prevXLt = false;
  bool _prevXRt = false;
  int _prevJoyButtons = 0;
  GamepadCommand? _heldDir;
  DateTime _lastDirEmit = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _dirHoldStart = DateTime.fromMillisecondsSinceEpoch(0);

  ActiveInputDevice? _winmmDeviceType;
  int _winmmJoyId = -1;

  ConsoleInputController() : super(const ConsoleInputState()) {
    if (Platform.isWindows) {
      _initWindowsGamepadFfi();
    }
  }

  void _initWindowsGamepadFfi() {
    try {
      final ucrt = ffi.DynamicLibrary.open('msvcrt.dll');
      _calloc = ucrt.lookupFunction<_CallocNative, _CallocDart>('calloc');
      _free = ucrt.lookupFunction<_FreeNative, _FreeDart>('free');

      _xStatePtr = _calloc!(1, ffi.sizeOf<_XInputState>()).cast<_XInputState>();
      _joyInfoPtr = _calloc!(1, ffi.sizeOf<_JoyInfoEx>()).cast<_JoyInfoEx>();
      _joyCapsPtr = _calloc!(1, 1024).cast<ffi.Uint8>();
      _pidPtr = _calloc!(1, ffi.sizeOf<ffi.Uint32>()).cast<ffi.Uint32>();

      final user32 = ffi.DynamicLibrary.open('user32.dll');
      _keybdEvent = user32.lookupFunction<_KeybdEventNative, _KeybdEventDart>('keybd_event');
      _getForegroundWindow =
          user32.lookupFunction<_GetForegroundWindowNative, _GetForegroundWindowDart>(
              'GetForegroundWindow');
      _getWindowThreadProcessId = user32
          .lookupFunction<_GetWindowThreadProcessIdNative, _GetWindowThreadProcessIdDart>(
              'GetWindowThreadProcessId');

      final kernel32 = ffi.DynamicLibrary.open('kernel32.dll');
      _getCurrentProcessId =
          kernel32.lookupFunction<_GetCurrentProcessIdNative, _GetCurrentProcessIdDart>(
              'GetCurrentProcessId');
      _myPid = _getCurrentProcessId!();

      for (final dll in const ['xinput1_4.dll', 'xinput9_1_0.dll', 'xinput1_3.dll']) {
        try {
          final lib = ffi.DynamicLibrary.open(dll);
          _xinputGetState = lib.lookupFunction<_XInputGetStateNative, _XInputGetStateDart>(
            'XInputGetState',
          );
          break;
        } catch (_) {}
      }

      try {
        final winmm = ffi.DynamicLibrary.open('winmm.dll');
        _joyGetPosEx = winmm.lookupFunction<_JoyGetPosExNative, _JoyGetPosExDart>('joyGetPosEx');
        _joyGetDevCapsW =
            winmm.lookupFunction<_JoyGetDevCapsWNative, _JoyGetDevCapsWDart>('joyGetDevCapsW');
      } catch (_) {}

      _detectConnectedControllers();
      _detectTimer = Timer.periodic(
        const Duration(seconds: 3),
        (_) => _detectConnectedControllers(),
      );
      _pollTimer = Timer.periodic(
        const Duration(milliseconds: 16),
        (_) => _pollWindowsGamepads(),
      );
    } catch (e) {
      debugPrint('ConsoleInputController FFI init skipped: $e');
    }
  }

  /// Garante que o gamepad só envia teclas quando a janela do Nexo TV está em primeiro plano!
  bool _isAppForeground() {
    if (_getForegroundWindow == null ||
        _getWindowThreadProcessId == null ||
        _pidPtr == null ||
        _myPid == 0) {
      return true;
    }
    final hwnd = _getForegroundWindow!();
    if (hwnd == 0) return false;
    _pidPtr!.value = 0;
    _getWindowThreadProcessId!(hwnd, _pidPtr!);
    return _pidPtr!.value == _myPid;
  }

  /// Envia evento nativo real do Windows (`keybd_event`) direto para o Flutter!
  /// Isso garante 100% de compatibilidade com TODOS os widgets, botões, OSD, EPG e diálogos.
  void _tapOsKey(int vk) {
    if (_keybdEvent == null || !_isAppForeground()) return;
    _keybdEvent!(vk, 0, 0, 0);
    _keybdEvent!(vk, 0, _keyEventFKeyUp, 0);
  }

  void _emitCommand(GamepadCommand cmd) {
    if (!_isAppForeground()) return;
    switch (cmd) {
      case GamepadCommand.up:
        _tapOsKey(_vkUp);
      case GamepadCommand.down:
        _tapOsKey(_vkDown);
      case GamepadCommand.left:
        _tapOsKey(_vkLeft);
      case GamepadCommand.right:
        _tapOsKey(_vkRight);
      case GamepadCommand.confirm:
        _tapOsKey(_vkReturn);
      case GamepadCommand.back:
        _tapOsKey(_vkEscape);
      case GamepadCommand.search:
      case GamepadCommand.options:
      case GamepadCommand.prevTab:
      case GamepadCommand.nextTab:
      case GamepadCommand.rewind:
      case GamepadCommand.fastForward:
      case GamepadCommand.menu:
        _commandCtrl.add(cmd);
    }
  }

  /// Detecta automaticamente Sony DualSense PS5, DualShock 4 e Xbox One/Series
  void _detectConnectedControllers() {
    if (_joyGetDevCapsW != null &&
        _joyCapsPtr != null &&
        _joyGetPosEx != null &&
        _joyInfoPtr != null) {
      _winmmJoyId = -1;
      _winmmDeviceType = null;
      for (int id = 0; id < 16; id++) {
        _joyInfoPtr!.ref.dwSize = ffi.sizeOf<_JoyInfoEx>();
        _joyInfoPtr!.ref.dwFlags = 0xFF; // JOY_RETURNALL
        if (_joyGetPosEx!(id, _joyInfoPtr!) == 0) {
          if (_joyGetDevCapsW!(id, _joyCapsPtr!, 728) == 0) {
            final bytes = _joyCapsPtr!.asTypedList(8);
            final bd = ByteData.sublistView(bytes);
            final wMid = bd.getUint16(0, Endian.little);
            final wPid = bd.getUint16(2, Endian.little);
            // Sony Interactive Entertainment VID = 0x054C
            if (wMid == 0x054C) {
              _winmmJoyId = id;
              if (wPid == 0x0CE6 || wPid == 0x0DF2) {
                _winmmDeviceType = ActiveInputDevice.dualsense;
                if (state.device != ActiveInputDevice.dualsense) {
                  state = state.copyWith(
                    device: ActiveInputDevice.dualsense,
                    deviceLabel: 'DualSense',
                  );
                }
                return;
              } else {
                _winmmDeviceType = ActiveInputDevice.dualshock4;
                if (state.device != ActiveInputDevice.dualshock4) {
                  state = state.copyWith(
                    device: ActiveInputDevice.dualshock4,
                    deviceLabel: 'DualShock 4',
                  );
                }
                return;
              }
            }
          }
        }
      }
    }

    if (_xinputGetState != null && _xStatePtr != null) {
      for (int idx = 0; idx < 4; idx++) {
        if (_xinputGetState!(idx, _xStatePtr!) == 0) {
          if (state.device != ActiveInputDevice.xbox) {
            state = state.copyWith(
              device: ActiveInputDevice.xbox,
              deviceLabel: 'Xbox',
            );
          }
          return;
        }
      }
    }

    // Limpe o estado ao desconectar para que o próximo controle não herde botões pressionados.
    _prevJoyButtons = 0;
    _prevXButtons = 0;
    _prevXLt = false;
    _prevXRt = false;
    _heldDir = null;
    if (state.device != ActiveInputDevice.remote) {
      state = state.copyWith(
        device: ActiveInputDevice.remote,
        deviceLabel: 'Controle Remoto',
      );
    }
  }

  void _emitDirectionWithRepeat(GamepadCommand? dir) {
    final now = DateTime.now();
    if (dir == null) {
      _heldDir = null;
      return;
    }
    if (_heldDir != dir) {
      _heldDir = dir;
      _dirHoldStart = now;
      _lastDirEmit = now;
      _emitCommand(dir);
      return;
    }
    final heldMs = now.difference(_dirHoldStart).inMilliseconds;
    final sinceLastMs = now.difference(_lastDirEmit).inMilliseconds;
    if (heldMs > 280 && sinceLastMs >= 90) {
      _lastDirEmit = now;
      _emitCommand(dir);
    }
  }

  void _pollWindowsGamepads() {
    if (!_isAppForeground()) return;

    // 1. Sony DualSense PS5 / DualShock 4 (nativo via WinMM — USB e Bluetooth)
    if (_winmmJoyId >= 0 &&
        _winmmDeviceType != null &&
        _joyGetPosEx != null &&
        _joyInfoPtr != null) {
      _joyInfoPtr!.ref.dwSize = ffi.sizeOf<_JoyInfoEx>();
      _joyInfoPtr!.ref.dwFlags = 0xFF;
      if (_joyGetPosEx!(_winmmJoyId, _joyInfoPtr!) == 0) {
        final j = _joyInfoPtr!.ref;
        final btns = j.dwButtons;
        final newlyPressed = btns & ~_prevJoyButtons;
        _prevJoyButtons = btns;

        if (newlyPressed != 0) {
          setConsoleMode(
            _winmmDeviceType!,
            _winmmDeviceType == ActiveInputDevice.dualsense ? 'DualSense' : 'DualShock 4',
          );
          // Mapeamento DualSense / DualShock 4 no Windows:
          // Bit 0 (1): □ Quadrado -> Buscar
          // Bit 1 (2): ✕ X -> Selecionar / OK
          // Bit 2 (4): ○ Bola -> Voltar
          // Bit 3 (8): △ Triângulo -> Opções / Menu Rápido
          // Bit 4 (16): L1 -> Aba Anterior / Canal Anterior
          // Bit 5 (32): R1 -> Próxima Aba / Próximo Canal
          // Bit 6 (64): L2 -> Voltar 10s / Página Anterior
          // Bit 7 (128): R2 -> Avançar 10s / Próxima Página
          // Bit 9 (512): Options -> Menu Lateral
          if ((newlyPressed & (1 << 1)) != 0) _emitCommand(GamepadCommand.confirm);
          if ((newlyPressed & (1 << 2)) != 0) _emitCommand(GamepadCommand.back);
          if ((newlyPressed & (1 << 0)) != 0) _emitCommand(GamepadCommand.search);
          if ((newlyPressed & (1 << 3)) != 0) _emitCommand(GamepadCommand.options);
          if ((newlyPressed & (1 << 4)) != 0) _emitCommand(GamepadCommand.prevTab);
          if ((newlyPressed & (1 << 5)) != 0) _emitCommand(GamepadCommand.nextTab);
          if ((newlyPressed & (1 << 6)) != 0) _emitCommand(GamepadCommand.rewind);
          if ((newlyPressed & (1 << 7)) != 0) _emitCommand(GamepadCommand.fastForward);
          if ((newlyPressed & (1 << 9)) != 0) _emitCommand(GamepadCommand.menu);
        }

        GamepadCommand? dir;
        final pov = j.dwPOV;
        if (pov != 65535 && pov <= 36000) {
          if (pov >= 31500 || pov <= 4500) {
            dir = GamepadCommand.up;
          } else if (pov > 4500 && pov < 13500) {
            dir = GamepadCommand.right;
          } else if (pov >= 13500 && pov <= 22500) {
            dir = GamepadCommand.down;
          } else if (pov > 22500 && pov < 31500) {
            dir = GamepadCommand.left;
          }
        }
        if (dir == null) {
          // Analógico Esquerdo (0..65535, centro ~32767, deadzone 38%)
          if (j.dwXpos < 15000) {
            dir = GamepadCommand.left;
          } else if (j.dwXpos > 50500) {
            dir = GamepadCommand.right;
          } else if (j.dwYpos < 15000) {
            dir = GamepadCommand.up;
          } else if (j.dwYpos > 50500) {
            dir = GamepadCommand.down;
          }
        }
        if (dir != null) {
          setConsoleMode(
            _winmmDeviceType!,
            _winmmDeviceType == ActiveInputDevice.dualsense ? 'DualSense' : 'DualShock 4',
          );
        }
        _emitDirectionWithRepeat(dir);
        return;
      }
    }

    // 2. Xbox One / Series X|S / 360 (XInput — mesmo mapeamento unificado!)
    if (_xinputGetState != null && _xStatePtr != null) {
      for (int idx = 0; idx < 4; idx++) {
        if (_xinputGetState!(idx, _xStatePtr!) == 0) {
          final gp = _xStatePtr!.ref.gamepad;
          final btns = gp.wButtons;
          final newlyPressed = btns & ~_prevXButtons;
          _prevXButtons = btns;

          final ltNow = gp.bLeftTrigger > 140;
          final rtNow = gp.bRightTrigger > 140;
          final ltPressed = ltNow && !_prevXLt;
          final rtPressed = rtNow && !_prevXRt;
          _prevXLt = ltNow;
          _prevXRt = rtNow;

          if (newlyPressed != 0 || ltPressed || rtPressed) {
            setConsoleMode(ActiveInputDevice.xbox, 'Xbox');
            // A -> Selecionar | B -> Voltar | X -> Buscar | Y -> Opções
            // LB/RB -> Abas / Canais | LT/RT -> -10s / +10s | Start -> Menu
            if ((newlyPressed & 0x1000) != 0) _emitCommand(GamepadCommand.confirm);
            if ((newlyPressed & 0x2000) != 0) _emitCommand(GamepadCommand.back);
            if ((newlyPressed & 0x4000) != 0) _emitCommand(GamepadCommand.search);
            if ((newlyPressed & 0x8000) != 0) _emitCommand(GamepadCommand.options);
            if ((newlyPressed & 0x0100) != 0) _emitCommand(GamepadCommand.prevTab);
            if ((newlyPressed & 0x0200) != 0) _emitCommand(GamepadCommand.nextTab);
            if (ltPressed) _emitCommand(GamepadCommand.rewind);
            if (rtPressed) _emitCommand(GamepadCommand.fastForward);
            if ((newlyPressed & 0x0010) != 0) _emitCommand(GamepadCommand.menu);
          }

          GamepadCommand? dir;
          if ((btns & 0x0001) != 0 || gp.sThumbLY > _xInputThumbDeadzone) {
            dir = GamepadCommand.up;
          } else if ((btns & 0x0002) != 0 || gp.sThumbLY < -_xInputThumbDeadzone) {
            dir = GamepadCommand.down;
          } else if ((btns & 0x0004) != 0 || gp.sThumbLX < -_xInputThumbDeadzone) {
            dir = GamepadCommand.left;
          } else if ((btns & 0x0008) != 0 || gp.sThumbLX > _xInputThumbDeadzone) {
            dir = GamepadCommand.right;
          }
          if (dir != null) {
            setConsoleMode(ActiveInputDevice.xbox, 'Xbox');
          }
          _emitDirectionWithRepeat(dir);
          return;
        }
      }
    }
  }

  void setConsoleMode(ActiveInputDevice device, String label) {
    final shouldHideCursor = !state.bigPictureMode;
    if (state.device != device || state.hideMouseCursor != shouldHideCursor) {
      state = state.copyWith(
        device: device,
        deviceLabel: label,
        hideMouseCursor: shouldHideCursor,
      );
    }
  }

  void notifyRemoteKeyPressed() {
    if (!state.bigPictureMode && !state.hideMouseCursor) {
      state = state.copyWith(hideMouseCursor: true);
    }
  }

  void notifyMouseMoved() {
    if (state.hideMouseCursor) {
      state = state.copyWith(hideMouseCursor: false);
    }
  }

  Future<void> setBigPictureMode(bool enabled) async {
    state = state.copyWith(
      bigPictureMode: enabled,
      hideMouseCursor: enabled ? false : state.hideMouseCursor,
    );
    if (Platform.isWindows) {
      try {
        await windowManager.setFullScreen(enabled);
      } catch (_) {}
    }
  }

  Future<void> toggleBigPictureMode() => setBigPictureMode(!state.bigPictureMode);

  @override
  void dispose() {
    _pollTimer?.cancel();
    _detectTimer?.cancel();
    _commandCtrl.close();
    if (_free != null) {
      if (_xStatePtr != null) _free!(_xStatePtr!.cast());
      if (_joyInfoPtr != null) _free!(_joyInfoPtr!.cast());
      if (_joyCapsPtr != null) _free!(_joyCapsPtr!.cast());
      if (_pidPtr != null) _free!(_pidPtr!.cast());
    }
    super.dispose();
  }
}

final consoleInputProvider =
    StateNotifierProvider<ConsoleInputController, ConsoleInputState>(
  (ref) => ConsoleInputController(),
);
