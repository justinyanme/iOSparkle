"""Render the Markdown used in the canonical docs, with GFM tables and anchors."""

import re
from html import escape, unescape

CODE = r"`[^`]+?`"
INLINE = re.compile(
    rf"(?P<code>{CODE})"
    rf"|\[(?P<label>(?:{CODE}|[^\[\]])+)\]\((?P<url>[^\s()]+)\)"
    r"|<(?P<autolink>https?://[^<>\s]+)>"
    rf"|\*\*(?P<strong>(?:{CODE}|.)+?)\*\*"
    rf"|\*(?P<emphasis>(?:{CODE}|[^*])+?)\*"
    r"|\\(?P<escaped>[^\w\s])"
)
HEADING = re.compile(r"^ {0,3}(#{1,6})\s+(.+?)(?:\s+#+)?$")
FENCE = re.compile(r"^ {0,3}(`{3,}|~{3,})\s*([\w+-]*)[^\S\n]*$")
LIST_ITEM = re.compile(r"^( {0,3})([-+*]|\d{1,9}[.)])( +)(\S.*)$")
QUOTE = re.compile(r"^ {0,3}> ?(.*)$")
RULE = re.compile(r"^ {0,3}(?:(?:- *){3,}|(?:\* *){3,}|(?:_ *){3,})$")
TABLE_DIVIDER = re.compile(r":?-{3,}:?")
TABLE_PIPE = re.compile(r"(?<!\\)\|")

KEYWORDS = (
    "import from export let const var func function def async await "
    "public private static struct enum interface class case switch if else "
    "guard for in return throw try nil null true false"
).split()
KEYWORD_PATTERN = "(?:" + "|".join(KEYWORDS) + ")"
QUOTED_STRINGS = r""""(?:[^"\\\n]|\\[^\n])*"|'(?:[^'\\\n]|\\[^\n])*'"""
TRIPLE_DOUBLE = r'"""(?:\\[\s\S]|(?!""")[^\\])*"""'
TRIPLE_SINGLE = r"'''(?:\\[\s\S]|(?!''')[^\\])*'''"
TEMPLATE = r"`(?:[^`\\]|\\[\s\S])*`"
JS_REGEXP = re.compile(r"/(?![/*])(?:\\[^\n]|\[(?:\\[^\n]|[^\]\\\n])*\]|[^/\\[\n])+/[dgimsuvy]*")
JS_TOKENS = re.compile(
    rf"(?P<literal>{QUOTED_STRINGS}|{TEMPLATE})"
    r"|(?P<comment>//[^\n]*|/\*[\s\S]*?\*/)"
    r"|(?P<word>[\w$]+)|(?P<operator>=>|\+\+|--|\S)"
)
JS_REGEXP_PREFIX = {
    "(", "[", "{", "=", "=>", ":", ",", ";", "?", "!", "~", "&", "|", "^",
    "+", "-", "*", "/", "%", "<", ">",
    "return", "throw", "case", "yield", "await", "typeof", "void", "delete",
    "in", "of", "instanceof",
}
PATH_LANGUAGES = {"sh", "bash", "nginx", "caddyfile"}
COMMENT_PREFIX = {
    "swift": "//", "sh": "#", "bash": "#", "python": "#", "yaml": "#",
    "nginx": "#", "caddyfile": "#",
}


def escape_code(source):
    return re.sub(r"-(?=-)", "&#45;", escape(source))


def inline(source, link):
    parts = []
    end = 0
    for token in INLINE.finditer(source):
        parts.append(escape(unescape(source[end:token.start()])))
        if token.group("code"):
            code = token.group("code")[1:-1]
            if code.startswith(" ") and code.endswith(" ") and code.strip():
                code = code[1:-1]
            parts.append(f"<code>{escape_code(code)}</code>")
        elif token.group("label"):
            url = escape(link(token.group("url")))
            parts.append(f'<a href="{url}">{inline(token.group("label"), link)}</a>')
        elif token.group("autolink"):
            url = escape(token.group("autolink"))
            parts.append(f'<a href="{url}">{url}</a>')
        elif token.group("strong"):
            parts.append(f'<strong>{inline(token.group("strong"), link)}</strong>')
        elif token.group("emphasis"):
            parts.append(f'<em>{inline(token.group("emphasis"), link)}</em>')
        else:
            parts.append(escape(token.group("escaped")))
        end = token.end()
    parts.append(escape(unescape(source[end:])))
    return "".join(parts)


