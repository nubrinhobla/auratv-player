import 'package:flutter_test/flutter_test.dart';
import 'package:nexotv_player/core/models/iptv_models.dart';
import 'package:nexotv_player/core/player/series_intro_marker_store.dart';
import 'package:nexotv_player/core/player/series_playback_policy.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
    test('first opening needs a user-calibrated endpoint, not a guessed skip', () {
      expect(
        SeriesPlaybackPolicy.shouldOfferIntroCalibration(
          isSeries: true,
          position: const Duration(minutes: 1, seconds: 27),
          duration: const Duration(minutes: 42),
          marker: null,
          markerLoaded: true,
        ),
        isTrue,
      );
      expect(
        SeriesPlaybackPolicy.shouldOfferIntroCalibration(
          isSeries: true,
          position: const Duration(minutes: 6),
          duration: const Duration(minutes: 42),
          marker: null,
          markerLoaded: true,
        ),
        isFalse,
      );
      expect(
        SeriesPlaybackPolicy.shouldOfferIntroCalibration(
          isSeries: false,
          position: const Duration(seconds: 25),
          duration: const Duration(minutes: 42),
          marker: null,
          markerLoaded: true,
        ),
        isFalse,
      );
    });

    test('marker is valid only inside a plausible opening interval', () {
      expect(
        SeriesPlaybackPolicy.isValidMarker(
          position: const Duration(minutes: 1, seconds: 31),
          duration: const Duration(minutes: 42),
        ),
        isTrue,
      );
      expect(
        SeriesPlaybackPolicy.isValidMarker(
          position: const Duration(minutes: 6),
          duration: const Duration(minutes: 42),
        ),
        isFalse,
      );
      expect(
        SeriesPlaybackPolicy.isValidMarker(
          position: const Duration(minutes: 1),
          duration: const Duration(minutes: 1, seconds: 1),
        ),
        isFalse,
      );
    });

    test('skip seeks to the saved endpoint and is hidden once reached', () {
      const endpoint = Duration(minutes: 1, seconds: 31);
      expect(
        SeriesPlaybackPolicy.introTarget(
          position: const Duration(seconds: 25),
          duration: const Duration(minutes: 42),
          marker: endpoint,
        ),
        endpoint,
      );
      expect(
        SeriesPlaybackPolicy.shouldShowSkipIntro(
          isSeries: true,
          position: const Duration(seconds: 25),
          duration: const Duration(minutes: 42),
          marker: endpoint,
          alreadySkipped: false,
        ),
        isTrue,
      );
      expect(
        SeriesPlaybackPolicy.shouldShowSkipIntro(
          isSeries: true,
          position: endpoint,
          duration: const Duration(minutes: 42),
          marker: endpoint,
          alreadySkipped: false,
        ),
        isFalse,
      );
      expect(
        SeriesPlaybackPolicy.introTarget(
          position: const Duration(minutes: 2),
          duration: const Duration(minutes: 42),
          marker: endpoint,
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

  test('series opening marker persists and stays isolated by series', () async {
    SharedPreferences.setMockInitialValues({});
    const expected = Duration(minutes: 1, seconds: 32, milliseconds: 450);
    await SeriesIntroMarkerStore.write('series-a', expected);

    expect(await SeriesIntroMarkerStore.read('series-a'), expected);
    expect(await SeriesIntroMarkerStore.read('series-b'), isNull);
  });
}
