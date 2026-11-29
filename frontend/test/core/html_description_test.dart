import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tefteri/core/html_description.dart';
import 'package:tefteri/core/open_url.dart';

/// The first span in [root] that has a tap recognizer.
TextSpan? _linkSpan(InlineSpan root) {
  if (root is! TextSpan) return null;
  if (root.recognizer != null) return root;
  for (final child in root.children ?? const <InlineSpan>[]) {
    final found = _linkSpan(child);
    if (found != null) return found;
  }
  return null;
}

void main() {
  test('looksLikeHtml tells markup from plain text', () {
    expect(looksLikeHtml('<p>Hi</p>'), isTrue);
    expect(looksLikeHtml('Cover the Q3 numbers.\nAdd the chart.'), isFalse);
    expect(looksLikeHtml('a < b and c > d'), isFalse);
  });

  testWidgets('shows formatted text without tags and opens links',
      (tester) async {
    final opened = <Uri>[];
    await tester.pumpWidget(ProviderScope(
      overrides: [
        openUrlProvider.overrideWithValue((uri) async {
          opened.add(uri);
          return true;
        }),
      ],
      child: const MaterialApp(
        home: Scaffold(
          body: HtmlDescription(
            html: '<p><a href="https://example.com/share/1">'
                'https://example.com/share/1</a></p>'
                '<p>Plan <strong>first</strong>, then <em>ship</em>.<br>'
                'Done &amp; dusted.</p>'
                '<ul><li>one</li><li>two</li></ul>'
                '<p><a href="javascript:alert(1)">unsafe</a></p>',
          ),
        ),
      ),
    ));

    expect(find.textContaining('<p>'), findsNothing);
    expect(find.text('•'), findsNWidgets(2));

    final texts = tester.widgetList<Text>(find.byType(Text)).toList();
    final plain =
        texts.map((t) => t.textSpan?.toPlainText() ?? t.data ?? '').join('|');
    expect(plain, contains('Plan first, then ship.'));
    expect(plain, contains('Done & dusted.'));
    expect(plain, contains('one'));
    expect(plain, contains('unsafe'));

    // Only the http link is clickable; the javascript: one is plain text.
    final links = [
      for (final t in texts)
        if (t.textSpan != null) _linkSpan(t.textSpan!),
    ];
    expect(links.where((s) => s != null), hasLength(1));
    final link = links.firstWhere((s) => s != null)!;
    (link.recognizer! as TapGestureRecognizer).onTap!();
    expect(opened, [Uri.parse('https://example.com/share/1')]);
  });

  group('the HTML that a note written in Markdown becomes', () {
    Future<void> pump(WidgetTester tester, String html) =>
        tester.pumpWidget(ProviderScope(
          child: MaterialApp(
            home: Scaffold(
                body:
                    SingleChildScrollView(child: HtmlDescription(html: html))),
          ),
        ));

    String plain(WidgetTester tester) => tester
        .widgetList<Text>(find.byType(Text))
        .map((t) => t.textSpan?.toPlainText() ?? t.data ?? '')
        .join('|');

    testWidgets('a code block keeps its lines and its spaces', (tester) async {
      await pump(tester,
          '<pre><code class="language-python">if x:\n    print(1)\n</code></pre>');
      expect(find.text('if x:\n    print(1)'), findsOneWidget);
    });

    testWidgets('inline code, strikethrough and bold have their own style',
        (tester) async {
      await pump(tester,
          '<p><code>run()</code> <s>gone</s> <strong>bold</strong></p>');
      final root = tester
          .widgetList<RichText>(find.byType(RichText))
          .map((r) => r.text)
          .whereType<TextSpan>()
          .firstWhere((s) => s.toPlainText().contains('run()'));
      final spans = <TextSpan>[];
      void walk(InlineSpan s) {
        if (s is TextSpan) {
          spans.add(s);
          s.children?.forEach(walk);
        }
      }

      walk(root);
      TextStyle? styleOf(String text) =>
          spans.firstWhere((s) => s.text == text).style;
      expect(styleOf('run()')!.fontFamilyFallback, isNotEmpty);
      expect(styleOf('gone')!.decoration, TextDecoration.lineThrough);
      expect(styleOf('bold')!.fontWeight, FontWeight.w600);
    });

    testWidgets('line breaks, headings, quotes and numbered lists stay',
        (tester) async {
      await pump(
          tester,
          '<h2>Plan</h2><p>one<br />\ntwo</p><blockquote>\n<p>said</p>\n</blockquote>'
          '<ol><li>first</li><li>second</li></ol><hr />');
      final text = plain(tester);
      expect(text, contains('Plan'));
      expect(text, contains('one\ntwo'));
      expect(text, contains('said'));
      expect(find.text('1.'), findsOneWidget);
      expect(find.text('2.'), findsOneWidget);
      expect(find.byType(Divider), findsOneWidget);
    });

    testWidgets('a table shows its cells in rows', (tester) async {
      await pump(tester,
          '<table><thead><tr><th>a</th><th>b</th></tr></thead><tbody><tr><td>1</td><td>2</td></tr></tbody></table>');
      expect(find.byType(Table), findsOneWidget);
      final text = plain(tester);
      for (final cell in ['a', 'b', '1', '2']) {
        expect(text, contains(cell));
      }
    });
  });
}
