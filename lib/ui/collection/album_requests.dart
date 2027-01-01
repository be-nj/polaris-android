import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:polaris/core/album_requests.dart' as album_requests;
import 'package:polaris/core/client/api/v8_dto.dart' as dto;
import 'package:polaris/ui/collection/album_request_button.dart';
import 'package:polaris/ui/collection/catalog_album_tile.dart';
import 'package:polaris/ui/strings.dart';
import 'package:polaris/ui/utils/error_message.dart';

final getIt = GetIt.instance;

/// Albums the user asked for
class AlbumRequestsPage extends StatefulWidget {
  const AlbumRequestsPage({Key? key}) : super(key: key);

  @override
  State<AlbumRequestsPage> createState() => _AlbumRequestsPageState();
}

class _AlbumRequestsPageState extends State<AlbumRequestsPage> {
  final _manager = getIt<album_requests.Manager>();

  @override
  void initState() {
    super.initState();
    _manager.follow();
  }

  @override
  void dispose() {
    _manager.unfollow();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text(albumRequestsTitle)),
      body: ListenableBuilder(
        listenable: _manager,
        builder: (context, child) {
          if (_manager.requests.isEmpty) {
            return const Center(child: ErrorMessage(albumRequestsEmpty, icon: Icons.download));
          }
          final finished = _manager.requests.where((r) => !r.status.isUnfinished);
          final added = finished.where((r) => r.status == dto.AlbumRequestStatus.available);
          final failed = finished.where((r) => r.status != dto.AlbumRequestStatus.available);
          return ListView(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            children: [
              ..._buildSection(albumRequestsUnfinished, _manager.unfinished),
              ..._buildSection(albumRequestsFailed, failed),
              ..._buildSection(albumRequestsAdded, added),
              const SizedBox(height: 16),
            ],
          );
        },
      ),
    );
  }

  List<Widget> _buildSection(String title, Iterable<dto.AlbumRequest> requests) {
    if (requests.isEmpty) {
      return [];
    }
    return [
      Padding(
        padding: const EdgeInsets.only(top: 24, bottom: 8),
        child: Text(title, style: Theme.of(context).textTheme.titleSmall),
      ),
      ...requests.map((r) => _AlbumRequestTile(r, key: Key(r.album.id))),
    ];
  }
}

class _AlbumRequestTile extends StatelessWidget {
  final dto.AlbumRequest request;

  const _AlbumRequestTile(this.request, {Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final manager = getIt<album_requests.Manager>();
    final textTheme = Theme.of(context).textTheme;
    final album = request.album;
    final collectionAlbum = request.collectionAlbum;
    final isAvailable = request.status == dto.AlbumRequestStatus.available;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          CatalogCover(album.id),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(album.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                Text(album.artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: textTheme.bodySmall),
                if (!isAvailable) Text(albumRequestStatusLong(request), style: textTheme.bodySmall),
                if (request.status == dto.AlbumRequestStatus.downloading) AlbumRequestProgress(request),
              ],
            ),
          ),
          const SizedBox(width: 4),
          if (collectionAlbum != null)
            IconButton(
              icon: const Icon(Icons.play_arrow),
              tooltip: playAlbum(album.title),
              onPressed: () => attemptAlbumAction(context, () => playCollectionAlbum(collectionAlbum)),
            ),
          if (!isAvailable && !request.status.isUnfinished)
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: tryAgainWithAlbum(album.title),
              onPressed: () => attemptAlbumAction(context, () => manager.add(album)),
            ),
          if (request.status.isUnfinished)
            CancelAlbumRequestButton(request)
          else
            IconButton(
              icon: const Icon(Icons.delete_outline),
              tooltip: removeAlbumRequest(album.title),
              onPressed: () => attemptAlbumAction(context, () => manager.remove(album.id)),
            ),
        ],
      ),
    );
  }
}
