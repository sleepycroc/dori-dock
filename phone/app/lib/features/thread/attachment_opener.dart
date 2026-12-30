import 'dart:io';

import 'package:open_filex/open_filex.dart';
import 'package:url_launcher/url_launcher.dart';

abstract interface class AttachmentOpener {
  Future<void> openFile(File file, {required String mimeType});
  Future<bool> openUrl(Uri uri);
}

class PlatformAttachmentOpener implements AttachmentOpener {
  const PlatformAttachmentOpener();

  static String? mediaTypeForOpen(String mimeType) {
    final mediaType = mimeType.split(';').first.trim().toLowerCase();
    return mediaType.isEmpty ? null : mediaType;
  }

  @override
  Future<void> openFile(File file, {required String mimeType}) async {
    final result = await OpenFilex.open(
      file.path,
      type: mediaTypeForOpen(mimeType),
    );
    if (result.type != ResultType.done) {
      throw StateError(result.message);
    }
  }

  @override
  Future<bool> openUrl(Uri uri) {
    return launchUrl(uri, mode: LaunchMode.externalApplication);
  }
}
