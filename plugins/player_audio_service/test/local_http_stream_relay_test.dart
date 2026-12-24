import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:opendeck_plugin_player_audio_service/player_audio_service.dart';

Future<void> _waitFor(bool Function() condition) async {
  for (var i = 0; i < 50 && !condition(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(condition(), isTrue, reason: 'timed out waiting for relay request');
}

void main() {
  test(
    'relay streams ranges, forwards headers/HEAD, and hides signed URLs',
    () async {
      final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final relay = LocalHttpStreamRelay();
      final client = HttpClient();
      addTearDown(() async {
        client.close(force: true);
        await relay.dispose();
        await upstream.close(force: true);
      });

      final captured = <({String method, String? range, String? auth})>[];
      final bytes = List<int>.generate(16, (index) => index);
      unawaited(
        upstream.forEach((request) async {
          captured.add((
            method: request.method,
            range: request.headers.value(HttpHeaders.rangeHeader),
            auth: request.headers.value(HttpHeaders.authorizationHeader),
          ));
          if (request.method == 'HEAD') {
            request.response
              ..statusCode = 200
              ..headers.contentType = ContentType('audio', 'mpeg')
              ..contentLength = bytes.length;
            await request.response.close();
            return;
          }
          final range = request.headers.value(HttpHeaders.rangeHeader);
          if (range == 'bytes=2-5') {
            request.response
              ..statusCode = 206
              ..headers.contentType = ContentType('audio', 'mpeg')
              ..headers.set(HttpHeaders.contentRangeHeader, 'bytes 2-5/16')
              ..contentLength = 4
              ..add(bytes.sublist(2, 6));
          } else {
            request.response
              ..statusCode = 200
              ..headers.contentType = ContentType('audio', 'mpeg')
              ..contentLength = bytes.length
              ..add(bytes);
          }
          await request.response.close();
        }),
      );

      final relayUri = await relay.register(
        Uri.parse(
          'http://127.0.0.1:${upstream.port}/audio.mp3?token=signed-secret',
        ),
        const {
          'Authorization': 'Bearer stream-token',
          'X-Stream-Client': 'OpenDeck',
        },
      );

      // The path is an unguessable capability, not a sequential route number.
      final token = relayUri.pathSegments[1].split('.').first;
      expect(token, matches(RegExp(r'^[0-9a-f]{32}$')));
      expect(relayUri.toString(), isNot(contains('signed-secret')));
      expect(
        relayUri.toString(),
        isNot(contains('127.0.0.1:${upstream.port}')),
      );

      final headRequest = await client.headUrl(relayUri);
      final headResponse = await headRequest.close();
      await headResponse.drain<void>();
      expect(headResponse.statusCode, 200);
      expect(headResponse.headers.contentType?.mimeType, 'audio/mpeg');
      expect(headResponse.contentLength, 16);
      await _waitFor(() => captured.length == 1);
      expect(captured.last.method, 'HEAD');
      expect(captured.last.auth, 'Bearer stream-token');

      final rangeRequest = await client.getUrl(relayUri);
      rangeRequest.headers.set(HttpHeaders.rangeHeader, 'bytes=2-5');
      final rangeResponse = await rangeRequest.close();
      final body = await rangeResponse.fold<List<int>>(
        <int>[],
        (all, chunk) => all..addAll(chunk),
      );
      expect(rangeResponse.statusCode, 206);
      expect(
        rangeResponse.headers.value(HttpHeaders.contentRangeHeader),
        'bytes 2-5/16',
      );
      expect(body, [2, 3, 4, 5]);
      await _waitFor(() => captured.length == 2);
      expect(captured.last.method, 'GET');
      expect(captured.last.range, 'bytes=2-5');
      expect(captured.last.auth, 'Bearer stream-token');

      // A guessed/old capability URL must not reveal the offered stream.
      final notFoundRequest = await client.getUrl(
        relayUri.replace(path: '/stream/0.mp3'),
      );
      final notFound = await notFoundRequest.close();
      await notFound.drain<void>();
      expect(notFound.statusCode, HttpStatus.notFound);
    },
  );
}
