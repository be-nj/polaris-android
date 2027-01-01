import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:polaris/core/authentication.dart' as authentication;
import 'package:polaris/core/cache/collection.dart';
import 'package:polaris/core/cache/media.dart';
import 'package:polaris/core/client/api/api_client.dart';
import 'package:polaris/core/client/base_http.dart';
import 'package:polaris/core/client/api/v8_dto.dart' as dto;
import 'package:polaris/core/connection.dart' as connection;

const apiVersionEndpoint = '/api/version/';
const albumRequestsEndpoint = '/api/album_requests';
const artistsEndpoint = '/api/artists/';
const audioEndpoint = '/api/audio/';
const browseEndpoint = '/api/browse/';
const flattenEndpoint = '/api/flatten/';
const genresEndpoint = '/api/genres/';
const listensEndpoint = '/api/listens';
const loginEndpoint = '/api/auth/';
const nowPlayingEndpoint = '/api/now_playing';
const playlistsEndpoint = '/api/playlists/';
const songsEndpoint = '/api/songs/';

String albumEndpoint(String name, List<String> mainArtists) =>
    '/api/album/${Uri.encodeComponent(name)}/by/${Uri.encodeComponent(mainArtists.join('\u000c'))}';
String artistEndpoint(String name) => '/api/artist/${Uri.encodeComponent(name)}';
String albumRequestEndpoint(String id) => '$albumRequestsEndpoint/${Uri.encodeComponent(id)}';
String catalogAlbumEndpoint(String id) => '/api/catalog/album/${Uri.encodeComponent(id)}';
String catalogSearchEndpoint(String query) => '/api/catalog/search?query=${Uri.encodeQueryComponent(query)}';
String genreEndpoint(String name) => '/api/genre/${Uri.encodeComponent(name)}';
String genreAlbumsEndpoint(String name) => '/api/genre/${Uri.encodeComponent(name)}/albums';
String genreArtistsEndpoint(String name) => '/api/genre/${Uri.encodeComponent(name)}/artists';
String genreSongsEndpoint(String name) => '/api/genre/${Uri.encodeComponent(name)}/songs';
String playlistEndpoint(String name) => '/api/playlist/${Uri.encodeComponent(name)}';
String randomEndpoint({required int seed, required int offset}) => '/api/albums/random?seed=$seed&offset=$offset';
String recentEndpoint({required int offset}) => '/api/albums/recent?offset=$offset';
String searchEndpoint(String query) => '/api/search/${Uri.encodeComponent(query)}';
String artistThumbnailEndpoint(String name, dto.ThumbnailSize size) =>
    '/api/artist/${Uri.encodeComponent(name)}/thumbnail?size=${size.name}&pad=false';

// Images are downloaded and cached by their path in the collection. Pictures of artists
// which the server looks up online have no such path, so they go by this prefix followed
// by the name of the artist.
const artistImagePathPrefix = 'artist-image:';
String artistImagePath(String artistName) => '$artistImagePathPrefix$artistName';

// Likewise for covers of albums which are not in the collection
const catalogCoverPathPrefix = 'catalog-cover:';
String catalogCoverPath(String albumId) => '$catalogCoverPathPrefix$albumId';

String thumbnailEndpoint(String path, dto.ThumbnailSize size) {
  if (path.startsWith(artistImagePathPrefix)) {
    return artistThumbnailEndpoint(path.substring(artistImagePathPrefix.length), size);
  }
  if (path.startsWith(catalogCoverPathPrefix)) {
    return '${catalogAlbumEndpoint(path.substring(catalogCoverPathPrefix.length))}/cover';
  }
  return '/api/thumbnail/${Uri.encodeComponent(path)}?size=${size.name}&pad=false';
}

class V8Client extends BaseHttpClient implements APIClientInterface {
  final authentication.Manager authenticationManager;
  final CollectionCache collectionCache;

