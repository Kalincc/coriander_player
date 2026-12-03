import 'dart:async';
import 'dart:io';

import 'package:coriander_player/library/musicbrainz_artist_client.dart';
import 'package:flutter_test/flutter_test.dart';

const _id = '11111111-1111-1111-1111-111111111111';
const _other = '22222222-2222-2222-2222-222222222222';

Map<String, dynamic> _artist({String id = _id, String name = 'A-Mei'}) => {
      'id': id,
      'name': name,
      'score': 100,
      'aliases': [
        {'name': '張惠妹', 'locale': 'zh', 'primary': true, 'type': 'Artist name'},
        {'name': 'A-Mei', 'type': 'Artist name'},
        {'name': 'Mistyped', 'type': 'Search hint'},
      ],
    };

Map<String, dynamic> _work(String title, {String id = _id}) => {
      'title': title,
      'artist-credit': [
        {
          'artist': {'id': id}
        }
      ],
    };

void main() {
  test('unique exact alias and corroborating album permit automatic identity',
      () async {
    final requests = <Uri>[];
    final client = MusicBrainzArtistClient(
        interval: Duration.zero,
        requestJson: (uri) async {
          requests.add(uri);
          return uri.path.endsWith('/artist')
              ? {
                  'count': 1,
                  'artists': [_artist()]
                }
              : {
                  'release-groups': [_work('真實')]
                };
        });
    addTearDown(client.cancel);
    final result = await client.lookup('A-Mei', albums: ['真实']);
    expect(result.automaticId, _id);
    expect(result.candidates.single.name, '张惠妹');
    expect(result.candidates.single.evidence, contains('真实'));
    expect(result.candidates.single.aliases, isNot(contains('Mistyped')));
    expect(requests, hasLength(2));
    expect(
        requests.every(
            (uri) => uri.host == 'musicbrainz.org' && uri.scheme == 'https'),
        isTrue);
    expect(requests[1].queryParameters['query'], contains('arid:$_id'));
  });

  test('score 100, homonyms, and truncated results never imply certainty',
      () async {
    for (final artists in [
      [_artist(), _artist(id: _other)],
      [_artist()]
    ]) {
      var calls = 0;
      final client = MusicBrainzArtistClient(
          interval: Duration.zero,
          requestJson: (_) async {
            calls++;
            return {'count': artists.length == 1 ? 6 : 2, 'artists': artists};
          });
      final result = await client.lookup('A-Mei', albums: ['真实']);
      expect(result.automaticId, isNull);
      expect(calls, 1);
      client.cancel();
    }
  });

  test('search hints cannot establish an artist identity', () async {
    var calls = 0;
    final client = MusicBrainzArtistClient(
        interval: Duration.zero,
        requestJson: (_) async {
          calls++;
          return {
            'count': 1,
            'artists': [_artist()]
          };
        });
    expect(
        (await client.lookup('Mistyped', albums: ['真实'])).automaticId, isNull);
    expect(calls, 1);
  });

  test(
      'works need exact titles and the same artist ID; two songs can corroborate',
      () async {
    for (final correct in [false, true]) {
      final client = MusicBrainzArtistClient(
          interval: Duration.zero,
          requestJson: (uri) async {
            if (uri.path.endsWith('/artist')) {
              return {
                'count': 1,
                'artists': [_artist()]
              };
            }
            if (uri.path.endsWith('/release-group')) {
              return {
                'release-groups': [_work('真实', id: _other), _work('真实 Live')]
              };
            }
            final title =
                uri.queryParameters['query']!.contains('第一首') ? '第一首' : '第二首';
            return {
              'recordings': [_work(title, id: correct ? _id : _other)]
            };
          });
      final result =
          await client.lookup('A-Mei', albums: ['真实'], titles: ['第一首', '第二首']);
      expect(result.automaticId, correct ? _id : null);
      if (correct) expect(result.candidates.single.evidence, contains('两首歌曲'));
      client.cancel();
    }
  });

  test('literal names are Lucene-escaped, not interpreted as query operators',
      () async {
    late Uri requested;
    final client = MusicBrainzArtistClient(
        interval: Duration.zero,
        requestJson: (uri) async {
          requested = uri;
          return {'count': 0, 'artists': []};
        });
    await client.lookup('A" OR *:*');
    expect(requested.queryParameters['query'], contains(r'A\" OR \*\:\*'));
    expect(requested.queryParameters['limit'], '5');
  });

  test('two spellings of one song cannot count as two corroborating songs',
      () async {
    final client = MusicBrainzArtistClient(
        interval: Duration.zero,
        requestJson: (uri) async {
          if (uri.path.endsWith('/artist')) {
            return {
              'count': 1,
              'artists': [_artist()]
            };
          }
          return {
            'recordings': [_work('紅豆')]
          };
        });
    final result = await client.lookup('A-Mei', titles: ['紅豆', ' 红豆 ']);
    expect(result.automaticId, isNull);
  });

  test('malformed remote identities fail without becoming candidates',
      () async {
    final client = MusicBrainzArtistClient(
        interval: Duration.zero,
        requestJson: (_) async => {
              'count': 1,
              'artists': [_artist(id: '../../other')]
            });
    await expectLater(client.lookup('A-Mei'), throwsFormatException);
  });

  test('cancelled in-flight results cannot launch more requests', () async {
    final response = Completer<Map<String, dynamic>>();
    final started = Completer<void>();
    var calls = 0;
    final client = MusicBrainzArtistClient(
        interval: Duration.zero,
        requestJson: (_) {
          calls++;
          started.complete();
          return response.future;
        });
    final task = client.lookup('A-Mei', albums: ['真实']);
    final check = expectLater(task, throwsStateError);
    await started.future;
    client.cancel();
    response.complete({
      'count': 1,
      'artists': [_artist()]
    });
    await check;
    expect(calls, 1);
  });

  test('requests are paced and an unresponsive service has a bounded timeout',
      () async {
    final starts = <DateTime>[];
    final client = MusicBrainzArtistClient(
        interval: const Duration(milliseconds: 40),
        requestJson: (_) async {
          starts.add(DateTime.now());
          return {'count': 0, 'artists': []};
        });
    await client.lookup('First');
    await client.lookup('Second');
    expect(starts[1].difference(starts[0]).inMilliseconds,
        greaterThanOrEqualTo(35));
    final stalled = MusicBrainzArtistClient(
        interval: Duration.zero,
        timeout: const Duration(milliseconds: 10),
        requestJson: (_) => Completer<Map<String, dynamic>>().future);
    await expectLater(
        stalled.lookup('A-Mei'), throwsA(isA<TimeoutException>()));
    stalled.cancel();
  });

  if (Platform.environment['CORIANDER_TEST_MUSICBRAINZ'] == '1') {
    test('live MusicBrainz API read-only lookup', () async {
      final client = MusicBrainzArtistClient();
      addTearDown(client.cancel);
      final result = await client.lookup('A-Mei', albums: ['姊妹']);
      expect(result.candidates.any((candidate) => candidate.matches('A-Mei')),
          isTrue);
      // Availability alone does not prove that an identity was corroborated.
      stdout.writeln({
        'automaticId': result.automaticId,
        'candidates': [
          for (final candidate in result.candidates)
            {
              'id': candidate.id,
              'name': candidate.name,
              'evidence': candidate.evidence
            }
        ]
      });
    });
  }

  test(
      'temporary server throttling retries once and persistent throttling stops',
      () async {
    for (final recovers in [true, false]) {
      var calls = 0;
      final client = MusicBrainzArtistClient(
          interval: Duration.zero,
          requestJson: (_) async {
            calls++;
            if (!recovers || calls == 1) {
              throw MusicBrainzBusy(503, Duration.zero);
            }
            return {'count': 0, 'artists': []};
          });
      if (recovers) {
        expect((await client.lookup('A-Mei')).candidates, isEmpty);
      } else {
        await expectLater(
            client.lookup('A-Mei'), throwsA(isA<MusicBrainzBusy>()));
      }
      expect(calls, 2);
      client.cancel();
    }
  });

  test('server backoff can be cancelled before the retry', () async {
    final started = Completer<void>();
    var calls = 0;
    final client = MusicBrainzArtistClient(
        interval: Duration.zero,
        requestJson: (_) async {
          calls++;
          started.complete();
          throw MusicBrainzBusy(503, Duration.zero);
        });
    final task = client.lookup('A-Mei');
    final check = expectLater(task, throwsStateError);
    await started.future;
    client.cancel();
    await check;
    expect(calls, 1);
  });
}
