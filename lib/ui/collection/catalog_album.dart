import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:polaris/core/album_requests.dart' as album_requests;
import 'package:polaris/core/client/api/v8_dto.dart' as dto;
import 'package:polaris/core/client/app_client.dart';
import 'package:polaris/ui/collection/album_request_button.dart';
import 'package:polaris/ui/collection/catalog_album_tile.dart';
import 'package:polaris/ui/strings.dart';
import 'package:polaris/ui/utils/error_message.dart';
import 'package:polaris/ui/utils/format.dart';

final getIt = GetIt.instance;

/// Page of an album which is not in the collection
class CatalogAlbumPage extends StatefulWidget {
  final dto.CatalogAlbum album;

  const CatalogAlbumPage(this.album, {Key? key}) : super(key: key);

  @override
  State<CatalogAlbumPage> createState() => _CatalogAlbumPageState();
}

class _CatalogAlbumPageState extends State<CatalogAlbumPage> {
  final _requestsManager = getIt<album_requests.Manager>();
  List<dto.CatalogSong>? _songs;
  bool _hasFailed = false;

  @override
  void initState() {
    super.initState();
    _requestsManager.follow();
    _fetchSongs();
  }

  @override
  void dispose() {
    _requestsManager.unfollow();
    super.dispose();
  }

  Future<void> _fetchSongs() async {
    setState(() => _hasFailed = false);
    try {
      final songs = await getIt<AppClient>().getCatalogSongs(widget.album.id);
      if (mounted) {
        setState(() => _songs = songs);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _hasFailed = true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final album = widget.album;
    final songs = _songs;
    final textTheme = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: Text(album.title)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Row(
            children: [
              CatalogCover(album.id, size: 128),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(album.title, style: textTheme.titleLarge),
                    const SizedBox(height: 4),
                    Text(album.artist),
                    Text(
                      [if (album.year != null) '${album.year}', if (songs != null) numSongs(songs.length)].join(', '),
                      style: textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          AlbumRequestButton(album, label: getAlbumLongButtonLabel, prominent: true),
          const SizedBox(height: 16),
          if (_hasFailed)
            Padding(
              padding: const EdgeInsets.only(top: 32),
              child: ErrorMessage(albumDetailsError, action: _fetchSongs, actionLabel: retryButtonLabel),
            )
          else if (songs == null)
            const Padding(
              padding: EdgeInsets.only(top: 32),
              child: Center(child: CircularProgressIndicator()),
            )
          else
            ..._buildSongs(songs),
        ],
      ),
    );
  }

  Iterable<Widget> _buildSongs(List<dto.CatalogSong> songs) sync* {
    final hasSeveralDiscs = songs.map((s) => s.discNumber).toSet().length > 1;
    int? discNumber;
    for (final song in songs) {
      if (hasSeveralDiscs && song.discNumber != discNumber) {
        discNumber = song.discNumber;
        yield Padding(
          padding: const EdgeInsets.only(top: 16, bottom: 8),
          child: Text(discLabel(song.discNumber), style: Theme.of(context).textTheme.titleSmall),
        );
      }
      yield Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            SizedBox(
              width: 24,
              child:
                  Text('${song.trackNumber}', textAlign: TextAlign.right, style: Theme.of(context).textTheme.bodySmall),
            ),
            const SizedBox(width: 16),
            Expanded(child: Text(song.title, overflow: TextOverflow.ellipsis)),
            if (song.duration != null) ...[
              const SizedBox(width: 16),
              Text(formatDuration(Duration(seconds: song.duration!)), style: Theme.of(context).textTheme.bodySmall),
            ],
          ],
        ),
      );
    }
  }
}
