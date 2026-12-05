import 'package:flutter/foundation.dart';

@immutable
class ScanReference {
  const ScanReference({
    required this.scanId,
    required this.ownerUid,
    required this.type,
  });

  final String scanId;
  final String ownerUid;
  final String type;

  ScanReference copyWith({
    String? scanId,
    String? ownerUid,
    String? type,
  }) {
    return ScanReference(
      scanId: scanId ?? this.scanId,
      ownerUid: ownerUid ?? this.ownerUid,
      type: type ?? this.type,
    );
  }

  factory ScanReference.fromJson(Map<String, dynamic> json) {
    return ScanReference(
      scanId: json['scanId'] as String? ?? '',
      ownerUid: json['ownerUid'] as String? ?? '',
      type: json['type'] as String? ?? '',
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'scanId': scanId,
      'ownerUid': ownerUid,
      'type': type,
    };
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ScanReference &&
          runtimeType == other.runtimeType &&
          scanId == other.scanId &&
          ownerUid == other.ownerUid &&
          type == other.type;

  @override
  int get hashCode => scanId.hashCode ^ ownerUid.hashCode ^ type.hashCode;
}
