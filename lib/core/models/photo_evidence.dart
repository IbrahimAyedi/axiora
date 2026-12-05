/// Resolver metadata for an immutable original. Contains no URL or access token.
class PhotoEvidence {
  const PhotoEvidence({
    required this.constatId,
    required this.storageKey,
    required this.contentType,
    required this.sha256,
    required this.byteLength,
    this.storageProvider = 'firebase',
  });

  final String constatId;
  final String storageKey;
  final String contentType;
  final String sha256;
  final int byteLength;
  final String storageProvider;

  static PhotoEvidence? fromJson(
    Object? value, {
    required String ownerUid,
    required String scanId,
  }) {
    if (value is! Map) return null;
    final constatId = value['constatId'];
    final key = value['storageKey'];
    final type = value['contentType'];
    final hash = value['sha256'];
    final length = value['byteLength'];
    bool safe(String text) =>
        RegExp(r'^[A-Za-z0-9_.-]{1,128}$').hasMatch(text) &&
        text != '.' &&
        text != '..';
    if (value['version'] != 1 ||
        !const ['firebase', 'local'].contains(value['storageProvider']) ||
        constatId is! String ||
        !safe(constatId) ||
        !safe(ownerUid) ||
        !safe(scanId) ||
        key != 'constat_evidence/v1/$ownerUid/$constatId/$scanId/original' ||
        type is! String ||
        !const ['image/jpeg', 'image/png', 'image/webp'].contains(type) ||
        hash is! String ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(hash) ||
        length is! int ||
        length <= 0 ||
        length > 8 * 1024 * 1024) {
      return null;
    }
    return PhotoEvidence(
      constatId: constatId,
      storageKey: key as String,
      contentType: type,
      sha256: hash,
      byteLength: length,
      storageProvider: value['storageProvider'] as String,
    );
  }

  Map<String, dynamic> toJson() => {
    'version': 1,
    'constatId': constatId,
    'storageProvider': storageProvider,
    'storageKey': storageKey,
    'contentType': contentType,
    'sha256': sha256,
    'byteLength': byteLength,
  };
}