  V8Client({
    required http.Client httpClient,
    required connection.Manager connectionManager,
    required this.collectionCache,
    required this.authenticationManager,
  }) : super(httpClient: httpClient, connectionManager: connectionManager);

  Future<List<dto.BrowserEntry>> browse(String path) async {
    final url = makeURL(browseEndpoint + Uri.encodeComponent(path));
    final responseBody = await completeRequest(Method.get, url, authenticationToken: authenticationManager.token);
    try {
      return (json.decode(utf8.decode(responseBody)) as List).map((dynamic c) => dto.BrowserEntry.fromJson(c)).toList();
    } catch (e) {
      throw APIError.responseParseError;
    }
  }

  @override
  Future<dto.SongList> flatten(String path) async {
    final url = makeURL(flattenEndpoint + Uri.encodeComponent(path));
    final responseBody = await completeRequest(Method.get, url, authenticationToken: authenticationManager.token);
    try {
      return dto.SongList.fromJson(json.decode(utf8.decode(responseBody)));
    } catch (e) {
      throw APIError.responseParseError;
    }
  }

  Future<dto.SongBatch> getSongs(List<String> paths) async {
    final url = makeURL(songsEndpoint);
    final payload = dto.SongBatchRequest(paths: paths).toJson();
    final responseBody =
        await completeRequest(Method.post, url, authenticationToken: authenticationManager.token, body: payload);
    try {
      return dto.SongBatch.fromJson(json.decode(utf8.decode(responseBody)));
    } catch (e) {
      throw APIError.responseParseError;
    }
  }

  @override
  Future<dto.Album> getAlbum(String name, List<String> mainArtists) async {
    final host = _getHost();
    final url = makeURL(albumEndpoint(name, mainArtists));
    final responseBody = await completeRequest(Method.get, url, authenticationToken: authenticationManager.token);
    try {
      final album = dto.Album.fromJson(json.decode(utf8.decode(responseBody)));
      collectionCache.putSongs(host, album.songs);
      return album;
    } catch (e) {
      throw APIError.responseParseError;
    }
  }

  @override
  Future<List<dto.AlbumHeader>> random({required int seed, required int offset}) async {
    final url = makeURL(randomEndpoint(seed: seed, offset: offset));
    final responseBody = await completeRequest(Method.get, url, authenticationToken: authenticationManager.token);
    try {
      return (json.decode(utf8.decode(responseBody)) as List).map((dynamic d) => dto.AlbumHeader.fromJson(d)).toList();
    } catch (e) {
      throw APIError.responseParseError;
    }
  }

  @override
  Future<List<dto.AlbumHeader>> recent({required int offset}) async {
    final url = makeURL(recentEndpoint(offset: offset));
    final responseBody = await completeRequest(Method.get, url, authenticationToken: authenticationManager.token);
    try {
      return (json.decode(utf8.decode(responseBody)) as List).map((dynamic d) => dto.AlbumHeader.fromJson(d)).toList();
    } catch (e) {
      throw APIError.responseParseError;
    }
  }

  @override
  Future<List<dto.ArtistHeader>> getArtists() async {
    final url = makeURL(artistsEndpoint);
    final responseBody = await completeRequest(Method.get, url, authenticationToken: authenticationManager.token);
    try {
      return (json.decode(utf8.decode(responseBody)) as List).map((dynamic d) => dto.ArtistHeader.fromJson(d)).toList();
    } catch (e) {
      throw APIError.responseParseError;
    }
  }

  @override
  Future<dto.Artist> getArtist(String name) async {
    final url = makeURL(artistEndpoint(name));
    final responseBody = await completeRequest(Method.get, url, authenticationToken: authenticationManager.token);
    try {
      return dto.Artist.fromJson(json.decode(utf8.decode(responseBody)));
    } catch (e) {
      throw APIError.responseParseError;
    }
  }

