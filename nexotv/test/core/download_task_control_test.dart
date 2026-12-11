import 'package:flutter_test/flutter_test.dart';
import 'package:nexotv_player/core/download/video_download_service.dart';

void main() {
  group('DownloadTaskControl', () {
    test('pauses the stream gate until resumed', () async {
      final control = DownloadTaskControl()..pause();
      var continued = false;
      final waiting = control.waitUntilResumed().then((_) => continued = true);

      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(continued, isFalse);

      control.resume();
      await waiting;
      expect(continued, isTrue);
    });

    test('cancellation releases a paused gate and reports cancellation', () async {
      final control = DownloadTaskControl()..pause();
      final waiting = control.waitUntilResumed();
      control.cancel();

      await expectLater(waiting, throwsA(isA<DownloadCancelledException>()));
    });

    test('cancel invokes the active request abort callback once', () {
      final control = DownloadTaskControl();
      final owner = Object();
      var aborts = 0;
      control.bindAbort(owner, () => aborts++);

      control.cancel();
      control.cancel();

      expect(aborts, 1);
      control.unbindAbort(owner);
    });
  });
}
