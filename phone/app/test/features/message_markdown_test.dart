import 'package:dori_dock/core/chat_models.dart';
import 'package:dori_dock/core/theme/dock_theme.dart';
import 'package:dori_dock/features/thread/message_markdown.dart';
import 'package:dori_dock/features/thread/message_widgets.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/fake_chat_api_client.dart';

void main() {
  group('parseInlineMarkdown', () {
    test('reads bold, italic and code', () {
      expect(parseInlineMarkdown('**bold**, *italic*, _too_ and `a*b`'), [
        const MarkdownRun('bold', bold: true),
        const MarkdownRun(', '),
        const MarkdownRun('italic', italic: true),
        const MarkdownRun(', '),
        const MarkdownRun('too', italic: true),
        const MarkdownRun(' and '),
        const MarkdownRun('a*b', code: true),
      ]);
    });

    test('nests emphasis inside strong text', () {
      expect(parseInlineMarkdown('**very *much* so**'), [
        const MarkdownRun('very ', bold: true),
        const MarkdownRun('much', bold: true, italic: true),
        const MarkdownRun(' so', bold: true),
      ]);
    });

    test('keeps every tilde and strikes nothing through', () {
      for (final text in [
        '~strike~ and ~~double~~',
        'about ~5 minutes',
        '~/Projects/dori',
        '`a ~ b` ~ c',
      ]) {
        final runs = parseInlineMarkdown(text);
        expect(
          runs.map((r) => r.text).join(),
          text.replaceAll('`', ''),
          reason: text,
        );
      }
      expect(parseInlineMarkdown('~~gone~~'), [const MarkdownRun('~~gone~~')]);
    });

    test('reads inline links, autolinks and bare web links', () {
      expect(
        parseInlineMarkdown(
          'See [the docs](https://example.com/a_(b)), '
          '<https://dori.dev> or https://dori.dev/x. Also www.example.com!',
        ),
        [
          const MarkdownRun('See '),
          const MarkdownRun('the docs', link: 'https://example.com/a_(b)'),
          const MarkdownRun(', '),
          const MarkdownRun('https://dori.dev', link: 'https://dori.dev'),
          const MarkdownRun(' or '),
          const MarkdownRun('https://dori.dev/x', link: 'https://dori.dev/x'),
          const MarkdownRun('. Also '),
          const MarkdownRun(
            'www.example.com',
            link: 'https://www.example.com',
          ),
          const MarkdownRun('!'),
        ],
      );
    });

    test('formats a link label', () {
      expect(parseInlineMarkdown('[**bold** link](https://a.dev)'), [
        const MarkdownRun('bold', bold: true, link: 'https://a.dev'),
        const MarkdownRun(' link', link: 'https://a.dev'),
      ]);
    });

    test('leaves text that only looks like markup as written', () {
      for (final text in [
        'snake_case_name',
        '2 * 3 * 4',
        'a ** b',
        'unclosed *star',
        '[not a link] (here)',
        '`unclosed code',
      ]) {
        expect(parseInlineMarkdown(text), [MarkdownRun(text)], reason: text);
      }
      expect(parseInlineMarkdown(r'\*not italic\* and \`tick\`'), [
        const MarkdownRun('*not italic* and `tick`'),
      ]);
    });

    test('keeps only web links for Slack text', () {
      expect(
        parseInlineMarkdown(
          '[a](file:///etc/hosts) [b](https://b.dev)',
          webLinksOnly: true,
        ),
        [
          const MarkdownRun('a '),
          const MarkdownRun('b', link: 'https://b.dev'),
        ],
      );
    });
  });

  group('message text', () {
    Future<List<String>> pumpMessage(
      WidgetTester tester, {
      required ChatMessageRole role,
      required String text,
    }) async {
      final client = await FakeChatApiClient.create();
      addTearDown(client.dispose);
      final opened = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: DockTheme.light(),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: MessageRowWidget(
                message: ChatMessage(
                  id: 'm_1',
                  role: role,
                  source: role == ChatMessageRole.requester ? 'slack' : 'text',
                  createdAt: DateTime.utc(2026, 12, 25, 9),
                  laneKey: null,
                  segments: [TextChatSegment(text)],
                  evidence: const [],
                ),
                apiClient: client,
                onOpenBlob: (_) async {},
                onOpenUrl: (url) async => opened.add(url),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return opened;
    }

    List<InlineSpan> spansOf(WidgetTester tester) => tester
        .widget<SelectableText>(find.byType(SelectableText))
        .textSpan!
        .children!;

    testWidgets('renders Markdown and opens a tapped link', (tester) async {
      final opened = await pumpMessage(
        tester,
        role: ChatMessageRole.dori,
        text: 'Read **this** in [the docs](https://example.com) ~soon~',
      );

      final spans = spansOf(tester).cast<TextSpan>();
      expect(spans.map((s) => s.text).join(), 'Read this in the docs ~soon~');
      final bold = spans.singleWhere((s) => s.text == 'this');
      expect(bold.style!.fontWeight, FontWeight.w700);
      final link = spans.singleWhere((s) => s.text == 'the docs');
      expect(link.style!.color, DockColors.light.accent);
      expect(link.style!.decoration, isNot(TextDecoration.lineThrough));
      for (final span in spans) {
        expect(span.style?.decoration, isNot(TextDecoration.lineThrough));
      }

      final editable = tester.allRenderObjects
          .whereType<RenderEditable>()
          .single;
      final plain = editable.text!.toPlainText();
      final caret = editable.getLocalRectForCaret(
        TextPosition(offset: plain.indexOf('the docs') + 3),
      );
      await tester.tapAt(editable.localToGlobal(caret.center));
      await tester.pumpAndSettle();
      expect(opened, ['https://example.com']);
    });

    testWidgets('underlines links in the owner bubble', (tester) async {
      await pumpMessage(
        tester,
        role: ChatMessageRole.owner,
        text: 'see https://dori.dev',
      );

      final link = spansOf(
        tester,
      ).cast<TextSpan>().singleWhere((s) => s.text == 'https://dori.dev');
      expect(link.style!.color, DockColors.light.onAccent);
      expect(link.style!.decoration, TextDecoration.underline);
    });

    testWidgets('shows Slack requester text as written', (tester) async {
      await pumpMessage(
        tester,
        role: ChatMessageRole.requester,
        text: '**urgent** [click](https://evil.example)',
      );

      expect(
        find.text('**urgent** [click](https://evil.example)'),
        findsOneWidget,
      );
      expect(find.byType(MarkdownMessageText), findsNothing);
    });
  });
}
