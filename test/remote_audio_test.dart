import 'dart:async';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:just_audio/just_audio.dart';
import 'package:polaris/core/authentication.dart' as authentication;
import 'package:polaris/core/cache/collection.dart';
import 'package:polaris/core/cache/media.dart';
import 'package:polaris/core/client/api/api_client.dart';
import 'package:polaris/core/connection.dart' as connection;
import 'package:polaris/core/download.dart' as download;
import 'package:polaris/core/media_item.dart';
import 'package:shared_preferences/shared_preferences.dart';

const host = 'http://polaris.lan';
const songPath = 'root/Heron/Aegeus/Labyrinth.flac';
const token = 'auth-token';
final mediaItem = makeMediaItem('id', songPath);
final song = List<int>.generate(1000, (i) => i % 251);

/// A Polaris server serving a single song
class Server {
  bool supportsRanges = true;
  bool failAudio = false;
  final List<http.BaseRequest> audioRequests = [];

  late final client = MockClient.streaming((request, body) async {
    final path = request.url.path;
    if (path.startsWith('/api/version')) {
      return http.StreamedResponse(Stream.value('{"major": 8, "minor": 4}'.codeUnits), 200);
    }
    if (!path.startsWith('/api/audio/')) {
      return http.StreamedResponse(Stream.value('[]'.codeUnits), 200);
    }
    audioRequests.add(request);
    if (failAudio) {
      return http.StreamedResponse(const Stream.empty(), 500);
    }
    final range = RegExp(r'^bytes=(\d+)-(\d*)$').firstMatch(request.headers['Range'] ?? '');
    if (range == null || !supportsRanges) {
      return http.StreamedResponse(Stream.value(song), 200, contentLength: song.length);
    }
    final start = int.parse(range[1]!);
    final end = range[2]!.isEmpty ? song.length - 1 : int.parse(range[2]!);
    final data = song.sublist(start, end + 1);
    return http.StreamedResponse(Stream.value(data), 206,
        contentLength: data.length, headers: {'content-range': 'bytes $start-$end/${song.length}'});
  });
}

class Context {
  final Server server;
  final download.Manager manager;
  final MediaCache mediaCache;
  Context(this.server, this.manager, this.mediaCache);
}

Future<Context> makeContext() async {
  SharedPreferences.setMockInitialValues({
    connection.hostPreferenceKey: host,
    authentication.authHostPreferenceKey: host,
    authentication.usernamePreferenceKey: 'alice',
  });
  FlutterSecureStorage.setMockInitialValues({authentication.tokenPreferenceKey: token});

  final server = Server();
  final connectionManager = connection.Manager(httpClient: server.client);
  final authenticationManager =
      authentication.Manager(httpClient: server.client, connectionManager: connectionManager);
  for (int i = 0; i < 200 && !authenticationManager.isAuthenticated(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(authenticationManager.isAuthenticated(), isTrue);

  final apiClient = APIClient(
    httpClient: server.client,
    collectionCache: CollectionCache(Collection()),
    connectionManager: connectionManager,
    authenticationManager: authenticationManager,
  );
  final directory = await Directory.systemTemp.createTemp('polaris-audio-test');
  addTearDown(() => directory.delete(recursive: true));
  final mediaCache = MediaCache(directory, LRU());
  addTearDown(mediaCache.dispose);
  return Context(server, download.Manager(mediaCache: mediaCache, apiClient: apiClient), mediaCache);
}

Future<List<int>> readAll(StreamAudioResponse response) async {
  final bytes = <int>[];
  await for (final chunk in response.stream) {
    bytes.addAll(chunk);
  }
  return bytes;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Streams only the part of the song the player asks for', () async {
    final ctx = await makeContext();
    final source = await ctx.manager.getAudio(host, songPath, mediaItem) as download.RemoteAudioSource;

    final response = await source.request(100, 200);
    expect(response.offset, equals(100));
    expect(response.contentLength, equals(100));
    expect(response.sourceLength, equals(song.length));
    expect(response.contentType, equals('audio/flac'));
    expect(await readAll(response), equals(song.sublist(100, 200)));

    final request = ctx.server.audioRequests.single;
    expect(request.headers['Range'], equals('bytes=100-199'));
    expect(request.headers['authorization'], equals('Bearer $token'));
    expect(request.url.query, isNot(contains(token)));

    // Up to the end of the song
    final tail = await source.request(900);
    expect(await readAll(tail), equals(song.sublist(900)));
    expect(ctx.server.audioRequests.last.headers['Range'], equals('bytes=900-'));
  });

  test('Streams songs from servers which do not support ranges', () async {
    final ctx = await makeContext();
    ctx.server.supportsRanges = false;
    final source = await ctx.manager.getAudio(host, songPath, mediaItem) as download.RemoteAudioSource;

    final response = await source.request(100, 200);
    expect(response.offset, equals(100));
    expect(response.contentLength, equals(100));
    expect(await readAll(response), equals(song.sublist(100, 200)));
  });

  test('Downloads songs for offline playback, then plays them from there', () async {
    final ctx = await makeContext();
    final source = await ctx.manager.getAudio(host, songPath, mediaItem) as download.RemoteAudioSource;

    // Concurrent downloads of the same song are only made once
    await Future.wait([ctx.manager.downloadAudio(host, songPath), ctx.manager.downloadAudio(host, songPath)]);
    expect(ctx.server.audioRequests.length, equals(1));
    final file = ctx.mediaCache.getAudioLocation(host, songPath);
    expect(await file.readAsBytes(), equals(song));
    expect(await File('${file.path}.part').exists(), isFalse);

    // Played from the cache, even by sources created before the download
    final response = await source.request(10, 20);
    expect(await readAll(response), equals(song.sublist(10, 20)));
    expect(ctx.server.audioRequests.length, equals(1));
    expect(await ctx.manager.getAudio(host, songPath, mediaItem), isA<UriAudioSource>());
  });

  test('Failed downloads leave nothing behind', () async {
    final ctx = await makeContext();
    ctx.server.failAudio = true;
    await expectLater(ctx.manager.downloadAudio(host, songPath), throwsA(anything));
    final file = ctx.mediaCache.getAudioLocation(host, songPath);
    expect(await file.exists(), isFalse);
    expect(await File('${file.path}.part').exists(), isFalse);
    expect(await ctx.mediaCache.hasAudio(host, songPath), isFalse);
  });

  test('Parses content ranges', () {
    final range = download.parseContentRange('bytes 0-1023/4096')!;
    expect([range.start, range.end, range.total], equals([0, 1023, 4096]));
    expect(download.parseContentRange('bytes 5-9/*')!.total, isNull);
    expect(download.parseContentRange(null), isNull);
    expect(download.parseContentRange('items 0-1/2'), isNull);
  });

  test('Skips and takes bytes across chunks', () async {
    final stream = Stream.fromIterable([
      [0, 1, 2],
      [3, 4, 5, 6],
      [7, 8, 9],
    ]);
    final bytes = await download.skipAndTake(stream, 2, 6).expand((c) => c).toList();
    expect(bytes, equals([2, 3, 4, 5, 6, 7]));
  });
}
