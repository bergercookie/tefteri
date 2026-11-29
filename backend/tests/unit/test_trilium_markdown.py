"""Markdown becomes the HTML that a Trilium text note keeps."""

from tefteri.adapters.trilium.markdown import markdown_to_html


def test_a_plain_line_is_a_paragraph() -> None:
    assert markdown_to_html("met Sam") == "<p>met Sam</p>"


def test_a_single_line_break_stays_a_line_break() -> None:
    assert markdown_to_html("one\ntwo\nthree") == "<p>one<br />\ntwo<br />\nthree</p>"


def test_a_blank_line_starts_a_new_paragraph() -> None:
    assert markdown_to_html("one\n\ntwo") == "<p>one</p>\n<p>two</p>"


def test_windows_line_ends_work_too() -> None:
    assert markdown_to_html("one\r\ntwo") == "<p>one<br />\ntwo</p>"


def test_emphasis_code_and_strikethrough() -> None:
    html = markdown_to_html("**bold** *italic* `code` ~~gone~~")
    assert html == ("<p><strong>bold</strong> <em>italic</em> <code>code</code> <s>gone</s></p>")


def test_headings_lists_and_quotes() -> None:
    html = markdown_to_html("# Title\n\n- a\n- b\n\n1. one\n2. two\n\n> said")
    assert "<h1>Title</h1>" in html
    assert "<ul>\n<li>a</li>\n<li>b</li>\n</ul>" in html
    assert "<ol>\n<li>one</li>\n<li>two</li>\n</ol>" in html
    assert "<blockquote>\n<p>said</p>\n</blockquote>" in html


def test_a_code_block_keeps_its_lines_and_its_language() -> None:
    html = markdown_to_html("```python\nif x:\n    print(1)\n```")
    assert html == '<pre><code class="language-python">if x:\n    print(1)\n</code></pre>'


def test_links_and_bare_addresses_become_links() -> None:
    html = markdown_to_html("see [the plan](https://example.com/plan) and https://example.org")
    assert '<a href="https://example.com/plan">the plan</a>' in html
    assert '<a href="https://example.org">https://example.org</a>' in html


def test_a_table_is_kept() -> None:
    html = markdown_to_html("| a | b |\n|---|---|\n| 1 | 2 |")
    assert "<table>" in html and "<th>a</th>" in html and "<td>2</td>" in html


def test_typed_html_is_text_and_a_script_link_is_not_a_link() -> None:
    html = markdown_to_html("<script>alert(1)</script> [x](javascript:alert(1)) <b>no</b>")
    assert "<script>" not in html and "<b>" not in html
    assert "&lt;script&gt;" in html and "&lt;b&gt;no&lt;/b&gt;" in html
    assert "href" not in html


def test_text_that_is_only_space_gives_nothing() -> None:
    assert markdown_to_html("") == ""
    assert markdown_to_html("  \n\n \t") == ""


def test_unicode_and_emoji_stay() -> None:
    assert markdown_to_html("καλημέρα ✅ café") == "<p>καλημέρα ✅ café</p>"
