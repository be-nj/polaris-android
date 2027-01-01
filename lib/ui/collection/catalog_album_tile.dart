import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:polaris/core/cache/media.dart';
import 'package:polaris/core/client/api/v8_client.dart' show catalogCoverPath;
import 'package:polaris/core/client/api/v8_dto.dart' as dto;
import 'package:polaris/ui/collection/album_request_button.dart';
import 'package:polaris/ui/pages_model.dart';
import 'package:polaris/ui/utils/thumbnail.dart';

final getIt = GetIt.instance;

class CatalogCover extends StatelessWidget {
  final String albumId;
  final double size;

  const CatalogCover(this.albumId, {this.size = 56, Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(size > 100 ? 8 : 4),
      child: SizedBox(
        width: size,
        height: size,
        child: Thumbnail(catalogCoverPath(albumId), ArtworkSize.small),
      ),
    );
  }
}

/// An album which is not in the collection
class CatalogAlbumTile extends StatelessWidget {
  final dto.CatalogAlbum album;
  final bool showArtist;

  const CatalogAlbumTile(this.album, {required this.showArtist, Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final caption = [if (showArtist) album.artist, if (album.year != null) '${album.year}'].join(', ');
    return Material(
      child: InkWell(
        onTap: () => getIt<PagesModel>().openCatalogAlbumPage(album),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            children: [
              CatalogCover(album.id),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(album.title, maxLines: 2, overflow: TextOverflow.ellipsis),
                    if (caption.isNotEmpty)
                      Text(
                        caption,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              SizedBox(width: 116, child: AlbumRequestButton(album)),
            ],
          ),
        ),
      ),
    );
  }
}
