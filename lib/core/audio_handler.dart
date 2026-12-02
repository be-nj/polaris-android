import 'package:audio_service/audio_service.dart';
import 'package:just_audio/just_audio.dart';
import 'package:polaris/core/cache/collection.dart';
import 'package:polaris/core/cache/media.dart';
import 'package:polaris/core/client/api/v8_dto.dart' as dto;
import 'package:polaris/core/client/app_client.dart';
import 'package:polaris/core/connection.dart' as connection;
import 'package:polaris/core/media_browser.dart';
import 'package:polaris/core/media_item.dart';
import 'package:polaris/core/playlist.dart';
import 'package:rxdart/rxdart.dart';

Future<PolarisAudioHandler> initAudioService({
  required connection.Manager connectionManager,
  required CollectionCache collectionCache,
  required AppClient appClient,
}) async {
  return await AudioService.init(
    builder: () => PolarisAudioHandler(
      connectionManager: connectionManager,
      collectionCache: collectionCache,
      appClient: appClient,
    ),
    config: const AudioServiceConfig(
      androidNotificationIcon: "drawable/notification_icon",
      androidNotificationChannelName: 'Polaris Audio Playback',
      androidNotificationOngoing: true,
      androidBrowsableRootExtras: mediaBrowserRootExtras,
    ),
  );
}

class PolarisAudioHandler extends BaseAudioHandler with SeekHandler {
  final connection.Manager connectionManager;
  final CollectionCache collectionCache;
  final AppClient appClient;

  final audioPlayer = AudioPlayer();
  late final MediaBrowser _mediaBrowser = MediaBrowser(
    connectionManager: connectionManager,
    collectionCache: collectionCache,
    appClient: appClient,
    resolveArtwork: ArtworkURIs(connectionManager: connectionManager, appClient: appClient).resolve,
  );
  Playlist? _playlist;
  final BehaviorSubject<Map<String, dynamic>> _rootChildrenChanges = BehaviorSubject.seeded(<String, dynamic>{});
  final BehaviorSubject<dto.Song?> _currentSong = BehaviorSubject.seeded(null);
  Stream<dto.Song?> get currentSong => _currentSong.stream;

  PolarisAudioHandler({
    required this.collectionCache,
    required this.connectionManager,
    required this.appClient,
  }) {
    _forwardPlaybackState();
    _forwardSongMetadata();
    // What can be browsed depends on being connected to a server. Media browsers may ask
    // for content before the connection is established, and need to be told to ask again.
    connectionManager.addListener(() => _rootChildrenChanges.add(<String, dynamic>{}));
  }

  /// Sets the playlist to use for playback requests that come from outside of
  /// the app (eg. Android Auto).
  void setPlaylist(Playlist playlist) {
    _playlist = playlist;
  }

  void _forwardSongMetadata() {
    audioPlayer.sequenceStateStream.listen((sequenceState) async {
      final host = connectionManager.url;
      final currentMediaItem = sequenceState?.currentSource?.tag as MediaItem?;
      if (currentMediaItem == null || host == null) {
        _currentSong.value = null;
        mediaItem.add(null);
        return;
      }

      final path = currentMediaItem.getSongPath();
      final song = collectionCache.getSong(host, path);
      _currentSong.value = song;
      if (song == null) {
        mediaItem.add(currentMediaItem);
        return;
      }

      final String? artwork = song.artwork;
      Uri? artworkUri;
      if (artwork != null) {
        artworkUri = await appClient.getImageURI(artwork, ArtworkSize.small);
      }
      mediaItem.add(song.toMediaItem(currentMediaItem.id, artworkUri));
    });
  }

  void _forwardPlaybackState() {
    audioPlayer.playbackEventStream.listen((PlaybackEvent event) {
      final playing = audioPlayer.playing;
      playbackState.add(playbackState.value.copyWith(
        controls: [
          MediaControl.skipToPrevious,
          if (playing) MediaControl.pause else MediaControl.play,
          MediaControl.stop,
          MediaControl.skipToNext,
        ],
        androidCompactActionIndices: const [1, 3],
        systemActions: {
          MediaAction.pause,
          MediaAction.play,
          MediaAction.playPause,
          MediaAction.seek,
          MediaAction.seekBackward,
          MediaAction.seekForward,
        },
        processingState: switch (audioPlayer.processingState) {
          ProcessingState.idle => AudioProcessingState.idle,
          ProcessingState.loading => AudioProcessingState.loading,
          ProcessingState.buffering => AudioProcessingState.buffering,
          ProcessingState.ready => AudioProcessingState.ready,
          ProcessingState.completed => AudioProcessingState.completed,
        },
        playing: playing,
        updatePosition: audioPlayer.position,
        bufferedPosition: audioPlayer.bufferedPosition,
        speed: audioPlayer.speed,
        queueIndex: event.currentIndex,
      ));
    });
  }

