import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:dori_dock/core/chat_models.dart';
import 'package:dori_dock/core/theme/dock_theme.dart';

void main() {
  group('DockColors semantic mapping', () {
    test('light and dark palettes match Apple system colors and status tints', () {
      const light = DockColors.light;
      const dark = DockColors.dark;

      expect(light.accent, const Color(0xFF007AFF));
      expect(dark.accent, const Color(0xFF0A84FF));

      expect(light.statusTint(ChatThreadStatus.working), light.working);
      expect(light.statusTint(ChatThreadStatus.waiting), light.waiting);
      expect(light.statusTint(ChatThreadStatus.done), light.done);
      expect(
        light.statusTint(ChatThreadStatus.working, isCustom: true),
        light.customStatus,
      );

      expect(dark.statusTint(ChatThreadStatus.working), dark.working);
      expect(dark.statusTint(ChatThreadStatus.waiting), dark.waiting);
      expect(dark.statusTint(ChatThreadStatus.done), dark.done);
      expect(
        dark.statusTint(ChatThreadStatus.done, isCustom: true),
        dark.customStatus,
      );

      expect(light.slack, const Color(0xFF5856D6));
      expect(dark.slack, const Color(0xFF5E5CE6));
      expect(light.ownerMention, const Color(0xFF30B0C7));
      expect(dark.ownerMention, const Color(0xFF64D2FF));
      expect(light.error, const Color(0xFFFF3B30));
      expect(dark.error, const Color(0xFFFF453A));

      expect(light.composerFocusedBorder.a, closeTo(0.6, 0.01));
      expect(light.composerUnfocusedBorder.a, closeTo(0.25, 0.01));
    });

    test('DockTheme registers DockColors and DockTypography extensions', () {
      final lightTheme = DockTheme.light();
      final darkTheme = DockTheme.dark();

      expect(lightTheme.extension<DockColors>(), DockColors.light);
      expect(darkTheme.extension<DockColors>(), DockColors.dark);
      expect(lightTheme.extension<DockTypography>(), isNotNull);
      expect(darkTheme.extension<DockTypography>(), isNotNull);

      expect(lightTheme.colorScheme.primary, DockColors.light.accent);
      expect(darkTheme.colorScheme.primary, DockColors.dark.accent);
    });
  });
}
