import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexotv_player/core/iptv/xtream_client.dart';
import 'package:nexotv_player/core/models/iptv_models.dart';

void main() {
  test('VOD keeps movie type, provider path, profile and encoded credentials', () async {
    final client = XtreamClient(
      serverUrl: 'https://example.invalid/panel/player_api.php?foo=bar',
      username: 'user+1',
      password: 'x/y?#',
      textFetcher: (url) async {
        final action = Uri.parse(url).queryParameters['action'];
        if (action == 'get_vod_categories') {
          return jsonEncode([{'category_id': 7, 'category_name': 'Cinema'}]);
        }
        if (action == 'get_vod_streams') {
          return jsonEncode([
            {'stream_id': 101, 'name': 'Movie', 'category_id': 7, 'container_extension': '.MKV'},
            {'vod_id': '102', 'title': 'Other movie'},
            {'name': 'Invalid entry'},
          ]);
        }
        throw StateError('Unexpected action: $action');
      },
    );
    final movies = await client.fetchVodMovies(profileId: 'provider');
    expect(movies, hasLength(2));
    expect(movies.first.contentType, MediaContentType.movie);
    expect(movies.first.sourceProfileId, 'provider');
    expect(movies.first.groupTitle, 'Cinema');
    expect(Uri.parse(movies.first.streamUrl).pathSegments,
        ['panel', 'movie', 'user+1', 'x/y?#', '101.mkv']);
    expect(Uri.parse(movies[1].streamUrl).pathSegments.last, '102.mp4');
    expect(Uri.parse(movies.first.streamUrl).query, isEmpty);
    expect(Uri.parse(movies.first.streamUrl).fragment, isEmpty);
  });
}