  @override
  Future<void> play() => audioPlayer.play();

  @override
  Future<void> pause() => audioPlayer.pause();

  @override
  Future<void> stop() async {
    audioPlayer.stop();
    super.stop();
  }

  @override
  Future<void> seek(Duration position) => audioPlayer.seek(position);

  @override
  Future<void> skipToQueueItem(int index) => audioPlayer.seek(Duration.zero, index: index);

  Future<void> resume(int index, Duration position) => audioPlayer.seek(position, index: index);

  @override
  Future<void> skipToNext() => audioPlayer.seekToNext();

  @override
  Future<List<MediaItem>> getChildren(String parentMediaId, [Map<String, dynamic>? options]) {
    return _mediaBrowser.getChildren(parentMediaId);
  }

  @override
  ValueStream<Map<String, dynamic>> subscribeToChildren(String parentMediaId) {
    if (parentMediaId == AudioService.browsableRootId) {
      return _rootChildrenChanges;
    }
    return super.subscribeToChildren(parentMediaId);
  }

  @override
  Future<List<MediaItem>> search(String query, [Map<String, dynamic>? extras]) {
    return _mediaBrowser.search(query);
  }

  @override
  Future<void> playFromMediaId(String mediaId, [Map<String, dynamic>? extras]) async {
    await _startPlayback(await _mediaBrowser.getPlayback(mediaId));
  }

  @override
  Future<void> playFromSearch(String query, [Map<String, dynamic>? extras]) async {
    // Voice commands that do not name anything to play (eg. "play music") come with an empty query
    if (query.trim().isEmpty) {
      audioPlayer.play();
      return;
    }
    await _startPlayback(await _mediaBrowser.getSearchPlayback(query));
  }

  Future<void> _startPlayback(MediaBrowserPlayback? playback) async {
    final Playlist? playlist = _playlist;
    if (playback == null || playlist == null) {
      return;
    }
    await playlist.playNow(playback.songs, startIndex: playback.index);
  }

  @override
  Future<void> skipToPrevious() => audioPlayer.seekToPrevious();
}

/// Content provider authority of ArtworkProvider.kt, which serves cached artwork to media browsing clients.
const artworkProviderAuthority = 'agersant.polaris.artwork';

/// Hands out content:// URIs for artwork, and downloads the artwork into the media cache so that
/// ArtworkProvider can serve it. Artwork is never handed out as a server URL: these require a session.
class ArtworkURIs {
  static const int maxConcurrentDownloads = 4;

  final connection.Manager connectionManager;
  final AppClient appClient;

  final List<String> _queue = [];
  final Set<String> _queued = {};
  int _downloading = 0;

  ArtworkURIs({required this.connectionManager, required this.appClient});

  Uri? resolve(String artwork) {
    final host = connectionManager.url;
    if (host == null) {
      return null;
    }
    final file = appClient.mediaCache.getImageLocation(host, artwork, ArtworkSize.small);
    if (!file.existsSync()) {
      if (!connectionManager.isConnected()) {
        return null;
      }
      _enqueue(artwork);
    }
    final segments = file.uri.pathSegments;
    return Uri(
      scheme: 'content',
      host: artworkProviderAuthority,
      pathSegments: segments.sublist(segments.length - 2),
    );
  }

  void _enqueue(String artwork) {
    if (_queued.add(artwork)) {
      _queue.add(artwork);
      _pump();
    }
  }

  void _pump() {
    while (_downloading < maxConcurrentDownloads && _queue.isNotEmpty) {
      final artwork = _queue.removeAt(0);
      _downloading++;
      appClient.getImage(artwork, ArtworkSize.small).whenComplete(() {
        _downloading--;
        _queued.remove(artwork);
        _pump();
      });
    }
  }
}

