import 'dart:math' as math;
import 'package:flutter/widgets.dart';

/// État optique léger piloté par le défilement global de l'application.
/// Utilise [ChangeNotifier] comme `repaint` listenable d'un `CustomPainter` :
/// zéro `setState()`, zéro rebuild d'arbre widget et zéro timer au repos.
class ScrollLightPhysics extends ChangeNotifier {
  ScrollLightPhysics._();

  static final ScrollLightPhysics instance = ScrollLightPhysics._();

  double _offset = 0.0;
  double _lastPixels = 0.0;
  double _lastDelta = 0.0;
  double _stretch = 0.0; // [0.0 .. 1.0] intensité d'étirement de la lumière
  double _direction = 1.0; // +1 vers le bas, -1 vers le haut
  int _lastEventMicros = 0;

  double get offset => _offset;
  double get stretch => _stretch;
  double get direction => _direction;

  /// Position horizontale normalisée [-1.0 .. 1.0] du reflet principal.
  double get shimmerShift {
    // Onde douce continue liée au scroll + inertie directionnelle légère
    final wave = math.sin(_offset * 0.0085) * 0.58;
    final bias = (_direction * _stretch) * 0.24;
    return (wave + bias).clamp(-0.92, 0.92);
  }

  bool handleScrollNotification(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical) return false;

    final pixels = notification.metrics.pixels;
    final nowMicros = DateTime.now().microsecondsSinceEpoch;

    if (notification is ScrollUpdateNotification) {
      final delta = notification.scrollDelta ?? (pixels - _lastPixels);
      if (delta.abs() < 0.05) return false;

      _lastPixels = pixels;
      _offset = pixels;
      _direction = delta >= 0 ? 1.0 : -1.0;

      // Vitesse instantanée lissée (px/frame équivalent à 60 Hz)
      final dtMs = _lastEventMicros == 0
          ? 16.6
          : ((nowMicros - _lastEventMicros) / 1000.0).clamp(4.0, 120.0);
      final normalizedSpeed = ((delta.abs() / dtMs) * 16.6) / 38.0;
      _lastDelta = (_lastDelta * 0.45) + (normalizedSpeed * 0.55);
      _stretch = _lastDelta.clamp(0.0, 1.0);
      _lastEventMicros = nowMicros;
      notifyListeners();
    } else if (notification is ScrollEndNotification) {
      _lastPixels = pixels;
      _lastDelta = 0.0;
      _stretch = 0.0;
      _lastEventMicros = nowMicros;
      notifyListeners();
    } else if (notification is OverscrollNotification) {
      final over = notification.overscroll;
      if (over.abs() > 0.2) {
        _direction = over >= 0 ? 1.0 : -1.0;
        _stretch = (_stretch + over.abs() * 0.018).clamp(0.0, 1.0);
        _offset += over * 0.6;
        _lastEventMicros = nowMicros;
        notifyListeners();
      }
    }

    return false;
  }

  @visibleForTesting
  void setForTesting({
    required double offset,
    required double stretch,
    double direction = 1.0,
  }) {
    _offset = offset;
    _stretch = stretch.clamp(0.0, 1.0);
    _direction = direction >= 0 ? 1.0 : -1.0;
    notifyListeners();
  }

  @visibleForTesting
  void reset() {
    _offset = 0.0;
    _lastPixels = 0.0;
    _lastDelta = 0.0;
    _stretch = 0.0;
    _direction = 1.0;
    _lastEventMicros = 0;
    notifyListeners();
  }
}
