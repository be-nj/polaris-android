import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:polaris/core/album_requests.dart' as album_requests;
import 'package:polaris/core/client/api/v8_dto.dart' as dto;
import 'package:polaris/core/client/app_client.dart';
import 'package:polaris/core/playlist.dart';
import 'package:polaris/ui/strings.dart';

final getIt = GetIt.instance;

/// Runs an action, and tells the user if it fails
Future<void> attemptAlbumAction(BuildContext context, Future<void> Function() action) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    await action();
  } catch (e) {
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(const SnackBar(content: Text(albumRequestError)));
  }
}

Future<void> playCollectionAlbum(dto.AlbumHeader header) async {
  final album = await getIt<AppClient>().apiClient?.getAlbum(header.name, header.mainArtists);
  await getIt<Playlist>().playNow(album?.songs.map((s) => s.path).toList() ?? []);
}

/// Gets an album which is not in the collection, shows how it is going, then plays it
class AlbumRequestButton extends StatelessWidget {
  final dto.CatalogAlbum album;
  final String label;

  /// Whether this is the main button of the page
  final bool prominent;

  const AlbumRequestButton(this.album, {this.label = getAlbumButtonLabel, this.prominent = false, Key? key})
      : super(key: key);

  @override
  Widget build(BuildContext context) {
    final manager = getIt<album_requests.Manager>();
    return ListenableBuilder(
      listenable: manager,
      builder: (context, child) => SizedBox(height: 48, child: _buildContent(context, manager)),
    );
  }

  Widget _buildContent(BuildContext context, album_requests.Manager manager) {
    final request = manager.find(album.id);
    final collectionAlbum = request?.collectionAlbum;

    if (collectionAlbum != null) {
      return Semantics(
        label: album.title,
        child: ElevatedButton.icon(
          icon: const Icon(Icons.play_arrow),
          label: const Text(playAlbumButtonLabel),
          onPressed: () => attemptAlbumAction(context, () => playCollectionAlbum(collectionAlbum)),
        ),
      );
    }

    if (request == null || request.status == dto.AlbumRequestStatus.failed) {
      final text = Text(request == null ? label : tryAgainButtonLabel, maxLines: 1);
      void get() => attemptAlbumAction(context, () => manager.add(album));
      return Semantics(
        label: album.title,
        child: prominent
            ? ElevatedButton.icon(icon: const Icon(Icons.download), label: text, onPressed: get)
            : OutlinedButton(
                style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8)),
                onPressed: get,
                child: text,
              ),
      );
    }

    return Row(
      children: [
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                albumRequestStatusShort(request),
                style: Theme.of(context).textTheme.bodySmall,
                overflow: TextOverflow.ellipsis,
              ),
              if (request.status.isUnfinished) AlbumRequestProgress(request),
            ],
          ),
        ),
        if (request.status.isUnfinished) CancelAlbumRequestButton(request),
      ],
    );
  }
}

class AlbumRequestProgress extends StatelessWidget {
  final dto.AlbumRequest request;

  const AlbumRequestProgress(this.request, {Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(2),
        child: LinearProgressIndicator(value: (request.progress ?? 0) / 100),
      ),
    );
  }
}

class CancelAlbumRequestButton extends StatelessWidget {
  final dto.AlbumRequest request;

  const CancelAlbumRequestButton(this.request, {Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return IconButton(
      icon: const Icon(Icons.close),
      tooltip: cancelAlbumRequest(request.album.title),
      onPressed: () => attemptAlbumAction(context, () => getIt<album_requests.Manager>().remove(request.album.id)),
    );
  }
}
