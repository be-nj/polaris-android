import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:just_audio/just_audio.dart';
import 'package:polaris/core/authentication.dart' as authentication;
import 'package:polaris/core/cache/collection.dart';
import 'package:polaris/core/client/api/api_client.dart';
import 'package:polaris/core/connection.dart' as connection;
import 'package:polaris/core/scrobble.dart';
import 'package:shared_preferences/shared_preferences.dart';

const host = 'http://polaris.lan';

/// Plays songs in simulated time
class Player {
  final FakeAsync async;
  final List<String> playing = [];
  final List<String> listened = [];
  final List<DateTime> startTimes = [];
  String? id;
  bool isPlaying = false;
  Duration position = Duration.zero;
  Duration? duration = const Duration(seconds: 100);

  late final tracker = ListenTracker(
    readPlayhead: () => id == null
        ? null
        : Playhead(id: id!, path: 'song $id', isPlaying: isPlaying, position: position, duration: duration),
    onPlaying: playing.add,
    onListened: (path, startedAt) {
      listened.add(path);
      startTimes.add(startedAt);
    },
  );

  Player(this.async);

  void play(String newID) {
    id = newID;
    isPlaying = true;
    position = Duration.zero;
    tracker.update();
  }

  void setPlaying(bool newIsPlaying) {
    isPlaying = newIsPlaying;
    tracker.update();
  }

  void seek(int seconds) {
    position = Duration(seconds: seconds);
    tracker.update();
  }

  void wait(int seconds) {
    for (var i = 0; i < seconds; i++) {
      if (isPlaying) {
        position += const Duration(seconds: 1);
      }
      async.elapse(const Duration(seconds: 1));
    }
  }
}

void testPlayer(String description, void Function(Player player) body) {
  test(description, () => fakeAsync((async) => body(Player(async))));
}

/// A Polaris server which remembers the listens it was told about
class Server {
  int minorVersion = 6;
  int listensStatus = 200;
  final List<String> requests = [];
  final List<String> listens = [];
  final List<dynamic> nowPlaying = [];

  late final client = MockClient((request) async {
    final path = request.url.path;
    if (path.startsWith('/api/version')) {
      return http.Response('{"major": 8, "minor": $minorVersion}', 200);
    }
    if (path.startsWith('/api/auth')) {
      final username = jsonDecode(request.body)['username'];
      return http.Response('{"username": "$username", "token": "token-$username", "is_admin": false}', 200);
    }
    if (path == '/api/listens') {
      requests.add(request.headers['authorization']!);
      if (listensStatus == 200) {
        listens.addAll((jsonDecode(request.body) as List).map((dynamic l) => '${l['path']} ${l['listened_at']}'));
      }
      return http.Response('', listensStatus);
    }
    return http.Response('[]', 200);
  });
}

class Device {
  final Server server;
  final connection.Manager connectionManager;
  final authentication.Manager authenticationManager;
  final Manager manager;

  Device._(this.server, this.connectionManager, this.authenticationManager, this.manager);

  static Future<Device> start(Server server) async {
    final connectionManager = connection.Manager(httpClient: server.client);
    final authenticationManager =
        authentication.Manager(httpClient: server.client, connectionManager: connectionManager);
    final collectionCache = CollectionCache(Collection());
    final manager = Manager(
      connectionManager: connectionManager,
      authenticationManager: authenticationManager,
      collectionCache: collectionCache,
      apiClient: APIClient(
        httpClient: server.client,
        connectionManager: connectionManager,
        authenticationManager: authenticationManager,
        collectionCache: collectionCache,
      ),
      audioPlayer: AudioPlayer(),
    );
    await settle();
    return Device._(server, connectionManager, authenticationManager, manager);
  }

