import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:math';

import 'package:audio_service/audio_service.dart';
import 'package:clock/clock.dart';
import 'package:just_audio/just_audio.dart';
import 'package:polaris/core/authentication.dart' as authentication;
import 'package:polaris/core/cache/collection.dart';
import 'package:polaris/core/client/api/api_client.dart';
import 'package:polaris/core/client/api/v8_dto.dart' as dto;
import 'package:polaris/core/connection.dart' as connection;
import 'package:polaris/core/media_item.dart';
import 'package:rxdart/rxdart.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Songs count once they have played for half their duration or this long, whichever comes
/// first. This is the convention among services which keep track of listens.
const Duration maxRequiredListening = Duration(minutes: 4);

/// Leaves time to skip through songs without reporting each of them.
const Duration nowPlayingDelay = Duration(seconds: 1);

const String unsentListensPreferenceKey = 'polaris_unsent_listens';
const int maxUnsentListens = 5000;
const int _maxListensPerRequest = 100;
const Duration _requestTimeout = Duration(seconds: 30);

/// What the audio player is doing at some point in time.
class Playhead {
  /// Identifies an entry of the queue, which may contain the same song several times
  final String id;
  final String path;
  final bool isPlaying;
  final Duration position;
  final Duration? duration;

  Playhead({
    required this.id,
    required this.path,
    required this.isPlaying,
    required this.position,
    required this.duration,
  });
}

class _Playback {
  final String id;
  final String path;
  final DateTime startedAt = clock.now();
  final Stopwatch heard = clock.stopwatch();
  Duration lastPosition = Duration.zero;
  bool isReportedAsPlaying = false;
  bool isCounted = false;

  _Playback(this.id, this.path);
}

/// Measures for how long songs are heard, as opposed to how far into the song playback is,
/// which also changes when seeking.
class ListenTracker {
  static const Duration _songStart = Duration(seconds: 1);

  final Playhead? Function() readPlayhead;
  final void Function(String path) onPlaying;
  final void Function(String path, DateTime startedAt) onListened;

  _Playback? _current;
  _Playback? _previous;
  Timer? _countTimer;
  Timer? _playingTimer;

  ListenTracker({required this.readPlayhead, required this.onPlaying, required this.onListened});

  /// To be called whenever the state of the audio player changes.
  void update() {
    final playhead = readPlayhead();
    _countTimer?.cancel();

    if (playhead == null || !playhead.isPlaying) {
      _current?.heard.stop();
      _playingTimer?.cancel();
      _playingTimer = null;
      return;
    }

    final playback = _selectPlayback(playhead);
    if (!playback.heard.isRunning) {
      playback.heard.start();
      _playingTimer?.cancel();
      _playingTimer = Timer(nowPlayingDelay, () {
        playback.isReportedAsPlaying = true;
        onPlaying(playback.path);
      });
    }
    playback.lastPosition = playhead.position;

    if (playback.isCounted) {
      return;
    }
    final remaining = _getRequiredListening(playhead.duration) - playback.heard.elapsed;
    if (remaining > Duration.zero) {
      _countTimer = Timer(remaining, update);
    } else {
      playback.isCounted = true;
      onListened(playback.path, playback.startedAt);
    }
  }

  _Playback _selectPlayback(Playhead playhead) {
    final current = _current;
    if (current != null && current.id == playhead.id) {
      final hasRestarted = playhead.position < _songStart && playhead.position < current.lastPosition;
      if (!current.isCounted || !hasRestarted) {
        return current;
      }
      // Going back to the start of a song which already counted, for instance because it is
      // on repeat, is listening to it again
      current.heard.stop();
      return _current = _Playback(playhead.id, playhead.path);
    }

    current?.heard.stop();
    final previous = _previous;
    final isBrief = current == null || current.heard.elapsed < nowPlayingDelay;
    if (previous != null && previous.id == playhead.id && isBrief) {
      // While the queue is being edited, the player may point at a neighboring song for a moment
      _previous = null;
      _playingTimer?.cancel();
      if (previous.isReportedAsPlaying) {
        previous.heard.start();
      }
      return _current = previous;
    }
    if (!isBrief || previous == null) {
      _previous = current;
    }
    return _current = _Playback(playhead.id, playhead.path);
  }

  Duration _getRequiredListening(Duration? duration) {
    if (duration == null || duration <= Duration.zero || duration ~/ 2 > maxRequiredListening) {
      return maxRequiredListening;
    }
    return duration ~/ 2;
  }

  void dispose() {
    _countTimer?.cancel();
    _playingTimer?.cancel();
  }
}

/// A listen the server has not been told about yet.
class UnsentListen {
  final String host;
  final String username;
  final dto.Listen listen;

  UnsentListen({required this.host, required this.username, required this.listen});

  factory UnsentListen.fromJson(Map<String, dynamic> json) {
    return UnsentListen(
      host: json['host'],
      username: json['username'],
      listen: dto.Listen.fromJson(json['listen']),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'host': host,
        'username': username,
        'listen': listen.toJson(),
      };
}

/// Tells the server which song is playing, and which ones were listened to. The server passes
/// this on for users who have asked for it, and otherwise ignores it.
///
/// Listens are stored on the device until the server has them, as songs can be played offline.
class Manager {
  final connection.Manager connectionManager;
  final authentication.Manager authenticationManager;
  final CollectionCache collectionCache;
  final APIClient apiClient;
  final AudioPlayer audioPlayer;

