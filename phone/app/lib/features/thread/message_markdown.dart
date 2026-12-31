import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

/// One run of inline Markdown text with its emphasis and link.
@immutable
class MarkdownRun {
  const MarkdownRun(
    this.text, {
    this.bold = false,
    this.italic = false,
    this.code = false,
    this.link,
  });

  final String text;
  final bool bold;
  final bool italic;
  final bool code;
  final String? link;

  @override
  bool operator ==(Object other) =>
      other is MarkdownRun &&
      other.text == text &&
      other.bold == bold &&
      other.italic == italic &&
      other.code == code &&
      other.link == link;

  @override
  int get hashCode => Object.hash(text, bold, italic, code, link);

  @override
  String toString() =>
      'MarkdownRun(${[text, if (bold) 'bold', if (italic) 'italic', if (code) 'code', if (link != null) link].join(', ')})';
}

/// Parses the inline Markdown that macOS `MessageText` shows: **bold**,
/// *italic*, `code`, [links](url), `<autolinks>` and bare web links.
///
/// Every "~" stays as written and nothing is struck through, as with the Mac's
/// `DroppedTildes`. With [webLinksOnly], as for Slack text, only http and https
/// links are kept and other link labels show as plain text.
List<MarkdownRun> parseInlineMarkdown(
  String source, {
  bool webLinksOnly = false,
}) {
  final runs = <MarkdownRun>[];
  _MarkdownParser(source, webLinksOnly, runs).parse(
    0,
    source.length,
    const _Style(),
  );
  return _merge(runs);
}

/// Joins neighboring runs that look the same.
List<MarkdownRun> _merge(List<MarkdownRun> runs) {
  final merged = <MarkdownRun>[];
  for (final run in runs) {
    if (run.text.isEmpty) continue;
    final last = merged.isEmpty ? null : merged.last;
    if (last != null &&
        last.bold == run.bold &&
        last.italic == run.italic &&
        last.code == run.code &&
        last.link == run.link) {
      merged[merged.length - 1] = MarkdownRun(
        last.text + run.text,
        bold: run.bold,
        italic: run.italic,
        code: run.code,
        link: run.link,
      );
    } else {
      merged.add(run);
    }
  }
  return merged;
}

@immutable
class _Style {
  const _Style({this.bold = false, this.italic = false, this.link});

  final bool bold;
  final bool italic;
  final String? link;

  _Style copyWith({bool? bold, bool? italic, String? link}) => _Style(
    bold: bold ?? this.bold,
    italic: italic ?? this.italic,
    link: link ?? this.link,
  );
}

class _MarkdownParser {
  _MarkdownParser(this.source, this.webLinksOnly, this.runs);

  final String source;
  final bool webLinksOnly;
  final List<MarkdownRun> runs;

  static final RegExp _bareLink = RegExp(
    r'''(?:https?://|www\.)[^\s<>"]+''',
    caseSensitive: false,
  );
  static final RegExp _autolink = RegExp(
    r'<((?:https?|mailto):[^\s<>]+)>',
    caseSensitive: false,
  );
  static const String _punctuation = r'''!"#$%&'()*+,-./:;<=>?@[\]^_`{|}~''';

  /// Parses `source[start, end)` into [runs] with [style].
  void parse(int start, int end, _Style style) {
    final plain = StringBuffer();
    void flush() {
      _addPlain(plain.toString(), style);
      plain.clear();
    }

    var i = start;
    while (i < end) {
      final char = source[i];
      if (char == r'\' &&
          i + 1 < end &&
          _punctuation.contains(source[i + 1])) {
        plain.write(source[i + 1]);
        i += 2;
        continue;
      }
      if (char == '`') {
        final code = _codeSpan(i, end);
        if (code != null) {
          flush();
          runs.add(
            MarkdownRun(
              code.text,
              bold: style.bold,
              italic: style.italic,
              code: true,
              link: style.link,
            ),
          );
          i = code.end;
          continue;
        }
        // An unmatched run of backticks shows as written.
        final run = _runLength(i, end, '`');
        plain.write(source.substring(i, i + run));
        i += run;
        continue;
      }
      if (char == '*' || char == '_') {
        final emphasis = _emphasis(i, end);
        if (emphasis != null) {
          flush();
          parse(
            emphasis.contentStart,
            emphasis.contentEnd,
            emphasis.strong
                ? style.copyWith(bold: true)
                : style.copyWith(italic: true),
          );
          i = emphasis.end;
          continue;
        }
        // One delimiter shows as written; the rest may still open emphasis.
        plain.write(char);
        i += 1;
        continue;
      }
      if (char == '[' && style.link == null) {
        final link = _inlineLink(i, end);
        if (link != null) {
          flush();
          parse(
            link.labelStart,
            link.labelEnd,
            _allows(link.url) ? style.copyWith(link: link.url) : style,
          );
          i = link.end;
          continue;
        }
      }
      if (char == '<' && style.link == null) {
        final match = _autolink.matchAsPrefix(source, i);
        if (match != null && match.end <= end) {
          flush();
          final url = match.group(1)!;
          runs.add(
            MarkdownRun(
              url,
              bold: style.bold,
              italic: style.italic,
              link: _allows(url) ? url : null,
            ),
          );
          i = match.end;
          continue;
        }
      }
      plain.write(char);
      i += 1;
    }
    flush();
  }

