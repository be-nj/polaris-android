import 'package:async/async.dart';
import 'package:flutter/material.dart' hide Placeholder;
import 'package:get_it/get_it.dart';
import 'package:just_audio/just_audio.dart';
import 'package:polaris/core/album_requests.dart' as album_requests;
import 'package:polaris/core/cache/collection.dart';
import 'package:polaris/core/client/api/api_client.dart';
import 'package:polaris/core/client/api/v8_dto.dart' as dto;
import 'package:polaris/core/client/app_client.dart';
import 'package:polaris/core/connection.dart' as connection;
import 'package:polaris/core/playlist.dart';
import 'package:polaris/ui/collection/catalog_album_tile.dart';
import 'package:polaris/ui/pages_model.dart';
import 'package:polaris/ui/strings.dart';
import 'package:polaris/ui/utils/context_menu.dart';
import 'package:polaris/ui/utils/error_message.dart';
import 'package:polaris/ui/utils/format.dart';
import 'package:polaris/ui/utils/placeholder.dart';
import 'package:polaris/ui/utils/thumbnail.dart';
import 'package:provider/provider.dart';

final getIt = GetIt.instance;

// Songs shown while there are other albums to show below
const _maxSongsNextToCatalog = 3;

// The catalog of the server knows nothing about the query syntax of the collection
final _querySyntax = RegExp(r'[=%<>]|\|\||&&|!!');

class Search extends StatefulWidget {
  const Search({Key? key}) : super(key: key);

  @override
  State<Search> createState() => _SearchState();
}

class _SearchState extends State<Search> {
  String? _query;
  CancelableOperation<dto.SongList>? _activeRequest;
  APIError? _error;
  List<String> _results = [];
  final _scrollController = ScrollController();

  final _requestsManager = getIt<album_requests.Manager>();
  List<dto.CatalogAlbum>? _catalogAlbums;
  bool _catalogFailed = false;
  bool _showAllSongs = false;

  @override
  void initState() {
    super.initState();
    _requestsManager.follow();
    _requestsManager.addListener(_handleRequestsChanged);
  }

  @override
  void dispose() {
    _requestsManager.removeListener(_handleRequestsChanged);
    _requestsManager.unfollow();
    _scrollController.dispose();
    super.dispose();
  }

  void _handleRequestsChanged() => setState(() {});

  String get _catalogQuery {
    final query = (_query ?? '').replaceAll('"', '').trim();
    final isSuitable = _requestsManager.isEnabled && query.length >= 2 && !_querySyntax.hasMatch(query);
    return isSuitable ? query : '';
  }

  Future<void> _searchCatalog() async {
    final query = _catalogQuery;
    setState(() {
      _catalogAlbums = null;
      _catalogFailed = false;
    });
    if (query.isEmpty) {
      return;
    }
    List<dto.CatalogAlbum>? albums;
    try {
      albums = await getIt<AppClient>().searchCatalog(query);
    } catch (e) {
      // Reported below
    }
    // The user may have moved on to another query
    if (mounted && query == _catalogQuery) {
      setState(() {
        _catalogAlbums = albums;
        _catalogFailed = albums == null;
      });
    }
  }