def javascript_tokens(source):
    index = 0
    expects_expression = True
    while token := JS_TOKENS.search(source, index):
        index = token.end()
        kind = token.lastgroup
        if kind == "comment":
            yield kind, token
            continue
        # A slash starts a regular expression where an operand is expected.
        if token[0] == "/" and expects_expression and (regexp := JS_REGEXP.match(source, token.start())):
            yield "literal", regexp
            index = regexp.end()
            expects_expression = False
            continue
        if kind == "literal":
            yield kind, token
        elif kind == "word" and token[0] in KEYWORDS:
            yield "keyword", token
        expects_expression = token[0] in JS_REGEXP_PREFIX


def syntax_tokens(source, language):
    if language in {"js", "ts"}:
        yield from javascript_tokens(source)
        return
    if language in {"", "text"}:
        return

    literal = QUOTED_STRINGS
    if language in {"swift", "python"}:
        literal = f"{TRIPLE_DOUBLE}|{literal}"
    if language == "python":
        literal = f"{TRIPLE_SINGLE}|{literal}"

    keyword = rf"\b{KEYWORD_PATTERN}\b"
    if language in PATH_LANGUAGES:
        keyword = rf"(?<![\w/.-]){KEYWORD_PATTERN}(?![\w/.-])"
    if language == "swift":
        keyword = rf"{keyword}|#(?:if|else|endif)\b"
    prefix = COMMENT_PREFIX.get(language)
    comment = re.escape(prefix) + r"[^\n]*" if prefix else r"(?!)"
    syntax = re.compile(rf"(?P<literal>{literal})|(?P<comment>{comment})|(?P<keyword>{keyword})")
    for token in syntax.finditer(source):
        yield token.lastgroup, token


def code_block(source, language=""):
    parts = []
    end = 0
    for kind, token in syntax_tokens(source, language):
        parts.append(escape_code(source[end:token.start()]))
        parts.append(f'<span class="syntax-{kind}">{escape_code(token[0])}</span>')
        end = token.end()
    parts.append(escape_code(source[end:]))
    content = "".join(parts)
    label = f' class="language-{escape(language)}"' if language else ""
    return f"<pre><code{label}>{content}</code></pre>"


def cells(line):
    return [cell.strip() for cell in TABLE_PIPE.split(line.strip().removeprefix("|").removesuffix("|"))]


def table_start(lines, index):
    if index + 1 >= len(lines) or "|" not in lines[index]:
        return False
    columns = cells(lines[index + 1])
    return len(columns) == len(cells(lines[index])) and all(
        TABLE_DIVIDER.fullmatch(column) for column in columns
    )


def render_table(lines, index, link, label="Scrollable table"):
    headers = cells(lines[index])
    alignments = []
    for divider in cells(lines[index + 1]):
        if divider.startswith(":") and divider.endswith(":"):
            alignments.append(' class="align-center"')
        elif divider.endswith(":"):
            alignments.append(' class="align-right"')
        else:
            alignments.append("")

    def row(values, tag):
        rendered = []
        for column, alignment in enumerate(alignments):
            value = inline(values[column], link) if column < len(values) else ""
            scope = ' scope="col"' if tag == "th" else ""
            rendered.append(f"<{tag}{scope}{alignment}>{value}</{tag}>")
        return "<tr>" + "".join(rendered) + "</tr>"

    index += 2
    body = []
    while index < len(lines) and "|" in lines[index]:
        body.append(row(cells(lines[index]), "td"))
        index += 1
    return (
        f'<div class="table-scroll" role="region" aria-label="{escape(label)}" tabindex="0">'
        f'<table><thead>{row(headers, "th")}</thead><tbody>{"".join(body)}</tbody></table></div>',
        index,
    )


def marker_type(match):
    marker = match[2]
    return marker[-1] if marker[0].isdigit() else marker