  bool _allows(String url) {
    final scheme = Uri.tryParse(url)?.scheme.toLowerCase();
    if (scheme == null || scheme.isEmpty) return false;
    return !webLinksOnly || scheme == 'http' || scheme == 'https';
  }

  /// Adds plain text, turning bare web addresses outside a link into links.
  void _addPlain(String text, _Style style) {
    if (text.isEmpty) return;
    if (style.link != null) {
      runs.add(
        MarkdownRun(
          text,
          bold: style.bold,
          italic: style.italic,
          link: style.link,
        ),
      );
      return;
    }
    var last = 0;
    for (final match in _bareLink.allMatches(text)) {
      // A bare link starts a word.
      if (match.start > 0 && !_isBoundary(text[match.start - 1])) continue;
      final shown = _trimTrailing(match.group(0)!);
      if (shown.contains('://') && shown.endsWith('://')) continue;
      runs.add(
        MarkdownRun(
          text.substring(last, match.start),
          bold: style.bold,
          italic: style.italic,
        ),
      );
      final url = shown.toLowerCase().startsWith('www.')
          ? 'https://$shown'
          : shown;
      runs.add(
        MarkdownRun(shown, bold: style.bold, italic: style.italic, link: url),
      );
      last = match.start + shown.length;
    }
    runs.add(
      MarkdownRun(
        text.substring(last),
        bold: style.bold,
        italic: style.italic,
      ),
    );
  }

  static bool _isBoundary(String char) =>
      char.trim().isEmpty || '([{"\'*_'.contains(char);

  /// Drops sentence punctuation after a bare link, and a closing parenthesis
  /// the link does not open.
  static String _trimTrailing(String link) {
    var end = link.length;
    while (end > 0) {
      final char = link[end - 1];
      if ('.,:;!?\'"*_'.contains(char)) {
        end -= 1;
      } else if (char == ')' &&
          '('.allMatches(link.substring(0, end)).length <
              ')'.allMatches(link.substring(0, end)).length) {
        end -= 1;
      } else {
        break;
      }
    }
    return link.substring(0, end);
  }

  int _runLength(int i, int end, String char) {
    var j = i;
    while (j < end && source[j] == char) {
      j += 1;
    }
    return j - i;
  }

  ({String text, int end})? _codeSpan(int i, int end) {
    final ticks = _runLength(i, end, '`');
    var j = i + ticks;
    while (j < end) {
      if (source[j] != '`') {
        j += 1;
        continue;
      }
      final run = _runLength(j, end, '`');
      if (run == ticks) {
        var text = source.substring(i + ticks, j);
        if (text.length > 1 &&
            text.startsWith(' ') &&
            text.endsWith(' ') &&
            text.trim().isNotEmpty) {
          text = text.substring(1, text.length - 1);
        }
        return (text: text, end: j + run);
      }
      j += run;
    }
    return null;
  }

  bool _isWordChar(int index) {
    if (index < 0 || index >= source.length) return false;
    return RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(source[index]);
  }

  bool _isSpace(int index) =>
      index < 0 || index >= source.length || source[index].trim().isEmpty;

  /// Emphasis opening at [i]: `**strong**`, `__strong__`, `*em*` or `_em_`.
  /// A run of two or more delimiters opens strong emphasis.
  ({bool strong, int contentStart, int contentEnd, int end})? _emphasis(
    int i,
    int end,
  ) {
    final char = source[i];
    final width = _runLength(i, end, char) >= 2 ? 2 : 1;
    final contentStart = i + width;
    if (contentStart >= end || _isSpace(contentStart)) return null;
    // Underscores inside a word, as in snake_case, stay as written.
    if (char == '_' && _isWordChar(i - 1)) return null;
    final close = _closer(contentStart, end, char, width);
    if (close == null) return null;
    return (
      strong: width == 2,
      contentStart: contentStart,
      contentEnd: close,
      end: close + width,
    );
  }

