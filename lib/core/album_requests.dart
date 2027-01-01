import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:polaris/core/authentication.dart' as authentication;
import 'package:polaris/core/client/api/api_client.dart';
import 'package:polaris/core/client/api/v8_dto.dart' as dto;
import 'package:polaris/core/connection.dart' as connection;

const refreshInterval = Duration(seconds: 3);

/// Keeps track of the albums this user asked the server to add to the collection. This
/// needs a server which is set up for it (be-nj/polaris, API version 8.7).
class Manager extends ChangeNotifier {
  final connection.Manager connectionManager;
  final authentication.Manager authenticationManager;
  final APIClient apiClient;

  bool _isEnabled = false;

  /// Whether the server can get albums which are not in the collection
  bool get isEnabled => _isEnabled;

  List<dto.AlbumRequest> _requests = [];

  /// Most recent first
  List<dto.AlbumRequest> get requests => _requests;

  Iterable<dto.AlbumRequest> get unfinished => _requests.where((r) => r.status.isUnfinished);

  int _numFollowers = 0;
  Timer? _timer;

  // Answers to requests sent before the latest change are outdated
  int _revision = 0;

  Manager({
    required this.connectionManager,
    required this.authenticationManager,
    required this.apiClient,
  }) {
    connectionManager.addListener(_handleSessionChanged);
    authenticationManager.addListener(_handleSessionChanged);
  }

  @override
  void dispose() {
    connectionManager.removeListener(_handleSessionChanged);
    authenticationManager.removeListener(_handleSessionChanged);
    _timer?.cancel();
    _revision += 1;
    super.dispose();
  }

  dto.AlbumRequest? find(String albumId) => _requests.where((r) => r.album.id == albumId).firstOrNull;

  /// Keeps requests up to date until [unfollow] is called
  void follow() {
    _numFollowers += 1;
    refresh();
  }

  void unfollow() {
    _numFollowers -= 1;
    if (_numFollowers == 0) {
      _timer?.cancel();
    }
  }

  Future<void> refresh() async {
    _timer?.cancel();
    if (!_isAvailable()) {
      return;
    }
    _revision += 1;
    final revision = _revision;
    try {
      final response = await apiClient.getAlbumRequests();
      if (revision != _revision) {
        return;
      }
      _isEnabled = response.isEnabled;
      _requests = response.requests;
      notifyListeners();
    } catch (e) {
      // Try again later
    }
    if (revision == _revision) {
      _scheduleRefresh();
    }
  }

  void _scheduleRefresh() {
    _timer?.cancel();
    if (_numFollowers == 0 || unfinished.isEmpty) {
      return;
    }
    _timer = Timer(refreshInterval, () {
      // The app keeps running while it plays music with the screen off
      final lifecycleState = WidgetsBinding.instance.lifecycleState;
      if (lifecycleState == null || lifecycleState == AppLifecycleState.resumed) {
        refresh();
      } else {
        _scheduleRefresh();
      }
    });
  }

  /// Asks for an album, or asks again when it could not be found
  Future<void> add(dto.CatalogAlbum album) async {
    final request = dto.AlbumRequest(album: album, status: dto.AlbumRequestStatus.searching);
    _requests = [request, ..._requests.where((r) => r.album.id != album.id)];
    await _change(() => apiClient.putAlbumRequest(album.id));
  }

  /// Cancels a request, or removes it from the list when it is finished
  Future<void> remove(String albumId) async {
    _requests = _requests.where((r) => r.album.id != albumId).toList();
    await _change(() => apiClient.deleteAlbumRequest(albumId));
  }

  Future<void> _change(Future<void> Function() apply) async {
    _timer?.cancel();
    _revision += 1;
    notifyListeners();
    try {
      await apply();
    } finally {
      await refresh();
    }
  }

  bool _isAvailable() {
    return connectionManager.isConnected() &&
        authenticationManager.isAuthenticated() &&
        connectionManager.apiVersion == 8 &&
        (connectionManager.apiMinorVersion ?? 0) >= 7;
  }

  void _handleSessionChanged() {
    if (_isAvailable()) {
      return;
    }
    // Another user or server may be next
    _timer?.cancel();
    _revision += 1;
    if (_isEnabled || _requests.isNotEmpty) {
      _isEnabled = false;
      _requests = [];
      notifyListeners();
    }
  }
}