  static Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 20));

  Future<void> signIn(String username) async {
    if (!connectionManager.isConnected()) {
      await connectionManager.connect(host);
    }
    await settle();
    await authenticationManager.authenticate(username, 'password');
    await settle();
  }

  Future<void> listen(String path, int seconds) async {
    await manager.addListen(path, DateTime.fromMillisecondsSinceEpoch(seconds * 1000));
    await settle();
  }

  static Future<int> countUnsent() async {
    final preferences = await SharedPreferences.getInstance();
    return preferences.getStringList(unsentListensPreferenceKey)?.length ?? 0;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Tracking', () {
    testPlayer('counts songs after half their duration, once', (player) {
      player.play('a');
      player.wait(49);
      expect(player.listened, isEmpty);
      player.wait(51);
      expect(player.listened, ['song a']);
    });

    testPlayer('counts long songs after four minutes', (player) {
      player.duration = const Duration(hours: 1);
      player.play('a');
      player.wait(239);
      expect(player.listened, isEmpty);
      player.wait(1);
      expect(player.listened, ['song a']);
    });

    testPlayer('counts songs of unknown duration after four minutes', (player) {
      player.duration = null;
      player.play('a');
      player.wait(239);
      expect(player.listened, isEmpty);
      player.wait(1);
      expect(player.listened, ['song a']);
    });

    testPlayer('does not count seeking as listening', (player) {
      player.play('a');
      player.wait(10);
      player.seek(95);
      player.wait(4);
      expect(player.listened, isEmpty);
    });

    testPlayer('does not count pauses, and resumes counting after them', (player) {
      player.play('a');
      player.wait(30);
      player.setPlaying(false);
      player.wait(1000);
      expect(player.listened, isEmpty);
      player.setPlaying(true);
      player.wait(19);
      expect(player.listened, isEmpty);
      player.wait(1);
      expect(player.listened, ['song a']);
    });

    testPlayer('does not count skipped songs', (player) {
      for (final id in ['a', 'b', 'c']) {
        player.play(id);
        player.wait(20);
      }
      player.play('d');
      player.wait(60);
      expect(player.listened, ['song d']);
    });

    testPlayer('counts songs on repeat each time', (player) {
      player.play('a');
      player.wait(100);
      player.seek(0);
      player.wait(49);
      expect(player.listened, ['song a']);
      player.wait(51);
      expect(player.listened, ['song a', 'song a']);
      expect(player.startTimes[1].difference(player.startTimes[0]), const Duration(seconds: 100));
    });

    testPlayer('keeps counting when the queue is edited', (player) {
      player.play('a');
      player.wait(40);
      for (final id in ['b', 'c', 'a']) {
        player.id = id;
        player.tracker.update();
      }
      player.wait(10);
      expect(player.listened, ['song a']);
      expect(player.playing, ['song a']);
    });

    testPlayer('reports the song being played when it starts and resumes, not when skipped over', (player) {
      player.play('a');
      player.async.elapse(const Duration(milliseconds: 500));
      player.play('b');
      player.wait(5);
      expect(player.playing, ['song b']);
      player.setPlaying(false);
      player.wait(5);
      player.setPlaying(true);
      player.wait(5);
      expect(player.playing, ['song b', 'song b']);
    });
  });

  group('Reporting', () {
    late Server server;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      server = Server();
    });

    test('reports listens right away when connected', () async {
      final device = await Device.start(server);
      await device.signIn('anna');
      await device.listen('a.mp3', 1000);
      expect(server.listens, ['a.mp3 1000']);
      expect(server.requests, ['Bearer token-anna']);
      expect(await Device.countUnsent(), 0);
    });

    test('keeps listens from offline mode and reports them once back online', () async {
      final device = await Device.start(server);
      await device.signIn('anna');
      device.connectionManager.toggleOfflineMode();
      await device.listen('a.mp3', 1000);
      await device.listen('b.mp3', 1100);
      expect(server.requests, isEmpty);
      expect(await Device.countUnsent(), 2);

      device.connectionManager.toggleOfflineMode();
      await Device.settle();
      expect(server.listens, ['a.mp3 1000', 'b.mp3 1100']);
      expect(await Device.countUnsent(), 0);
    });

    test('keeps listens when the app restarts, including without a connection', () async {
      final device = await Device.start(server);
      await device.signIn('anna');
      device.manager.dispose();
      server.listensStatus = 503;

      final restarted = await Device.start(server);
      restarted.connectionManager.disconnect();
      restarted.connectionManager.startOffline();
      await restarted.listen('a.mp3', 1000);
      restarted.manager.dispose();
      expect(await Device.countUnsent(), 1);

      server.listensStatus = 200;
      await Device.start(server);
      expect(server.listens, ['a.mp3 1000']);
      expect(await Device.countUnsent(), 0);
    });

    test('keeps listens when the server fails, and sends them along with the next one', () async {
      final device = await Device.start(server);
      await device.signIn('anna');
      server.listensStatus = 502;
      await device.listen('a.mp3', 1000);
      expect(await Device.countUnsent(), 1);
      server.listensStatus = 200;
      await device.listen('b.mp3', 1100);
      expect(server.listens, ['a.mp3 1000', 'b.mp3 1100']);
    });

    test('never reports listens of one user for another', () async {
      final device = await Device.start(server);
      await device.signIn('anna');
      device.connectionManager.toggleOfflineMode();
      await device.listen('a.mp3', 1000);
      device.connectionManager.toggleOfflineMode();
      server.listensStatus = 503;
      await Device.settle();
      await device.authenticationManager.logout();

      server.listensStatus = 200;
      server.requests.clear();
      await device.signIn('ben');
      await device.listen('b.mp3', 1100);
      expect(server.listens, ['b.mp3 1100']);

      await device.authenticationManager.logout();
      await device.signIn('anna');
      expect(server.listens, ['b.mp3 1100', 'a.mp3 1000']);
    });

    test('splits many listens into several requests', () async {
      final device = await Device.start(server);
      await device.signIn('anna');
      device.connectionManager.toggleOfflineMode();
      for (var i = 0; i < 250; i++) {
        await device.manager.addListen('$i.mp3', DateTime.fromMillisecondsSinceEpoch(i * 1000));
      }
      device.connectionManager.toggleOfflineMode();
      await Device.settle();
      expect(server.requests.length, 3);
      expect(server.listens.length, 250);
      expect(server.listens.toSet().length, 250);
    });

    test('does not bother servers which do not support this', () async {
      server.minorVersion = 5;
      final device = await Device.start(server);
      await device.signIn('anna');
      await device.listen('a.mp3', 1000);
      expect(server.requests, isEmpty);
      expect(await Device.countUnsent(), 0);
    });
  });
}