class Markdown:
    def __init__(self, link, table_label="Scrollable table", anchor_label="Link to section: {}"):
        self.link = link
        self.table_label = table_label
        self.anchor_label = anchor_label
        self.anchors = set()
        self.headings = []

    def heading(self, label, level):
        label = inline(label, self.link)
        plain_text = unescape(re.sub(r"<[^>]+>", "", label))
        plain = plain_text.lower()
        slug = re.sub(r"[^\w -]", "", plain).replace(" ", "-")
        anchor = slug
        suffix = 0
        while anchor in self.anchors:
            suffix += 1
            anchor = f"{slug}-{suffix}"
        self.anchors.add(anchor)
        self.headings.append(anchor)
        permalink = ""
        if level in (2, 3):
            aria = escape(self.anchor_label.format(plain_text.strip()))
            permalink = f'<a class="heading-anchor" href="#{escape(anchor)}" aria-label="{aria}">#</a>'
        return f'<h{level} id="{escape(anchor)}">{label}{permalink}</h{level}>'

    def list_block(self, lines, index, first):
        kind = marker_type(first)
        indent = len(first[1])
        tag = "ol" if first[2][0].isdigit() else "ul"
        start = int(first[2][:-1]) if tag == "ol" else 1
        items = []
        loose = False
        while index < len(lines):
            match = LIST_ITEM.match(lines[index])
            if not match or len(match[1]) != indent or marker_type(match) != kind:
                break
            width = match.start(4)
            item = [match[4]]
            index += 1
            blank = False
            while index < len(lines):
                line = lines[index]
                if not line.strip():
                    blank = True
                    index += 1
                    continue
                if line.startswith(" " * width):
                    if blank:
                        item.append("")
                        loose = True
                    item.append(line[width:])
                elif blank or self.starts_block(lines, index):
                    sibling = LIST_ITEM.match(line)
                    loose |= bool(blank and sibling and len(sibling[1]) == indent
                                  and marker_type(sibling) == kind)
                    break
                else:
                    item.append(line)
                blank = False
                index += 1
            items.append(item)
        attr = f' start="{start}"' if start != 1 else ""
        content = "\n".join(f"<li>{self.blocks(item, tight=not loose)}</li>" for item in items)
        return f"<{tag}{attr}>\n{content}\n</{tag}>", index

    @staticmethod
    def starts_block(lines, index):
        line = lines[index]
        return (
            not line.strip()
            or any(pattern.match(line) for pattern in (HEADING, FENCE, LIST_ITEM, QUOTE, RULE))
            or table_start(lines, index)
        )

    def blocks(self, lines, tight=False):
        result = []
        index = 0
        while index < len(lines):
            line = lines[index]
            index += 1
            if not line.strip():
                continue
            if fence := FENCE.match(line):
                closing = re.compile(rf"^ {{0,3}}{fence[1][0]}{{{len(fence[1])},}}\s*$")
                start = index
                while index < len(lines) and not closing.match(lines[index]):
                    index += 1
                result.append(code_block("\n".join(lines[start:index]) + "\n", fence[2]))
                index += 1
            elif heading := HEADING.match(line):
                result.append(self.heading(heading[2], len(heading[1])))
            elif RULE.fullmatch(line):
                result.append("<hr>")
            elif QUOTE.match(line):
                quoted = [QUOTE.match(line)[1]]
                while index < len(lines) and (match := QUOTE.match(lines[index])):
                    quoted.append(match[1])
                    index += 1
                result.append(f"<blockquote>\n{self.blocks(quoted)}\n</blockquote>")
            elif match := LIST_ITEM.match(line):
                rendered, index = self.list_block(lines, index - 1, match)
                result.append(rendered)
            elif table_start(lines, index - 1):
                rendered, index = render_table(lines, index - 1, self.link, self.table_label)
                result.append(rendered)
            else:
                paragraph = [line]
                while index < len(lines) and not self.starts_block(lines, index):
                    paragraph.append(lines[index])
                    index += 1
                content = inline("\n".join(paragraph), self.link)
                content = re.sub(r"(?: {2,}|\\)\n", "<br>\n", content)
                result.append(content if tight else f"<p>{content}</p>")
        return "\n".join(result)
