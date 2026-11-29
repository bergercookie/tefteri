"""Markdown to the HTML that a Trilium text note keeps.

A text note of Trilium holds HTML. The person writes Markdown in tefteri, so the text is turned
into HTML before it goes into the note, and the formatting stays: headings, bold and italic,
lists, quotes, code, links, tables and line breaks.

Two choices keep the note as the person wrote it:

- A single line break is a line break (``<br>``). In plain Markdown a single line break joins the
  two lines, and a note that is typed line by line would lose its lines.
- HTML that is typed into the text is not HTML: it is shown as text. A note then cannot carry a
  script or a stray tag into Trilium. A link to ``javascript:`` is not made a link.
"""

from markdown_it import MarkdownIt

_MARKDOWN = MarkdownIt("commonmark", {"html": False, "breaks": True, "linkify": True}).enable(
    ["table", "strikethrough", "linkify"]
)


def markdown_to_html(text: str) -> str:
    """Return the HTML of the Markdown ``text``, with no newline at the end.

    An empty text, or a text of spaces and line breaks only, gives an empty string.
    """
    if not text.strip():
        return ""
    html: str = _MARKDOWN.render(text)
    return html.strip()
