import 'dart:async';

extension StreamControllerGuard<T> on StreamController<T> {
  /// Adds [value] to the stream only if the controller has not been closed.
  void addIfOpen(T value) {
    if (!isClosed) add(value);
  }
}
