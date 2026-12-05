class KeyedSingleFlight<T> {
  final Map<String, Future<T>> _inFlight = {};

  Future<T> run(String key, Future<T> Function() operation) {
    final current = _inFlight[key];
    if (current != null) return current;

    final created = _run(key, operation);
    _inFlight[key] = created;
    return created;
  }

  Future<T> _run(String key, Future<T> Function() operation) async {
    try {
      return await operation();
    } finally {
      _inFlight.remove(key);
    }
  }
}
