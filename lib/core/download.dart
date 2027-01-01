import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:developer' as developer;
import 'package:audio_service/audio_service.dart';
import 'package:http/http.dart' as http;
import 'package:just_audio/just_audio.dart';
import 'package:path/path.dart' as p;
import 'package:polaris/core/cache/media.dart';
import 'package:polaris/core/client/api/api_client.dart';

class _ImageJob {
  Future<Uint8List> imageData;
  _ImageJob(this.imageData);
}

class Manager {
  final MediaCacheInterface mediaCache;
  final APIClient apiClient;

  final Map<(String, ArtworkSize), _ImageJob> _imageJobs = {};
  final Map<String, Future<void>> _audioDownloads = {};

  Manager({
    required this.mediaCache,
    required this.apiClient,
  });

  Future<Uint8List?> getImage(String host, String path, ArtworkSize size) async {
    final cacheHit = await mediaCache.getImage(host, path, size);
    if (cacheHit != null) {
      return cacheHit.readAsBytes();
    }

    final _ImageJob? existingJob = _imageJobs[(path, size)];
    if (existingJob != null) {
      return existingJob.imageData;
    }

    developer.log('Downloading ${size.name} image: $path');
    final imageData = apiClient.getImage(path, size).then((r) => http.Response.fromStream(r)).then((r) async {
      await mediaCache.putImage(host, path, size, r.bodyBytes);
      return r.bodyBytes;
    });

    final job = _ImageJob(imageData);
    _imageJobs[(path, size)] = job;
    // Whoever asked for the image deals with a failed download, not this bookkeeping
    job.imageData.whenComplete(() => _imageJobs.remove((path, size))).ignore();

    return job.imageData;
  }

  /// Audio source for playing a song. Songs in the cache are played from there, others are
  /// streamed from the server (see [RemoteAudioSource]).
  Future<AudioSource?> getAudio(String host, String path, MediaItem mediaItem) async {
    final File? cacheHit = await mediaCache.getAudio(host, path);
    if (cacheHit != null) {
      return AudioSource.uri(cacheHit.uri, tag: mediaItem);
    }
    return RemoteAudioSource(host: host, path: path, manager: this, tag: mediaItem);
  }

  /// Downloads a song into the cache, so that it can be played offline (eg. songs coming up
  /// next in the playlist, or pinned songs).
  Future<void> downloadAudio(String host, String path) {
    final key = '$host::$path';
    return _audioDownloads[key] ??= _downloadAudio(host, path).whenComplete(() {
      // Not `=> remove(key)`: that would return this very download, which would then wait for itself
      _audioDownloads.remove(key);
    });
  }

  Future<void> _downloadAudio(String host, String path) async {
    if (await mediaCache.hasAudio(host, path)) {
      return;
    }
    final target = mediaCache.getAudioLocation(host, path);
    // Written next to its final location then moved, so that a partially downloaded song is
    // never mistaken for a complete one.
    final partFile = File('${target.path}.part');
    developer.log('Downloading audio: $path');
    try {
      final request = http.Request('GET', apiClient.getAudioURI(path))..headers.addAll(apiClient.getAuthHeaders());
      final response = await apiClient.httpClient.send(request);
      if (response.statusCode != 200) {
        throw HttpException('Unexpected status ${response.statusCode}');
      }
      final sink = partFile.openWrite();
      try {
        await sink.addStream(response.stream);
        await sink.flush();
      } finally {
        await sink.close();
      }
      await partFile.rename(target.path);
      await mediaCache.putAudio(host, path, target);
      developer.log('Downloaded audio: $path');
    } catch (e) {
      developer.log('Error while downloading audio: $path', error: e);
      if (await partFile.exists()) {
        await partFile.delete();
      }
      rethrow;
    }
  }
}

/// Streams a song from the server, fetching exactly the parts the player asks for. Seeking
/// only requests the part of the song which is needed, instead of waiting for the song to be
/// downloaded up to that point.
///
/// Once the song is in the cache (eg. because it was downloaded ahead of time), it is read
/// from there instead, so that it keeps playing without network access.
class RemoteAudioSource extends StreamAudioSource {
  final String host;
  final String path;
  final Manager manager;

