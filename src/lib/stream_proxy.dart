import 'dart:async';

/// Broadcast stream proxy that provides a stable [Stream<T>] even when the
/// underlying source stream is detached or swapped at runtime.
class StreamProxy<T> {
  final StreamController<T> _controller = StreamController<T>.broadcast();
  StreamSubscription<T>? _upstream;

  /// Always-valid broadcast stream safe to subscribe to at any lifecycle stage.
  Stream<T> get stream => _controller.stream;

  /// Connects [source] to this proxy. Passing `null` leaves the stream idle.
  void connect(Stream<T>? source) {
    _upstream?.cancel();
    if (source == null) return;
    _upstream = source.listen(_controller.add, onError: _controller.addError, onDone: _controller.close);
  }

  void add(T event) {
    if (_controller.isClosed) throw StateError('Cannot emit to a disposed StreamProxy.');
    _controller.add(event);
  }

  Future<void> disconnect() async {
    await _upstream?.cancel();
    _upstream = null;
  }

  Future<void> dispose() async {
    await disconnect();
    await _controller.close();
  }
}
