import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/widgets.dart';
import 'package:internet_connection_checker_plus/internet_connection_checker_plus.dart';

enum NetworkStatus { checking, online, offline }

class ConnectivityService {
  ConnectivityService({
    Connectivity? connectivity,
    InternetConnection? internetChecker,
  })  : _connectivity = connectivity ?? Connectivity(),
        _internetChecker =
            internetChecker ?? InternetConnection.createInstance(),
        _ownsChecker = internetChecker == null;

  final Connectivity _connectivity;
  final InternetConnection _internetChecker;
  final bool _ownsChecker;

  final StreamController<NetworkStatus> _controller =
      StreamController<NetworkStatus>.broadcast();

  StreamSubscription<List<ConnectivityResult>>? _interfaceSub;
  StreamSubscription<InternetStatus>? _internetSub;
  AppLifecycleListener? _lifecycleListener;

  NetworkStatus _currentStatus = NetworkStatus.checking;
  bool _started = false;
  bool _disposed = false;
  int _checkToken = 0;

  NetworkStatus get currentStatus => _currentStatus;
  Stream<NetworkStatus> get onStatusChange => _controller.stream;

  void start() {
    if (_started || _disposed) return;
    _started = true;

    _interfaceSub = _connectivity.onConnectivityChanged.listen((results) {
      if (_isInterfaceOffline(results)) {
        _checkToken++;
        _emit(NetworkStatus.offline);
      } else {
        unawaited(checkNow());
      }
    });

    _internetSub = _internetChecker.onStatusChange.listen((status) {
      if (status == InternetStatus.connected) {
        _emit(NetworkStatus.online);
      } else {
        _emit(NetworkStatus.offline);
      }
    });

    _lifecycleListener = AppLifecycleListener(
      onResume: () => unawaited(checkNow()),
    );

    unawaited(checkNow());
  }

  Future<NetworkStatus> checkNow() async {
    if (_disposed) return NetworkStatus.offline;
    final token = ++_checkToken;

    try {
      final results = await _connectivity.checkConnectivity();
      if (_disposed || token != _checkToken) return _currentStatus;

      if (_isInterfaceOffline(results)) {
        _emit(NetworkStatus.offline);
        return NetworkStatus.offline;
      }

      final hasAccess = await _internetChecker.hasInternetAccess;
      if (_disposed || token != _checkToken) return _currentStatus;

      final next = hasAccess ? NetworkStatus.online : NetworkStatus.offline;
      _emit(next);
      return next;
    } catch (_) {
      if (!_disposed && token == _checkToken) {
        _emit(NetworkStatus.offline);
      }
      return NetworkStatus.offline;
    }
  }

  bool _isInterfaceOffline(List<ConnectivityResult> results) {
    return results.isEmpty ||
        results.every((r) => r == ConnectivityResult.none);
  }

  void _emit(NetworkStatus next) {
    if (_disposed || next == _currentStatus) return;
    _currentStatus = next;
    _controller.add(next);
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _interfaceSub?.cancel();
    await _internetSub?.cancel();
    _lifecycleListener?.dispose();
    if (_ownsChecker) {
      await _internetChecker.dispose();
    }
    await _controller.close();
  }
}