  RemoteAudioSource({required this.host, required this.path, required this.manager, dynamic tag}) : super(tag: tag);

  @override
  Future<StreamAudioResponse> request([int? start, int? end]) async {
    final cacheFile = manager.mediaCache.getAudioLocation(host, path);
    if (await cacheFile.exists()) {
      return _readFile(cacheFile, start, end);
    }
    return _fetch(start, end);
  }

  Future<StreamAudioResponse> _readFile(File file, int? start, int? end) async {
    final length = await file.length();
    final from = start ?? 0;
    final to = end ?? length;
    return StreamAudioResponse(
      sourceLength: length,
      contentLength: to - from,
      offset: from,
      stream: file.openRead(from, to),
      contentType: contentTypeOf(path),
    );
  }

  Future<StreamAudioResponse> _fetch(int? start, int? end) async {
    final apiClient = manager.apiClient;
    final request = http.Request('GET', apiClient.getAudioURI(path))..headers.addAll(apiClient.getAuthHeaders());
    if (start != null || end != null) {
      // Ranges of `request` exclude their end, those of HTTP include it
      request.headers[HttpHeaders.rangeHeader] = 'bytes=${start ?? 0}-${end != null ? end - 1 : ''}';
    }
    final response = await apiClient.httpClient.send(request);

    switch (response.statusCode) {
      case 206:
        final range = parseContentRange(response.headers[HttpHeaders.contentRangeHeader.toLowerCase()]);
        if (range == null) {
          throw const HttpException('Missing or invalid Content-Range header');
        }
        return StreamAudioResponse(
          sourceLength: range.total,
          contentLength: range.end - range.start + 1,
          offset: range.start,
          stream: response.stream,
          contentType: contentTypeOf(path),
        );
      case 200:
        // The server ignored the requested range and sends the whole song
        final length = response.contentLength;
        final from = start ?? 0;
        return StreamAudioResponse(
          sourceLength: length,
          contentLength: length == null ? null : (end ?? length) - from,
          offset: from,
          stream: skipAndTake(response.stream, from, end == null ? null : end - from),
          contentType: contentTypeOf(path),
          rangeRequestsSupported: false,
        );
      default:
        await response.stream.drain<void>();
        throw HttpException('Unexpected status ${response.statusCode} while streaming $path');
    }
  }
}

class ContentRange {
  final int start;
  final int end;
  final int? total;
  ContentRange(this.start, this.end, this.total);
}

/// Parses a `Content-Range` header such as `bytes 0-1023/4096`
ContentRange? parseContentRange(String? header) {
  final match = RegExp(r'^bytes (\d+)-(\d+)/(\d+|\*)$').firstMatch(header?.trim() ?? '');
  if (match == null) {
    return null;
  }
  return ContentRange(int.parse(match[1]!), int.parse(match[2]!), int.tryParse(match[3]!));
}

/// Skips the first `skip` bytes of a stream, and stops after `take` bytes when specified.
Stream<List<int>> skipAndTake(Stream<List<int>> stream, int skip, int? take) async* {
  int toSkip = skip;
  int? remaining = take;
  await for (final chunk in stream) {
    var data = chunk;
    if (toSkip > 0) {
      if (data.length <= toSkip) {
        toSkip -= data.length;
        continue;
      }
      data = data.sublist(toSkip);
      toSkip = 0;
    }
    if (remaining != null) {
      if (data.length >= remaining) {
        yield data.sublist(0, remaining);
        return;
      }
      remaining -= data.length;
    }
    yield data;
  }
}

/// MIME type of a song, from its file extension. Helps the player pick the right decoder.
String contentTypeOf(String path) {
  return switch (p.extension(path).toLowerCase()) {
    '.flac' => 'audio/flac',
    '.mp3' => 'audio/mpeg',
    '.ogg' || '.oga' || '.opus' => 'audio/ogg',
    '.m4a' || '.m4b' || '.mp4' || '.aac' => 'audio/mp4',
    '.wav' => 'audio/wav',
    '.aif' || '.aiff' => 'audio/aiff',
    '.ape' => 'audio/ape',
    '.mpc' => 'audio/musepack',
    _ => 'application/octet-stream',
  };
}