  void _startQuery(String query) async {
    final appClient = getIt<AppClient>();
    final apiClient = appClient.apiClient;
    if (apiClient == null) {
      return;
    }

    _activeRequest?.cancel();
    setState(() {
      _query = query;
      _showAllSongs = false;
      _activeRequest = CancelableOperation.fromFuture(apiClient.search(query));
    });
    _searchCatalog();

    try {
      final songList = await _activeRequest?.value;
      if (!mounted) {
        return;
      }
      setState(() {
        _error = null;
        _results = songList?.paths ?? [];
        if (_scrollController.hasClients) {
          _scrollController.jumpTo(0.0);
        }
      });
    } on APIError catch (e) {
      if (mounted) {
        setState(() => _error = e);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 24, 16, 0),
      child: Column(
        children: [
          if (_requestsManager.isEnabled)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                icon: const Icon(Icons.download),
                label: Text(albumRequestsButtonLabel(_requestsManager.unfinished.length)),
                onPressed: () => getIt<PagesModel>().openAlbumRequests(),
              ),
            ),
          SearchBar(
              leading: const Icon(Icons.search),
              padding: const WidgetStatePropertyAll<EdgeInsets>(EdgeInsets.symmetric(horizontal: 16.0)),
              autoFocus: true,
              onSubmitted: (value) => _startQuery(value),
              elevation: const WidgetStatePropertyAll(3.0),
              shape: const WidgetStatePropertyAll(
                  RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(8))))),
          Expanded(child: buildResults(context))
        ],
      ),
    );
  }

  Widget buildResults(BuildContext context) {
    if (_activeRequest?.isCompleted == false) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_error != null) {
      return ErrorMessage(
        searchError,
        action: () => _startQuery(_query!),
        actionLabel: retryButtonLabel,
      );
    }

    if (_query?.trim().isEmpty != false) {
      return Container();
    }

    final hasCatalog = _catalogQuery.isNotEmpty;
    if (_results.isEmpty && !hasCatalog) {
      return const ErrorMessage(noSearchResults);
    }

    final isShortened = hasCatalog && !_showAllSongs;
    final songs = isShortened ? _results.take(_maxSongsNextToCatalog).toList() : _results;
    final catalog = isShortened ? _buildCatalog(context) : const <Widget>[];
    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
      controller: _scrollController,
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(top: 16.0),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  _results.isEmpty ? noSearchResults : numSearchResults(_results.length),
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                if (_results.isNotEmpty)
                  SongsContextMenuButton(
                    paths: _results,
                    icon: Icons.menu,
                    actions: const [
                      SongsAction.playNow,
                      SongsAction.queueNext,
                      SongsAction.queueLast,
                    ],
                  )
              ],
            ),
          ),
        ),
        SliverList.builder(
          itemCount: songs.length,
          itemBuilder: (context, index) => _songWidget(context, songs[index]),
        ),
        if (hasCatalog && _results.length > _maxSongsNextToCatalog)
          SliverToBoxAdapter(
            child: Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => setState(() => _showAllSongs = !_showAllSongs),
                child: Text(isShortened ? showAllSongsButtonLabel(_results.length) : showFewerSongsButtonLabel),
              ),
            ),
          ),
        SliverList.list(children: catalog),
      ],
    );
  }

  List<Widget> _buildCatalog(BuildContext context) {
    final albums = _catalogAlbums;
    final hasSeveralArtists = (albums ?? []).map((a) => a.artist).toSet().length > 1;
    return [
      Padding(
        padding: const EdgeInsets.only(top: 24, bottom: 8),
        child: Text(catalogTitle, style: Theme.of(context).textTheme.titleSmall),
      ),
      if (_catalogFailed)
        const Text(catalogError)
      else if (albums == null)
        const Padding(
          padding: EdgeInsets.all(24),
          child: Center(child: CircularProgressIndicator()),
        )
      else if (albums.isEmpty)
        const Text(catalogEmpty)
      else
        ...albums.map((a) => CatalogAlbumTile(a, showArtist: hasSeveralArtists, key: Key(a.id))),
      const SizedBox(height: 16),
    ];
  }
}

Widget _songWidget(BuildContext context, String path) {
  final collectionCache = getIt<CollectionCache>();
  final host = getIt<connection.Manager>().url!;
  final (songStream, initialSong) = collectionCache.getSongStream(host, path);
  return StreamProvider<dto.Song?>.value(
      key: Key(path),
      value: songStream,
      initialData: initialSong,
      builder: (context, snapshot) {
        return StreamBuilder<PlayerState>(
            stream: getIt<AudioPlayer>().playerStateStream,
            builder: (context, snapshot) {
              final song = context.watch<dto.Song?>();
              final contextMenu = SongContextMenuButton(
                path: path,
                actions: const [
                  SongAction.playNow,
                  SongAction.queueNext,
                  SongAction.queueLast,
                  SongAction.songInfo,
                  SongAction.viewAlbum,
                  SongAction.viewFolder,
                  SongAction.togglePin,
                ],
              );
              return Material(
                child: InkWell(
                  onTap: () => getIt<Playlist>().playNow([path]),
                  onLongPress: () => contextMenu.show(context),
                  child: ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: ListThumbnail(song?.artwork),
                    title: song == null
                        ? const Placeholder(width: 100, height: 8)
                        : Text(song.title ?? unknownSong, overflow: TextOverflow.ellipsis),
                    subtitle: song == null
                        ? const Placeholder(width: 100, height: 8)
                        : Text(song.formatArtistsAndDuration(), overflow: TextOverflow.ellipsis),
                    trailing: contextMenu,
                  ),
                ),
              );
            });
      });
}
