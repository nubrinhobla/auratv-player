import 'dart:async';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
// Native Windows FFI bindings: XInput (Xbox One / Series / 360) + WinMM (DS4 / DualSense)
// Zero external C++ plugins — uses built-in Windows xinput1_4.dll & winmm.dll!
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

class ConsoleInputController extends StateNotifier<ConsoleInputState> {
  final _commandCtrl = StreamController<GamepadCommand>.broadcast();
  Stream<GamepadCommand> get commands => _commandCtrl.stream;

  Timer? _pollTimer;
  Timer? _detectTimer;

  _XInputGetStateDart? _xinputGetState;
  _JoyGetPosExDart? _joyGetPosEx;
  _JoyGetDevCapsWDart? _joyGetDevCapsW;
  _CallocDart? _calloc;
  _FreeDart? _free;

  ffi.Pointer<_XInputState>? _xStatePtr;
  ffi.Pointer<_JoyInfoEx>? _joyInfoPtr;
  ffi.Pointer<ffi.Uint8>? _joyCapsPtr;

  int _prevXButtons = 0;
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

  /// Detecta automaticamente Xbox One/Series (XInput) e Sony DualShock 4 / DualSense (VID 0x054C via WinMM)
  void _detectConnectedControllers() {
    if (_joyGetDevCapsW != null && _joyCapsPtr != null && _joyGetPosEx != null && _joyInfoPtr != null) {
      _winmmJoyId = -1;
      _winmmDeviceType = null;
      for (int id = 0; id < 8; id++) {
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
                    deviceLabel: 'DualSense PS5',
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
              deviceLabel: 'Controle Xbox',
            );
          }
          return;
        }
      }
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
      _commandCtrl.add(dir);
      return;
    }
    final heldMs = now.difference(_dirHoldStart).inMilliseconds;
    final sinceLastMs = now.difference(_lastDirEmit).inMilliseconds;
    if (heldMs > 300 && sinceLastMs >= 95) {
      _lastDirEmit = now;
      _commandCtrl.add(dir);
    }
  }

  void _pollWindowsGamepads() {
    // 1. Sony DualShock 4 / DualSense (DirectInput / WinMM)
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
          setConsoleMode(_winmmDeviceType!,
              _winmmDeviceType == ActiveInputDevice.dualsense ? 'DualSense PS5' : 'DualShock 4');
          // DualShock 4 / DualSense HID bit layout:
          // bit 0: Square (□), bit 1: Cross (✕), bit 2: Circle (○), bit 3: Triangle (△)
          // bit 4: L1, bit 5: R1, bit 6: L2, bit 7: R2, bit 9: Options
          if ((newlyPressed & (1 << 1)) != 0) _commandCtrl.add(GamepadCommand.confirm);
          if ((newlyPressed & (1 << 2)) != 0) _commandCtrl.add(GamepadCommand.back);
          if ((newlyPressed & (1 << 0)) != 0) _commandCtrl.add(GamepadCommand.search);
          if ((newlyPressed & (1 << 3)) != 0) _commandCtrl.add(GamepadCommand.options);
          if ((newlyPressed & (1 << 4)) != 0) _commandCtrl.add(GamepadCommand.prevTab);
          if ((newlyPressed & (1 << 5)) != 0) _commandCtrl.add(GamepadCommand.nextTab);
          if ((newlyPressed & (1 << 6)) != 0) _commandCtrl.add(GamepadCommand.rewind);
          if ((newlyPressed & (1 << 7)) != 0) _commandCtrl.add(GamepadCommand.fastForward);
          if ((newlyPressed & (1 << 9)) != 0) _commandCtrl.add(GamepadCommand.menu);
        }

        GamepadCommand? dir;
        final pov = j.dwPOV;
        if (pov != 65535) {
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
          // Left Stick (0..65535, center ~32767)
          if (j.dwXpos < 16000) {
            dir = GamepadCommand.left;
          } else if (j.dwXpos > 49500) {
            dir = GamepadCommand.right;
          } else if (j.dwYpos < 16000) {
            dir = GamepadCommand.up;
          } else if (j.dwYpos > 49500) {
            dir = GamepadCommand.down;
          }
        }
        if (dir != null) {
          setConsoleMode(_winmmDeviceType!,
              _winmmDeviceType == ActiveInputDevice.dualsense ? 'DualSense PS5' : 'DualShock 4');
        }
        _emitDirectionWithRepeat(dir);
        return;
      }
    }

    // 2. Xbox One / Series X|S / 360 (XInput)
    if (_xinputGetState != null && _xStatePtr != null) {
      for (int idx = 0; idx < 4; idx++) {
        if (_xinputGetState!(idx, _xStatePtr!) == 0) {
          final gp = _xStatePtr!.ref.gamepad;
          final btns = gp.wButtons;
          final newlyPressed = btns & ~_prevXButtons;
          _prevXButtons = btns;

          if (newlyPressed != 0) {
            setConsoleMode(ActiveInputDevice.xbox, 'Controle Xbox');
            // XInput masks: A=0x1000, B=0x2000, X=0x4000, Y=0x8000, LB=0x0100, RB=0x0200, Start=0x0010
            if ((newlyPressed & 0x1000) != 0) _commandCtrl.add(GamepadCommand.confirm);
            if ((newlyPressed & 0x2000) != 0) _commandCtrl.add(GamepadCommand.back);
            if ((newlyPressed & 0x4000) != 0) _commandCtrl.add(GamepadCommand.search);
            if ((newlyPressed & 0x8000) != 0) _commandCtrl.add(GamepadCommand.options);
            if ((newlyPressed & 0x0100) != 0) _commandCtrl.add(GamepadCommand.prevTab);
            if ((newlyPressed & 0x0200) != 0) _commandCtrl.add(GamepadCommand.nextTab);
            if ((newlyPressed & 0x0010) != 0) _commandCtrl.add(GamepadCommand.menu);
          }

          GamepadCommand? dir;
          if ((btns & 0x0001) != 0 || gp.sThumbLY > 16000) {
            dir = GamepadCommand.up;
          } else if ((btns & 0x0002) != 0 || gp.sThumbLY < -16000) {
            dir = GamepadCommand.down;
          } else if ((btns & 0x0004) != 0 || gp.sThumbLX < -16000) {
            dir = GamepadCommand.left;
          } else if ((btns & 0x0008) != 0 || gp.sThumbLX > 16000) {
            dir = GamepadCommand.right;
          }
          if (dir != null) {
            setConsoleMode(ActiveInputDevice.xbox, 'Controle Xbox');
          }
          _emitDirectionWithRepeat(dir);
          return;
        }
      }
    }
  }

  void setConsoleMode(ActiveInputDevice device, String label) {
    if (state.device != device || !state.hideMouseCursor) {
      state = state.copyWith(
        device: device,
        deviceLabel: label,
        hideMouseCursor: true,
      );
    }
  }

  void notifyRemoteKeyPressed() {
    if (!state.hideMouseCursor) {
      state = state.copyWith(hideMouseCursor: true);
    }
  }

  void notifyMouseMoved() {
    // No Modo TV / Big Picture, o mouse é 100% ignorado!
    if (state.bigPictureMode) return;
    if (state.hideMouseCursor) {
      state = state.copyWith(hideMouseCursor: false);
    }
  }

  Future<void> setBigPictureMode(bool enabled) async {
    state = state.copyWith(
      bigPictureMode: enabled,
      hideMouseCursor: enabled ? true : state.hideMouseCursor,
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
    }
    super.dispose();
  }
}

final consoleInputProvider =
    StateNotifierProvider<ConsoleInputController, ConsoleInputState>(
  (ref) => ConsoleInputController(),
);
