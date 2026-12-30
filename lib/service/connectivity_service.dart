
import 'dart:async';
import 'package:connectivity_plus/connectivity_plus.dart';

class ConnectivityService {
  final Connectivity _connectivity = Connectivity();

  Stream<bool> get connectionStatus async* {
    final initialResult = await _connectivity.checkConnectivity();
    yield _hasConnection(initialResult);

    yield* _connectivity.onConnectivityChanged
        .map((results) => _hasConnection(results));
  }

  bool _hasConnection(List<ConnectivityResult> results) {
    return results.any(
      (result) => result != ConnectivityResult.none,
    );
  }
}