  @override
  Future<List<dto.GenreHeader>> getGenres() async {
    final url = makeURL(genresEndpoint);
    final responseBody = await completeRequest(Method.get, url, authenticationToken: authenticationManager.token);
    try {
      return (json.decode(utf8.decode(responseBody)) as List).map((dynamic d) => dto.GenreHeader.fromJson(d)).toList();
    } catch (e) {
      throw APIError.responseParseError;
    }
  }

  @override
  Future<dto.Genre> getGenre(String name) async {
    final url = makeURL(genreEndpoint(name));
    final responseBody = await completeRequest(Method.get, url, authenticationToken: authenticationManager.token);
    try {
      return dto.Genre.fromJson(json.decode(utf8.decode(responseBody)));
    } catch (e) {
      throw APIError.responseParseError;
    }
  }

  @override
  Future<List<dto.AlbumHeader>> getGenreAlbums(String name) async {
    final url = makeURL(genreAlbumsEndpoint(name));
    final responseBody = await completeRequest(Method.get, url, authenticationToken: authenticationManager.token);
    try {
      return (json.decode(utf8.decode(responseBody)) as List).map((dynamic d) => dto.AlbumHeader.fromJson(d)).toList();
    } catch (e) {
      throw APIError.responseParseError;
    }
  }

  @override
  Future<List<dto.ArtistHeader>> getGenreArtists(String name) async {
    final url = makeURL(genreArtistsEndpoint(name));
    final responseBody = await completeRequest(Method.get, url, authenticationToken: authenticationManager.token);
    try {
      return (json.decode(utf8.decode(responseBody)) as List).map((dynamic d) => dto.ArtistHeader.fromJson(d)).toList();
    } catch (e) {
      throw APIError.responseParseError;
    }
  }

  @override
  Future<dto.SongList> getGenreSongs(String name) async {
    final host = _getHost();
    final url = makeURL(genreSongsEndpoint(name));
    final responseBody = await completeRequest(Method.get, url, authenticationToken: authenticationManager.token);

    try {
      final songList = dto.SongList.fromJson(json.decode(utf8.decode(responseBody)));
      collectionCache.putSongs(host, songList.firstSongs);
      collectionCache.putFiles(host, songList.paths);
      return songList;
    } catch (e) {
      throw APIError.responseParseError;
    }
  }

  @override
  Future<dto.SongList> search(String query) async {
    final host = _getHost();
    if (query.isEmpty) {
      return dto.SongList(paths: [], firstSongs: []);
    }

    final url = makeURL(searchEndpoint(query));
    final responseBody = await completeRequest(Method.get, url, authenticationToken: authenticationManager.token);

    try {
      final songList = dto.SongList.fromJson(json.decode(utf8.decode(responseBody)));
      collectionCache.putSongs(host, songList.firstSongs);
      collectionCache.putFiles(host, songList.paths);
      return songList;
    } catch (e) {
      throw APIError.responseParseError;
    }
  }

  @override
  Future<void> deletePlaylist(String name) async {
    final url = makeURL(playlistEndpoint(name));
    await completeRequest(Method.delete, url, authenticationToken: authenticationManager.token);
    listPlaylists();
  }

  @override
  Future<dto.Playlist> getPlaylist(String name) async {
    final host = _getHost();
    final url = makeURL(playlistEndpoint(name));
    final responseBody = await completeRequest(Method.get, url, authenticationToken: authenticationManager.token);
    try {
      final playlist = dto.Playlist.fromJson(json.decode(utf8.decode(responseBody)));
      collectionCache.putSongs(host, playlist.songs.firstSongs);
      collectionCache.putFiles(host, playlist.songs.paths);
      return playlist;
    } catch (e) {
      throw APIError.responseParseError;
    }
  }

  @override
  Future<List<dto.PlaylistHeader>> listPlaylists() async {
    final host = _getHost();
    final url = makeURL(playlistsEndpoint);
    final responseBody = await completeRequest(Method.get, url, authenticationToken: authenticationManager.token);
    try {
      final playlists =
          (json.decode(utf8.decode(responseBody)) as List).map((dynamic p) => dto.PlaylistHeader.fromJson(p)).toList();
      collectionCache.putPlaylists(host, playlists);
      return playlists;
    } catch (e) {
      throw APIError.responseParseError;
    }
  }

