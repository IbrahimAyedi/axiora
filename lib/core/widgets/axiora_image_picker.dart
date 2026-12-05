import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

const _albumChannel = MethodChannel('axiora/demo_album');

class AxioraImagePicker {
  final _systemPicker = ImagePicker();
  bool _isPickingDemoPhoto = false;

  Future<XFile?> pickImage(
    BuildContext context, {
    required ImageSource source,
    int? imageQuality,
  }) async {
    if (kIsWeb ||
        defaultTargetPlatform != TargetPlatform.android ||
        source != ImageSource.gallery) {
      return _systemPicker.pickImage(
        source: source,
        imageQuality: imageQuality,
      );
    }

    if (_isPickingDemoPhoto || !context.mounted) return null;
    _isPickingDemoPhoto = true;
    try {
      final path = await Navigator.of(context).push<String>(
        MaterialPageRoute(builder: (_) => const _DemoAlbumScreen()),
      );
      return path == null ? null : XFile(path);
    } finally {
      _isPickingDemoPhoto = false;
    }
  }
}

class _DemoAlbumScreen extends StatefulWidget {
  const _DemoAlbumScreen();

  @override
  State<_DemoAlbumScreen> createState() => _DemoAlbumScreenState();
}

class _DemoAlbumScreenState extends State<_DemoAlbumScreen> {
  List<Map<String, String>> _photos = const [];
  bool _busy = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _run(_loadPhotos);
  }

  Future<void> _loadPhotos() async {
    final photos = await _albumChannel.invokeListMethod<Map>('listPhotos');
    _photos =
        photos?.map(Map<String, String>.from).toList(growable: false) ??
        const [];
  }

  Future<void> _selectPhoto(String id) async {
    await _run(() async {
      final path = await _albumChannel.invokeMethod<String>('readPhoto', {
        'id': id,
      });
      if (mounted &&
          path != null &&
          ModalRoute.of(context)?.isCurrent == true) {
        Navigator.of(context).pop(path);
      }
    });
  }

  Future<void> _run(Future<void> Function() action) async {
    if (!mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on PlatformException catch (error) {
      _error = switch (error.code) {
        'folder_unreadable' =>
          'L’accès en lecture à Pictures/demo est indisponible.',
        'photo_unreadable' => 'Cette photo ne peut plus être ouverte.',
        _ => 'Impossible de lire l’album demo.',
      };
    } on MissingPluginException {
      _error = 'Impossible de lire l’album demo.';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final photos = _photos;
    return Scaffold(
      appBar: AppBar(title: const Text('Album demo')),
      body: SafeArea(
        child: _busy
            ? const Center(child: CircularProgressIndicator())
            : Column(
                children: [
                  if (_error case final error?)
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(error, textAlign: TextAlign.center),
                    ),
                  if (photos.isEmpty && _error == null)
                    const Expanded(
                      child: Center(
                        child: Text('Aucune photo dans l’album demo.'),
                      ),
                    )
                  else if (photos.isNotEmpty)
                    Expanded(
                      child: GridView.builder(
                        padding: const EdgeInsets.all(16),
                        gridDelegate:
                            const SliverGridDelegateWithMaxCrossAxisExtent(
                              maxCrossAxisExtent: 180,
                              mainAxisSpacing: 12,
                              crossAxisSpacing: 12,
                            ),
                        itemCount: photos.length,
                        itemBuilder: (_, index) {
                          final photo = photos[index];
                          final id = photo['id']!;
                          return _DemoPhotoTile(
                            key: ValueKey(id),
                            id: id,
                            name: photo['name']!,
                            onTap: () => _selectPhoto(id),
                          );
                        },
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}

class _DemoPhotoTile extends StatefulWidget {
  const _DemoPhotoTile({
    super.key,
    required this.id,
    required this.name,
    required this.onTap,
  });

  final String id;
  final String name;
  final VoidCallback onTap;

  @override
  State<_DemoPhotoTile> createState() => _DemoPhotoTileState();
}

class _DemoPhotoTileState extends State<_DemoPhotoTile> {
  late final _thumbnail = _albumChannel.invokeMethod<Uint8List>('thumbnail', {
    'id': widget.id,
  });

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        GridTile(
          footer: GridTileBar(
            backgroundColor: Colors.black54,
            title: ExcludeSemantics(child: Text(widget.name)),
          ),
          child: FutureBuilder<Uint8List?>(
            future: _thumbnail,
            builder: (_, snapshot) {
              const placeholder = Center(child: Icon(Icons.image_outlined));
              final bytes = snapshot.data;
              if (bytes == null) return placeholder;
              return Image.memory(
                bytes,
                fit: BoxFit.cover,
                excludeFromSemantics: true,
                errorBuilder: (_, _, _) => placeholder,
              );
            },
          ),
        ),
        Semantics(
          label: widget.name,
          button: true,
          child: Material(
            color: Colors.transparent,
            child: InkWell(onTap: widget.onTap),
          ),
        ),
      ],
    );
  }
}
