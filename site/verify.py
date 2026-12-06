"""Check the built site under both supported hosting paths."""

from html import unescape
from html.parser import HTMLParser
from pathlib import Path
import re
from urllib.parse import unquote, urljoin, urlsplit

SITE = Path(__file__).resolve().parent
PUBLIC = SITE / "public"
CHAPTERS = (
    "quickstart", "client-sdk", "channel-and-feed-spec",
    "self-hosting", "cli-and-audit", "troubleshooting", "faq",
)
MIRRORS = {f"docs/{slug}.md": f"docs/{slug}.md" for slug in CHAPTERS}
MIRRORS.update({
    "agent/channel-spec.md": "docs/agent/channel-spec.md",
    "agent/host-app-skill.md": "skills/iosparkle-integrate/SKILL.md",
    "LICENSE": "LICENSE",
    "TRADEMARKS.md": "TRADEMARKS.md",
})
SOURCE_FENCE = re.compile(r"( *)(`{3,}|~{3,})[ \t]*([\w+-]*)[ \t]*")
RENDERED_CODE = re.compile(r'<pre><code(?: class="language-([\w+-]+)")?>(.*?)</code></pre>', re.S)
HIGHLIGHT_SPAN = re.compile(r'<span class="syntax-(\w+)">([^<]*)</span>')
HTML_TAG = re.compile(r"<[^>]+>")


class Page(HTMLParser):
    def __init__(self, path):
        super().__init__()
        self.links = []
        self.anchors = set()
        self.feed(path.read_text(encoding="utf-8"))
        self.close()

    def handle_starttag(self, tag, attrs):
        for name, value in attrs:
            if name in {"href", "src"} and value is not None:
                self.links.append(value)
            if name == "id":
                if value in self.anchors:
                    raise ValueError(f"Duplicate HTML id {value!r}")
                self.anchors.add(value)


def check_links(mount, pages, index_links):
    count = 0
    all_links = {path: page.links for path, page in pages.items()}
    all_links["llms.txt"] = index_links
    for path, links in all_links.items():
        for link in links:
            url = urlsplit(link)
            if url.scheme or url.netloc:
                continue
            dest = urlsplit(urljoin(mount + path, link))
            resolved = unquote(dest.path)
            if not resolved.startswith(mount):
                raise ValueError(f"{path}: {link!r} exits the site at {mount}")
            target = resolved.removeprefix(mount)
            if target == "" or target.endswith("/"):
                target += "index.html"
            if not (PUBLIC / target).is_file():
                raise ValueError(f"{path}: {link!r} is missing at {mount}")
            if target in pages and dest.fragment and unquote(dest.fragment) not in pages[target].anchors:
                raise ValueError(f"{path}: {link!r} points to a missing anchor at {mount}")
            count += 1
    print(f"{mount} {count} local links resolved")


def fenced_examples(markdown):
    lines = iter(markdown.splitlines(keepends=True))
    for line in lines:
        opening = SOURCE_FENCE.fullmatch(line.rstrip("\n"))
        if not opening:
            continue
        indent, fence, language = opening.groups()
        closing = re.compile(rf" *{fence[0]}{{{len(fence)},}}[ \t]*\n?")
        code = []
        for line in lines:
            if closing.fullmatch(line):
                break
            code.append(line.removeprefix(indent))
        yield language, "".join(code)


def check_code_examples():
    count = 0
    for slug in CHAPTERS:
        canonical = (SITE.parent / "docs" / f"{slug}.md").read_text(encoding="utf-8")
        expected = list(fenced_examples(canonical))
        rendered = (PUBLIC / "docs" / slug / "index.html").read_text(encoding="utf-8")
        blocks = RENDERED_CODE.findall(rendered)
        if len(expected) != len(blocks):
            raise ValueError(f"{slug}: expected {len(expected)} code blocks, found {len(blocks)}")
        for number, ((language, source), (rendered_language, html)) in enumerate(zip(expected, blocks), 1):
            label = f"{slug} code block {number}"
            if rendered_language != language or unescape(HTML_TAG.sub("", html)) != source:
                raise ValueError(f"{label} differs from its canonical fence")

            if language in {"js", "ts"}:
                literals = [unescape(value) for kind, value in HIGHLIGHT_SPAN.findall(html)
                            if kind == "literal"]
                for literal in literals:
                    if "\n" in literal and not (literal.startswith("`") and literal.endswith("`")):
                        raise ValueError(f"{label}: a quoted string swallows multiple lines")
                    if re.search(r"(?m)^\s*(?:export\s+)?(?:async\s+)?function\s+\w+\(", literal):
                        raise ValueError(f"{label}: a literal swallows a function declaration")
                template = re.search(r"`itms-services://[^`]+`", source)
                if template and template[0] not in literals:
                    raise ValueError(f"{label}: the itms-services template is split across tokens")
                worker_regex = """/[&<>"']/g"""
                if worker_regex in source and worker_regex not in literals:
                    raise ValueError(f"{label}: the Worker regex is split across tokens")
            if language in {"sh", "bash", "nginx", "caddyfile"}:
                if re.search(r'/<span class="syntax-keyword">', html):
                    raise ValueError(f"{label}: a path segment is highlighted as a keyword")
        count += len(blocks)
    print(f"{count} rendered code blocks match canonical text across {len(CHAPTERS)} chapters. Highlighting checks passed.")


def main():
    required = {
        ".nojekyll", "index.html", "docs/index.html", "llms.txt", "llms-full.txt",
        "assets/site.css", "assets/site.js", "assets/sparkle.svg", *MIRRORS,
        *(f"docs/{slug}/index.html" for slug in CHAPTERS),
    }
    for path in sorted(required):
        if not (PUBLIC / path).is_file():
            raise ValueError(f"Missing {path}")

    corpus = (PUBLIC / "llms-full.txt").read_bytes()
    for target, source in MIRRORS.items():
        original = (SITE.parent / source).read_bytes()
        if (PUBLIC / target).read_bytes() != original:
            raise ValueError(f"{target} differs from {source}")
        if target.endswith(".md") and target != "TRADEMARKS.md" and original not in corpus:
            raise ValueError(f"llms-full.txt is missing {target}")

    pages = {path.relative_to(PUBLIC).as_posix(): Page(path) for path in PUBLIC.rglob("*.html")}
    index = (PUBLIC / "llms.txt").read_text(encoding="utf-8")
    index_links = re.findall(r"\[[^\]]+\]\(([^\s()]+)\)", index)
    targets = {f"./{path}" for path in MIRRORS if path.startswith(("docs/", "agent/"))}
    targets.add("./llms-full.txt")
    if set(index_links) != targets:
        raise ValueError("llms.txt must link the seven chapters, both agent resources, and the full text")
    print(f"{len(required)} expected files present. Raw mirrors match their sources.")
    check_code_examples()
    for mount in ("/", "/iOSparkle/"):
        check_links(mount, pages, index_links)


if __name__ == "__main__":
    main()
