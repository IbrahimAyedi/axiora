import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/document_scan.dart';
import '../providers/app_session_provider.dart';
import '../services/constat_evidence_service.dart';
import 'auth_aware_image.dart';

/// Original evidence is resolved with the current account on every mount.
/// Changing accounts destroys the future and any previously displayed bytes.
class ConstatEvidenceImage extends ConsumerWidget {
  const ConstatEvidenceImage({
    super.key,
    required this.scan,
    this.fit = BoxFit.cover,
  });
  final DocumentScan scan;
  final BoxFit fit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final uid = ref.watch(
      appSessionProvider.select((session) => session.currentUser.id),
    );
    if (uid.isEmpty) return const _Unavailable();
    if (scan.evidence != null) {
      return _ResolvedOriginal(
        key: ValueKey(
          '$uid:${scan.userId}:${scan.id}:${scan.evidence!.sha256}',
        ),
        scan: scan,
        fit: fit,
      );
    }
    final local = scan.localFilePath;
    if (uid == scan.userId &&
        local != null &&
        local.isNotEmpty &&
        File(local).existsSync()) {
      return Image.file(
        File(local),
        fit: fit,
        errorBuilder: (_, _, _) => const _Unavailable(),
      );
    }
    final url = scan.fileUrl ?? scan.thumbnailUrl;
    if (url == null || url.isEmpty) return const _Unavailable();
    return AuthAwareImage(
      key: ValueKey('$uid:$url'),
      url: url,
      fit: fit,
      errorBuilder: (_, _, _) => const _Unavailable(),
    );
  }
}

class _ResolvedOriginal extends ConsumerStatefulWidget {
  const _ResolvedOriginal({super.key, required this.scan, required this.fit});
  final DocumentScan scan;
  final BoxFit fit;
  @override
  ConsumerState<_ResolvedOriginal> createState() => _ResolvedOriginalState();
}

class _ResolvedOriginalState extends ConsumerState<_ResolvedOriginal> {
  late final Future<Uint8List> bytes = ref
      .read(constatEvidenceServiceProvider)
      .read(widget.scan);
  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List>(
    future: bytes,
    builder: (context, snapshot) {
      if (snapshot.hasError) return const _Unavailable();
      if (!snapshot.hasData) {
        return const Center(child: CircularProgressIndicator(strokeWidth: 2));
      }
      return Image.memory(
        snapshot.data!,
        fit: widget.fit,
        errorBuilder: (_, _, _) => const _Unavailable(),
      );
    },
  );
}

class _Unavailable extends StatelessWidget {
  const _Unavailable();
  @override
  Widget build(BuildContext context) =>
      const Center(child: Icon(Icons.broken_image_outlined));
}
