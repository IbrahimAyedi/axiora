import 'dart:collection';
import 'dart:typed_data';

/// Small in-memory cache for protected AI result images fetched with the same
/// authenticated client that submitted the prediction request.
abstract final class AuthenticatedImageCache {
  static const int _maximumEntries = 8;
  static final LinkedHashMap<String, Uint8List> _entries = LinkedHashMap();

  static Uint8List? get(String url) => _entries.remove(url);

  static void put(String url, List<int> bytes) {
    if (bytes.isEmpty) return;
    _entries.remove(url);
    _entries[url] = Uint8List.fromList(bytes);
    while (_entries.length > _maximumEntries) {
      _entries.remove(_entries.keys.first);
    }
  }

  static void clear() => _entries.clear();
}
