import 'package:dori_dock/features/thread/attachment_opener.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final (mime, expected) in const [
    ('text/plain; charset=utf-8', 'text/plain'),
    ('text/html;charset=UTF-8', 'text/html'),
    ('image/png', 'image/png'),
    (' Text/PLAIN ; charset=utf-8; format=flowed', 'text/plain'),
    ('', null),
    (' ; charset=utf-8', null),
  ]) {
    test('opens "$mime" with ${expected ?? 'extension fallback'}', () {
      expect(PlatformAttachmentOpener.mediaTypeForOpen(mime), expected);
    });
  }
}