  late final ListenTracker _tracker;
  late final StreamSubscription<dynamic> _playerSubscription;
  bool _isSending = false;

  Manager({
    required this.connectionManager,
    required this.authenticationManager,
    required this.collectionCache,
    required this.apiClient,
    required this.audioPlayer,
  }) {
    _tracker = ListenTracker(
      readPlayhead: _readPlayhead,
      onPlaying: _reportPlaying,
      onListened: addListen,
    );
    _playerSubscription = Rx.merge<dynamic>([
      audioPlayer.playbackEventStream,
      audioPlayer.playingStream,
      audioPlayer.sequenceStateStream,
      audioPlayer.durationStream,
    ]).listen((dynamic _) => _tracker.update(), onError: (Object _) => _tracker.update());
    connectionManager.addListener(sendListens);
    authenticationManager.addListener(sendListens);
  }

  void dispose() {
    _playerSubscription.cancel();
    _tracker.dispose();
    connectionManager.removeListener(sendListens);
    authenticationManager.removeListener(sendListens);
  }

  Playhead? _readPlayhead() {
    final mediaItem = audioPlayer.sequenceState?.currentSource?.tag as MediaItem?;
    if (mediaItem == null) {
      return null;
    }
    final path = mediaItem.getSongPath();
    final host = connectionManager.url;
    final seconds = host == null ? null : collectionCache.getSong(host, path)?.duration;
    return Playhead(
      id: mediaItem.id,
      path: path,
      isPlaying: audioPlayer.playing && audioPlayer.processingState == ProcessingState.ready,
      position: audioPlayer.position,
      duration: seconds != null ? Duration(seconds: seconds) : audioPlayer.duration,
    );
  }

  bool _canSend() {
    return connectionManager.isConnected() && authenticationManager.isAuthenticated() && _isSupported();
  }

  bool _isSupported() {
    return connectionManager.apiVersion == 8 && (connectionManager.apiMinorVersion ?? 0) >= 6;
  }

  Future<void> _reportPlaying(String path) async {
    // Another opportunity to send what could not be sent earlier
    sendListens();
    if (!_canSend()) {
      return;
    }
    try {
      await apiClient.putNowPlaying(path, audioPlayer.position).timeout(_requestTimeout);
    } catch (e) {
      developer.log('Could not report the song being played', error: e);
    }
  }

  Future<void> addListen(String path, DateTime startedAt) async {
    final preferences = await SharedPreferences.getInstance();
    final host = _getHost();
    final username = _getUsername(preferences);
    if (host == null || username == null) {
      return;
    }
    if (connectionManager.isConnected() && !_isSupported()) {
      return;
    }
    final unsentListen = UnsentListen(
      host: host,
      username: username,
      listen: dto.Listen(path: path, listenedAt: startedAt.millisecondsSinceEpoch ~/ 1000),
    );
    final entries = [..._readEntries(preferences), jsonEncode(unsentListen)];
    await preferences.setStringList(
      unsentListensPreferenceKey,
      entries.sublist(max(0, entries.length - maxUnsentListens)),
    );
    await sendListens();
  }

  Future<void> sendListens() async {
    if (_isSending || !_canSend()) {
      return;
    }
    _isSending = true;
    try {
      final preferences = await SharedPreferences.getInstance();
      // Users may sign out or change servers between requests
      while (_canSend()) {
        final batch = _getBatch(preferences);
        if (batch.isEmpty) {
          return;
        }
        await apiClient.postListens(batch.values.toList()).timeout(_requestTimeout);
        // More may have been added in the meantime
        final entries = _readEntries(preferences).where((entry) => !batch.containsKey(entry)).toList();
        await preferences.setStringList(unsentListensPreferenceKey, entries);
      }
    } catch (e) {
      developer.log('Could not report listens, trying again later', error: e);
    } finally {
      _isSending = false;
    }
  }

  /// Oldest listens of the current user on the current server, by how they are stored
  Map<String, dto.Listen> _getBatch(SharedPreferences preferences) {
    final host = _getHost();
    final username = _getUsername(preferences);
    final batch = <String, dto.Listen>{};
    for (final entry in _readEntries(preferences)) {
      if (batch.length >= _maxListensPerRequest) {
        break;
      }
      final unsentListen = UnsentListen.fromJson(jsonDecode(entry));
      if (unsentListen.host == host && unsentListen.username == username) {
        batch[entry] = unsentListen.listen;
      }
    }
    return batch;
  }

  List<String> _readEntries(SharedPreferences preferences) {
    return preferences.getStringList(unsentListensPreferenceKey) ?? [];
  }

  String? _getHost() => _removeScheme(connectionManager.url);

  /// The authentication manager only knows who the user is after reaching the server
  String? _getUsername(SharedPreferences preferences) {
    if (_removeScheme(preferences.getString(authentication.authHostPreferenceKey)) != _getHost()) {
      return null;
    }
    return preferences.getString(authentication.usernamePreferenceKey);
  }

  /// The connection to a server may move from HTTP to HTTPS
  String? _removeScheme(String? url) => url?.replaceFirst(RegExp(r'^https?://', caseSensitive: false), '');
}
