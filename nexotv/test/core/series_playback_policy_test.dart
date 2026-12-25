import 'package:flutter_test/flutter_test.dart';
import 'package:nexotv_player/core/models/iptv_models.dart';
import 'package:nexotv_player/core/player/series_playback_policy.dart';

void main() {
  test('series playback queue is sorted across season boundaries', () {
    final show = SeriesShow(
      id: 'show',
      title: 'Show',
      groupTitle: 'Drama',
      seasons: [
        SeriesSeason(
          seasonNumber: 2,
          title: 'Season 2',
          episodes: [
            const SeriesEpisode(
              id: 's2e2',
              seasonNumber: 2,
              episodeNumber: 2,
              title: 'Second',
              streamUrl: 'https://example.invalid/s2e2',
            ),
            const SeriesEpisode(
              id: 's2e1',
              seasonNumber: 2,
              episodeNumber: 1,
              title: 'First',
              streamUrl: 'https://example.invalid/s2e1',
            ),
          ],
        ),
        SeriesSeason(
          seasonNumber: 1,
          title: 'Season 1',
          episodes: [
            const SeriesEpisode(
              id: 's1e2',
              seasonNumber: 1,
              episodeNumber: 2,
              title: 'Second',
              streamUrl: 'https://example.invalid/s1e2',
            ),
            const SeriesEpisode(
              id: 's1e1',
              seasonNumber: 1,
              episodeNumber: 1,
              title: 'First',
              streamUrl: 'https://example.invalid/s1e1',
            ),
          ],
        ),
      ],
    );

    expect(show.episodesInPlaybackOrder.map((episode) => episode.id), [
      's1e1',
      's1e2',
      's2e1',
      's2e2',
    ]);
  });

  group('SeriesPlaybackPolicy', () {
    test('skip-opening action is limited to early series playback', () {
      expect(
        SeriesPlaybackPolicy.shouldShowSkipIntro(
          isSeries: true,
          position: const Duration(seconds: 25),
          duration: const Duration(minutes: 42),
          alreadySkipped: false,
        ),
        isTrue,
      );
      expect(
        SeriesPlaybackPolicy.shouldShowSkipIntro(
          isSeries: false,
          position: const Duration(seconds: 25),
          duration: const Duration(minutes: 42),
          alreadySkipped: false,
        ),
        isFalse,
      );
      expect(
        SeriesPlaybackPolicy.shouldShowSkipIntro(
          isSeries: true,
          position: const Duration(minutes: 3),
          duration: const Duration(minutes: 42),
          alreadySkipped: false,
        ),
        isFalse,
      );
    });

    test('skip target does not seek backwards or past a short video', () {
      expect(
        SeriesPlaybackPolicy.skipIntroTarget(
          position: const Duration(seconds: 20),
          duration: const Duration(minutes: 42),
        ),
        SeriesPlaybackPolicy.introSkipTarget,
      );
      expect(
        SeriesPlaybackPolicy.skipIntroTarget(
          position: const Duration(seconds: 95),
          duration: const Duration(minutes: 42),
        ),
        isNull,
      );
      expect(
        SeriesPlaybackPolicy.skipIntroTarget(
          position: const Duration(seconds: 20),
          duration: const Duration(seconds: 92),
        ),
        isNull,
      );
    });

    test('next episode preview appears only in the final 30 seconds', () {
      expect(
        SeriesPlaybackPolicy.shouldShowNextEpisode(
          isSeries: true,
          hasNextEpisode: true,
          position: const Duration(minutes: 41, seconds: 35),
          duration: const Duration(minutes: 42),
        ),
        isTrue,
      );
      expect(
        SeriesPlaybackPolicy.shouldShowNextEpisode(
          isSeries: true,
          hasNextEpisode: false,
          position: const Duration(minutes: 41, seconds: 35),
          duration: const Duration(minutes: 42),
        ),
        isFalse,
      );
    });

    test('episode end fallback ignores pause and buffering', () {
      bool ended({bool playing = false, bool buffering = false}) =>
          SeriesPlaybackPolicy.reachedEpisodeEnd(
            isSeries: true,
            isPlaying: playing,
            isBuffering: buffering,
            position: const Duration(minutes: 42),
            duration: const Duration(minutes: 42),
          );
      expect(ended(), isTrue);
      expect(ended(playing: true), isFalse);
      expect(ended(buffering: true), isFalse);
    });
  });
}
