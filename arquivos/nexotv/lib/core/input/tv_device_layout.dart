import 'dart:io';

/// Native Android TV detection is independent of density and display size.
class TvDeviceLayout {
  static bool isAndroidTv = false;
  static bool get fixedSidebar => isAndroidTv || Platform.isWindows;

  static bool isPhoneLayout(double shortestSide, {required bool androidTv}) =>
      !androidTv && shortestSide < 600;
}
