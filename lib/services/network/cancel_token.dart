import 'dart:async';

/// Jeton léger d'annulation coopérative et d'interruption HTTP socket
/// (`http.AbortableRequest` via `abortTrigger`), sans aucune dépendance externe.
class CancelToken {
  final Completer<void> _completer = Completer<void>();
  bool _isCancelled = false;

  /// Vrai dès que [cancel] a été appelé.
  bool get isCancelled => _isCancelled;

  /// Déclencheur compatible `http.AbortableRequest(abortTrigger: token.trigger)`.
  Future<void> get trigger => _completer.future;

  /// Annule immédiatement les requêtes HTTP et opérations associées.
  void cancel() {
    if (_isCancelled) return;
    _isCancelled = true;
    if (!_completer.isCompleted) {
      _completer.complete();
    }
  }

  /// Interrompt immédiatement le pipeline appelant si le jeton est annulé.
  void throwIfCancelled() {
    if (_isCancelled) {
      throw const RequestCancelledException();
    }
  }
}

/// Exception levée lorsqu'une opération est annulée volontairement (changement
/// d'écran, fermeture de modale, nouvelle recherche ou zapping).
class RequestCancelledException implements Exception {
  const RequestCancelledException();

  @override
  String toString() => 'RequestCancelledException';
}