  /// The start of the [width] delimiters that close emphasis whose content
  /// starts at [from], skipping code, links and emphasis nested inside.
  int? _closer(int from, int end, String char, int width) {
    var j = from;
    while (j < end) {
      final c = source[j];
      if (c == r'\') {
        j += 2;
        continue;
      }
      if (c == '`') {
        j = _codeSpan(j, end)?.end ?? j + _runLength(j, end, '`');
        continue;
      }
      if (c == '[') {
        final link = _inlineLink(j, end);
        if (link != null) {
          j = link.end;
          continue;
        }
      }
      if (c != char) {
        j += 1;
        continue;
      }
      final run = _runLength(j, end, char);
      final closes =
          j > from &&
          !_isSpace(j - 1) &&
          !(char == '_' && _isWordChar(j + run));
      // A longer run, as in "*a **b***", closes this emphasis with its end.
      if (closes && (run == width || run >= 3)) return j + run - width;
      // Emphasis of the other width opens inside: skip past its closer.
      final nestedWidth = run >= 2 ? 2 : 1;
      if (nestedWidth != width && !_isSpace(j + nestedWidth)) {
        final nested = _closer(j + nestedWidth, end, char, nestedWidth);
        if (nested != null) {
          j = nested + nestedWidth;
          continue;
        }
      }
      j += run;
    }
    return null;
  }

  /// `[label](url)` opening at [i], with an optional title after the url.
  ({int labelStart, int labelEnd, String url, int end})? _inlineLink(
    int i,
    int end,
  ) {
    var depth = 0;
    var j = i;
    int? close;
    while (j < end) {
      final c = source[j];
      if (c == r'\') {
        j += 2;
        continue;
      }
      if (c == '`') {
        final code = _codeSpan(j, end);
        if (code != null) {
          j = code.end;
          continue;
        }
      }
      if (c == '[') depth += 1;
      if (c == ']') {
        depth -= 1;
        if (depth == 0) {
          close = j;
          break;
        }
      }
      j += 1;
    }
    if (close == null || close + 1 >= end || source[close + 1] != '(') {
      return null;
    }
    var k = close + 2;
    var parens = 0;
    final target = StringBuffer();
    while (k < end) {
      final c = source[k];
      if (c == '(') parens += 1;
      if (c == ')') {
        if (parens == 0) break;
        parens -= 1;
      }
      target.write(c);
      k += 1;
    }
    if (k >= end) return null;
    final parts = target.toString().trim().split(RegExp(r'\s+'));
    var url = parts.first;
    if (url.startsWith('<') && url.endsWith('>')) {
      url = url.substring(1, url.length - 1);
    }
    if (url.isEmpty) return null;
    return (labelStart: i + 1, labelEnd: close, url: url, end: k + 1);
  }
}

/// Message text with inline Markdown, selectable like the plain text it
/// replaces. Links open through [onOpenUrl].
class MarkdownMessageText extends StatefulWidget {
  const MarkdownMessageText({
    super.key,
    required this.text,
    required this.style,
    required this.linkColor,
    required this.onOpenUrl,
    this.webLinksOnly = false,
  });

  final String text;
  final TextStyle style;
  final Color linkColor;
  final Future<void> Function(String url) onOpenUrl;
  final bool webLinksOnly;

  @override
  State<MarkdownMessageText> createState() => _MarkdownMessageTextState();
}

class _MarkdownMessageTextState extends State<MarkdownMessageText> {
  late List<MarkdownRun> _runs;
  final List<TapGestureRecognizer> _recognizers = <TapGestureRecognizer>[];

  @override
  void initState() {
    super.initState();
    _runs = parseInlineMarkdown(
      widget.text,
      webLinksOnly: widget.webLinksOnly,
    );
  }

  @override
  void didUpdateWidget(covariant MarkdownMessageText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text ||
        oldWidget.webLinksOnly != widget.webLinksOnly) {
      _runs = parseInlineMarkdown(
        widget.text,
        webLinksOnly: widget.webLinksOnly,
      );
    }
  }

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  void _disposeRecognizers() {
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    _recognizers.clear();
  }

  @override
  Widget build(BuildContext context) {
    _disposeRecognizers();
    final base = widget.style;
    // A link colored like the text needs another mark, as on the Mac.
    final underlineLinks = widget.linkColor == base.color;
    return SelectableText.rich(
      TextSpan(
        children: [
          for (final run in _runs) _span(run, base, underlineLinks),
        ],
      ),
      style: base,
    );
  }

  TextSpan _span(MarkdownRun run, TextStyle base, bool underlineLinks) {
    var style = base.copyWith(
      fontWeight: run.bold ? FontWeight.w700 : null,
      fontStyle: run.italic ? FontStyle.italic : null,
      fontFamily: run.code ? 'Menlo' : null,
      fontFamilyFallback: run.code
          ? const ['SF Mono', 'Roboto Mono', 'Courier', 'monospace']
          : null,
    );
    final link = run.link;
    if (link == null) return TextSpan(text: run.text, style: style);
    style = style.copyWith(
      color: widget.linkColor,
      decoration: underlineLinks ? TextDecoration.underline : null,
      decorationColor: widget.linkColor,
    );
    final recognizer = TapGestureRecognizer()
      ..onTap = () => widget.onOpenUrl(link);
    _recognizers.add(recognizer);
    return TextSpan(
      text: run.text,
      style: style,
      recognizer: recognizer,
      semanticsLabel: run.text,
    );
  }
}
