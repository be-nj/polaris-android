import 'harness.dart';
import 'mock/http_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:polaris/core/album_requests.dart' as album_requests;
import 'package:polaris/core/authentication.dart' as authentication;
import 'package:polaris/core/cleanup.dart' as cleanup;
import 'package:polaris/core/prefetch.dart' as prefetch;
import 'package:polaris/main.dart';
import 'package:polaris/ui/collection/catalog_album_tile.dart';
import 'package:polaris/ui/strings.dart';

final albumTile = find.widgetWithText(CatalogAlbumTile, firstCatalogAlbumTitle);
Finder inTile(Finder finder) => find.descendant(of: albumTile, matching: finder);

Future<Harness> openSearch(WidgetTester tester, {bool canGetAlbums = true}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final harness = await Harness.reconnect();
  if (canGetAlbums) {
    harness.mockHTTPClient.mockAlbumRequests();
  }
  await tester.pumpWidget(const PolarisApp());
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.text(tabSearch));
  await tester.tap(find.text(tabSearch));
  await tester.pumpAndSettle();
  return harness;
}

Future<void> search(WidgetTester tester, String query) async {
  await tester.enterText(find.byType(SearchBar), query);
  await tester.testTextInput.receiveAction(TextInputAction.done);
  await tester.pumpAndSettle();
}

/// Waits for the app to ask the server how requests are going
Future<void> waitForRefresh(WidgetTester tester) async {
  await tester.pump(album_requests.refreshInterval);
  await tester.pumpAndSettle();
}

// Stops the background work of the app, as closing the app does
Future<void> closeApp(WidgetTester tester) async {
  await tester.pumpWidget(Container());
  GetIt.instance<prefetch.Manager>().dispose();
  GetIt.instance<cleanup.Manager>().dispose();
}

