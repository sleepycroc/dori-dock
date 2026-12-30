import 'dart:async';
import 'dart:typed_data';

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:material_ui/material_ui.dart';

import '../../core/api_client.dart';
import '../../core/chat_models.dart';
import '../../core/pairing_state.dart';
import '../../core/theme/dock_theme.dart';

class NumberedFileSegment {
  const NumberedFileSegment({
    required this.blob,
    required this.kind,
    required this.token,
  });

  final BlobMetadata blob;
  final ChatAttachmentKind kind;
  final String token;
}

class FileSegmentView extends StatelessWidget {
  const FileSegmentView({
    super.key,
    required this.numbered,
    required this.apiClient,
    required this.chipBackground,
    required this.chipForeground,
    required this.onTap,
  });

  final NumberedFileSegment numbered;
  final BridgeApiClient apiClient;
  final Color chipBackground;
  final Color chipForeground;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final type = context.dockTypography;
    final icon = switch (numbered.kind) {
      ChatAttachmentKind.image => CupertinoIcons.photo,
      ChatAttachmentKind.video => Icons.videocam_outlined,
      ChatAttachmentKind.file => CupertinoIcons.paperclip,
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (numbered.kind == ChatAttachmentKind.image) ...[
          GestureDetector(
            key: Key('image_thumbnail_${numbered.blob.sha256}'),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                fullscreenDialog: true,
                builder: (_) => BlobImageViewer(
                  apiClient: apiClient,
                  blob: numbered.blob,
                  onOpenExternally: onTap,
                ),
              ),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: _InlineBlobImageThumbnail(
                apiClient: apiClient,
                blob: numbered.blob,
              ),
            ),
          ),
          const SizedBox(height: 6),
        ],
        Material(
          color: chipBackground,
          borderRadius: BorderRadius.circular(DockMetrics.tokenRadius),
          child: InkWell(
            key: Key('file_token_${numbered.blob.sha256}'),
            borderRadius: BorderRadius.circular(DockMetrics.tokenRadius),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 15, color: chipForeground),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      '${numbered.token} ${numbered.blob.name}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: type.callout.copyWith(
                        color: chipForeground,
                        fontWeight: FontWeight.w500,
                        decoration: TextDecoration.underline,
                        decorationColor: chipForeground,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Image bytes by blob hash, shared by thumbnails and the viewer.
final Map<String, Uint8List> _imageBytesCache = <String, Uint8List>{};

Future<Uint8List> _loadImageBytes(
  BridgeApiClient apiClient,
  BlobMetadata blob,
) async {
  final cached = _imageBytesCache[blob.sha256];
  if (cached != null) return cached;
  final data = await apiClient.downloadBlobBytes(blob.sha256);
  _imageBytesCache[blob.sha256] = data;
  return data;
}

class _InlineBlobImageThumbnail extends StatefulWidget {
  const _InlineBlobImageThumbnail({
    required this.apiClient,
    required this.blob,
  });

  final BridgeApiClient apiClient;
  final BlobMetadata blob;

  @override
  State<_InlineBlobImageThumbnail> createState() =>
      _InlineBlobImageThumbnailState();
}

class _InlineBlobImageThumbnailState extends State<_InlineBlobImageThumbnail> {
  Uint8List? _bytes;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    final cached = _imageBytesCache[widget.blob.sha256];
    if (cached != null) {
      _bytes = cached;
    } else {
      unawaited(_load());
    }
  }

  @override
  void didUpdateWidget(covariant _InlineBlobImageThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.blob.sha256 != widget.blob.sha256) {
      final cached = _imageBytesCache[widget.blob.sha256];
      setState(() {
        _bytes = cached;
        _failed = false;
      });
      if (cached == null) {
        unawaited(_load());
      }
    }
  }

  Future<void> _load() async {
    try {
      final data = await _loadImageBytes(widget.apiClient, widget.blob);
      if (mounted) {
        setState(() {
          _bytes = data;
        });
      }
    } on Object {
      if (mounted) {
        setState(() {
          _failed = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.dockColors;
    final data = _bytes;
    if (data != null) {
      return Image.memory(
        data,
        width: 220,
        height: 140,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) =>
            _placeholder(colors, CupertinoIcons.exclamationmark_triangle),
      );
    }
    if (_failed) {
      return _placeholder(colors, CupertinoIcons.photo);
    }
    return Container(
      width: 220,
      height: 140,
      color: colors.tertiaryFill,
      alignment: Alignment.center,
      child: const SizedBox(
        width: 20,
        height: 20,
        child: CircularProgressIndicator(strokeWidth: 2),
      ),
    );
  }

  Widget _placeholder(DockColors colors, IconData icon) {
    return Container(
      width: 220,
      height: 100,
      color: colors.tertiaryFill,
      alignment: Alignment.center,
      child: Icon(icon, color: colors.secondaryLabel),
    );
  }
}

/// Full-screen image with pinch zoom, opened from an inline thumbnail.
class BlobImageViewer extends StatefulWidget {
  const BlobImageViewer({
    super.key,
    required this.apiClient,
    required this.blob,
    required this.onOpenExternally,
  });

  final BridgeApiClient apiClient;
  final BlobMetadata blob;
  final VoidCallback onOpenExternally;

  @override
  State<BlobImageViewer> createState() => _BlobImageViewerState();
}

class _BlobImageViewerState extends State<BlobImageViewer> {
  final TransformationController _transformation = TransformationController();
  late final Future<Uint8List> _bytes = _loadImageBytes(
    widget.apiClient,
    widget.blob,
  );

  @override
  void dispose() {
    _transformation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final type = context.dockTypography;
    const foreground = Colors.white;
    return Scaffold(
      key: const Key('image_viewer'),
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: foreground,
        leading: IconButton(
          key: const Key('image_viewer_close'),
          tooltip: 'Close',
          onPressed: () => Navigator.of(context).pop(),
          icon: const Icon(CupertinoIcons.xmark, size: 20),
        ),
        title: Text(
          widget.blob.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: type.headline.copyWith(color: foreground),
        ),
        actions: [
          IconButton(
            key: const Key('image_viewer_open'),
            tooltip: 'Open in another app',
            onPressed: widget.onOpenExternally,
            icon: const Icon(CupertinoIcons.square_arrow_up, size: 20),
          ),
        ],
      ),
      body: SafeArea(
        child: FutureBuilder<Uint8List>(
          future: _bytes,
          builder: (context, snapshot) {
            final data = snapshot.data;
            if (data != null) {
              return InteractiveViewer(
                key: const Key('image_viewer_zoom'),
                transformationController: _transformation,
                minScale: 1,
                maxScale: 6,
                child: SizedBox.expand(
                  child: Image.memory(data, fit: BoxFit.contain),
                ),
              );
            }
            if (snapshot.hasError) {
              return Center(
                child: Text(
                  'Could not load the image.',
                  style: type.callout.copyWith(color: foreground),
                ),
              );
            }
            return const Center(
              child: CircularProgressIndicator(color: foreground),
            );
          },
        ),
      ),
    );
  }
}
