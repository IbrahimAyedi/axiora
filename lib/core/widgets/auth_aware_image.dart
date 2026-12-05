import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../network/local_ai_client.dart';
import '../services/local_backend.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../network/ai_dio_factory.dart';
import '../network/authenticated_image_cache.dart';

/// Displays a remote image by fetching its BYTES through an
/// authentication-aware Dio client ([AiAuthInterceptor]).
///
/// Firebase bearer tokens are attached only to the EXACT configured Axiora AI
/// backend origins; third-party image hosts (Cloudinary, ...) never receive
/// them.
///
/// Use this INSTEAD of [Image.network] for any URL that may point at the
/// protected AI result route (`/api/results/...`), which requires
/// Authorization headers that plain network images cannot provide.
class AuthAwareImage extends ConsumerStatefulWidget {
  const AuthAwareImage({
    super.key,
    required this.url,
    this.fit,
    this.loadingBuilder,
    this.errorBuilder,
    @visibleForTesting this.dioOverride,
  });

  final String url;
  final BoxFit? fit;
  final Widget Function(BuildContext context, Widget child)? loadingBuilder;
  final Widget Function(BuildContext, Object, StackTrace?)? errorBuilder;

  /// Test seam ONLY: replaces the production [AiDio] client. The state will
  /// never close an injected Dio. Production default remains [AiDio.create].
  final Dio? dioOverride;

  @override
  ConsumerState<AuthAwareImage> createState() => _AuthAwareImageState();
}

class _AuthAwareImageState extends ConsumerState<AuthAwareImage> {
  Dio? _ownedDio;
  late Future<Uint8List> _bytes = _startFetch();

  Dio get _dio => widget.dioOverride ?? (_ownedDio ??= LocalBackendConfig.enabled
      ? createLocalAiClient(ref.read(localBackendProvider)) : AiDio.create());

  Future<Uint8List> _startFetch() async {
    final cached = AuthenticatedImageCache.get(widget.url);
    if (cached != null) return cached;

    final response = await _dio.get<List<int>>(
      widget.url,
      options: Options(responseType: ResponseType.bytes),
    );
    final data = response.data;
    if (data == null || data.isEmpty) {
      throw StateError('Empty image response');
    }
    return Uint8List.fromList(data);
  }

  @override
  void didUpdateWidget(covariant AuthAwareImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      // URL changed while the State is reused: start a NEW fetch for the new
      // URL. FutureBuilder is bound to the current future only, so a stale
      // completion from the previous URL can never replace the new result.
      setState(() {
        _bytes = _startFetch();
      });
    }
  }

  @override
  void dispose() {
    _ownedDio?.close(force: true);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List>(
      future: _bytes,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          if (widget.loadingBuilder != null) {
            return widget.loadingBuilder!(context, const SizedBox.shrink());
          }
          return const SizedBox.expand(
            child: ColoredBox(
              color: Colors.black12,
              child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
            ),
          );
        }
        if (snapshot.hasError) {
          final errorBuilder = widget.errorBuilder;
          if (errorBuilder != null) {
            return errorBuilder(context, snapshot.error!, snapshot.stackTrace);
          }
          return const SizedBox.expand(
            child: ColoredBox(
              color: Colors.black12,
              child: Center(child: Icon(Icons.broken_image_outlined)),
            ),
          );
        }
        return Image.memory(
          snapshot.data!,
          fit: widget.fit,
          gaplessPlayback: true,
        );
      },
    );
  }
}