void main() {
  testWidgets('Shows albums which are not in the collection below a few songs', (WidgetTester tester) async {
    await openSearch(tester);
    await search(tester, catalogArtistName);
    expect(find.text(catalogTitle), findsOneWidget);
    expect(albumTile, findsOneWidget);
    expect(find.text(secondCatalogAlbumTitle), findsOneWidget);
    expect(find.byType(ListTile), findsNWidgets(3));

    await tester.tap(find.text(showAllSongsButtonLabel(5)));
    await tester.pumpAndSettle();
    expect(find.byType(ListTile), findsNWidgets(5));
    expect(albumTile, findsNothing);
    await closeApp(tester);
  });

  testWidgets('Gets an album and follows its progress', (WidgetTester tester) async {
    final harness = await openSearch(tester);
    await search(tester, catalogArtistName);
    await tester.tap(inTile(find.text(getAlbumButtonLabel)));
    await tester.pumpAndSettle();
    expect(inTile(find.text('Searching')), findsOneWidget);
    expect(find.text(albumRequestsButtonLabel(1)), findsOneWidget);

    final request = harness.mockHTTPClient.albumRequests[firstCatalogAlbumId]!;
    request.addAll({'status': 'downloading', 'progress': 42, 'remaining': 200});
    await waitForRefresh(tester);
    expect(inTile(find.text('42%')), findsOneWidget);

    request.addAll({
      'status': 'available',
      'collection_album': {'name': collectionAlbumName, 'main_artists': <String>[]},
    });
    await waitForRefresh(tester);
    expect(find.text(albumRequestsButtonLabel(0)), findsOneWidget);
    await tester.tap(inTile(find.text(playAlbumButtonLabel)));
    await tester.pump();
    final urls = harness.mockHTTPClient.requestedURLs;
    expect(urls.where((u) => u.path.startsWith('/api/album/$collectionAlbumName/')), hasLength(1));

    // There is nothing left to wait for
    final numRequests = urls.length;
    await tester.pump(album_requests.refreshInterval * 3);
    expect(urls.length, numRequests);
    await closeApp(tester);
  });

  testWidgets('Explains when an album cannot be requested', (WidgetTester tester) async {
    final harness = await openSearch(tester);
    await search(tester, catalogArtistName);
    harness.mockHTTPClient.failAlbumRequestChanges = true;
    await tester.tap(inTile(find.text(getAlbumButtonLabel)));
    await tester.pumpAndSettle();
    expect(find.text(albumRequestError), findsOneWidget);
    expect(inTile(find.text(getAlbumButtonLabel)), findsOneWidget);
    await closeApp(tester);
  });

  testWidgets('Shows the songs of an album before getting it', (WidgetTester tester) async {
    final harness = await openSearch(tester);
    await search(tester, catalogArtistName);
    await tester.tap(find.text(firstCatalogAlbumTitle));
    await tester.pumpAndSettle();
    expect(find.text('First Light'), findsOneWidget);
    expect(find.text('3:20'), findsOneWidget);
    await tester.tap(find.text(getAlbumLongButtonLabel));
    await tester.pumpAndSettle();
    expect(harness.mockHTTPClient.albumRequests, hasLength(1));

    // The results are still there when going back
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(inTile(find.text('Searching')), findsOneWidget);
    await closeApp(tester);
  });

  testWidgets('Lists requests, which can be made again, cancelled and removed', (WidgetTester tester) async {
    final harness = await openSearch(tester);
    await search(tester, catalogArtistName);
    await tester.tap(inTile(find.text(getAlbumButtonLabel)));
    await tester.pumpAndSettle();
    final requests = harness.mockHTTPClient.albumRequests;
    requests[firstCatalogAlbumId]!.addAll({'status': 'failed', 'error': 'Nothing matched'});

    await tester.tap(find.byIcon(Icons.download));
    await tester.pumpAndSettle();
    expect(find.text(albumRequestsFailed), findsOneWidget);
    expect(find.text('Nothing matched'), findsOneWidget);

    await tester.tap(find.byTooltip(tryAgainWithAlbum(firstCatalogAlbumTitle)));
    await tester.pumpAndSettle();
    expect(find.text(albumRequestsUnfinished), findsOneWidget);
    expect(requests[firstCatalogAlbumId]!['status'], 'searching');

    await tester.tap(find.byTooltip(cancelAlbumRequest(firstCatalogAlbumTitle)));
    await tester.pumpAndSettle();
    expect(requests, isEmpty);
    expect(find.text(albumRequestsEmpty), findsOneWidget);
    await closeApp(tester);
  });

  testWidgets('Does not look up queries which use the search syntax', (WidgetTester tester) async {
    final harness = await openSearch(tester);
    await search(tester, 'artist = "$catalogArtistName"');
    expect(find.text(catalogTitle), findsNothing);
    expect(harness.mockHTTPClient.requestedURLs.where((u) => u.path == '/api/catalog/search'), isEmpty);
    await closeApp(tester);
  });

  testWidgets('Shows nothing of this with other servers', (WidgetTester tester) async {
    final harness = await openSearch(tester, canGetAlbums: false);
    await search(tester, catalogArtistName);
    expect(find.byType(ListTile), findsNWidgets(5));
    expect(find.text(catalogTitle), findsNothing);
    expect(find.text(albumRequestsButtonLabel(0)), findsNothing);
    final paths = harness.mockHTTPClient.requestedURLs.map((u) => u.path);
    expect(paths.where((p) => p.contains('catalog') || p.contains('album_requests')), isEmpty);
    await closeApp(tester);
  });

  testWidgets('Forgets requests when logging out', (WidgetTester tester) async {
    await openSearch(tester);
    await search(tester, catalogArtistName);
    await tester.tap(inTile(find.text(getAlbumButtonLabel)));
    await tester.pumpAndSettle();
    final manager = GetIt.instance<album_requests.Manager>();
    expect(manager.requests, hasLength(1));
    await GetIt.instance<authentication.Manager>().logout();
    await tester.pumpAndSettle();
    expect(manager.requests, isEmpty);
    expect(manager.isEnabled, isFalse);
    await closeApp(tester);
  });
}