  @override
  Future<void> savePlaylist(String name, List<String> tracks) async {
    final url = makeURL(playlistEndpoint(name));
    final payload = dto.SavePlaylistInput(tracks: tracks).toJson();
    await completeRequest(Method.put, url, authenticationToken: authenticationManager.token, body: payload);
    listPlaylists();
  }

  Future<void> putNowPlaying(String path, Duration position) async {
    final url = makeURL(nowPlayingEndpoint);
    final payload = dto.NowPlaying(path: path, position: position.inSeconds).toJson();
    await completeRequest(Method.put, url, authenticationToken: authenticationManager.token, body: payload);
  }

  Future<void> postListens(List<dto.Listen> listens) async {
    final url = makeURL(listensEndpoint);
    await completeRequest(Method.post, url, authenticationToken: authenticationManager.token, body: listens);
  }

  Future<List<dto.CatalogAlbum>> searchCatalog(String query) async {
    final url = makeURL(catalogSearchEndpoint(query));
    final responseBody = await completeRequest(Method.get, url, authenticationToken: authenticationManager.token);
    try {
      return (json.decode(utf8.decode(responseBody)) as List).map((dynamic a) => dto.CatalogAlbum.fromJson(a)).toList();
    } catch (e) {
      throw APIError.responseParseError;
    }
  }

  Future<List<dto.CatalogSong>> getCatalogSongs(String albumId) async {
    final url = makeURL(catalogAlbumEndpoint(albumId));
    final responseBody = await completeRequest(Method.get, url, authenticationToken: authenticationManager.token);
    try {
      final songs = json.decode(utf8.decode(responseBody))['songs'] as List;
      return songs.map((dynamic s) => dto.CatalogSong.fromJson(s)).toList();
    } catch (e) {
      throw APIError.responseParseError;
    }
  }

  Future<dto.AlbumRequests> getAlbumRequests() async {
    final url = makeURL(albumRequestsEndpoint);
    final responseBody = await completeRequest(Method.get, url, authenticationToken: authenticationManager.token);
    try {
      return dto.AlbumRequests.fromJson(json.decode(utf8.decode(responseBody)));
    } catch (e) {
      throw APIError.responseParseError;
    }
  }

  Future<void> putAlbumRequest(String albumId) async {
    final url = makeURL(albumRequestEndpoint(albumId));
    await completeRequest(Method.put, url, authenticationToken: authenticationManager.token);
  }

  Future<void> deleteAlbumRequest(String albumId) async {
    final url = makeURL(albumRequestEndpoint(albumId));
    await completeRequest(Method.delete, url, authenticationToken: authenticationManager.token);
  }

  Future<http.StreamedResponse> getImage(String path, ArtworkSize size) {
    final uri = getImageURI(path, size);
    return makeRequest(Method.get, uri.toString(), authenticationToken: authenticationManager.token);
  }

  Uri getImageURI(String path, ArtworkSize size) {
    final dtoSize = switch (size) {
      ArtworkSize.tiny => dto.ThumbnailSize.tiny,
      ArtworkSize.small => dto.ThumbnailSize.small,
    };
    // The auth token is sent in the Authorization header (see getImage), never in the URL,
    // so that it does not leak into logs or into media session metadata.
    return Uri.parse(makeURL(thumbnailEndpoint(path, dtoSize)));
  }

  Uri getAudioURI(String path) {
    // The auth token is sent in the Authorization header (see getAuthHeaders), never in the URL.
    return Uri.parse(makeURL(audioEndpoint + Uri.encodeComponent(path)));
  }

  String _getHost() {
    final String? host = connectionManager.url;
    if (host == null) {
      throw APIError.unspecifiedHost;
    }
    return host;
  }
}
