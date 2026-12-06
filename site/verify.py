"""Check the built site under both supported hosting paths."""

from html import unescape
from html.parser import HTMLParser
from pathlib import Path
import re
from urllib.parse import unquote, urljoin, urlsplit

SITE = Path(__file__).resolve().parent
REPO = SITE.parent
PUBLIC = SITE / "public"
CHAPTERS = (
    "quickstart", "client-sdk", "channel-and-feed-spec",
    "self-hosting", "cli-and-audit", "troubleshooting", "faq",
)
# Output prefix -> (html lang, Markdown source folder). English stays at the root.
LOCALES = {
    "": ("en", "docs"),
    "zh-hans/": ("zh-Hans", "docs/zh-Hans"),
    "zh-hant/": ("zh-Hant", "docs/zh-Hant"),
}
PAGES = ("", "docs/", *(f"docs/{slug}/" for slug in CHAPTERS))
MIRRORS = {
    f"{prefix}docs/{slug}.md": f"{source}/{slug}.md"
    for prefix, (_, source) in LOCALES.items() for slug in CHAPTERS
}
MIRRORS.update({
    "agent/channel-spec.md": "docs/agent/channel-spec.md",
    "agent/host-app-skill.md": "skills/iosparkle-integrate/SKILL.md",
    "LICENSE": "LICENSE",
    "TRADEMARKS.md": "TRADEMARKS.md",
})
SHARED = ("assets/", "agent/", "llms.txt", "llms-full.txt", "LICENSE", "TRADEMARKS.md")
SOURCE_FENCE = re.compile(r"( *)(`{3,}|~{3,})[ \t]*([\w+-]*)[ \t]*")
RENDERED_CODE = re.compile(r'<pre><code(?: class="language-([\w+-]+)")?>(.*?)</code></pre>', re.S)
HIGHLIGHT_SPAN = re.compile(r'<span class="syntax-(\w+)">([^<]*)</span>')
HTML_TAG = re.compile(r"<[^>]+>")


def locale_of(path):
    return next(prefix for prefix in sorted(LOCALES, key=len, reverse=True) if path.startswith(prefix))


class Page(HTMLParser):
    def __init__(self, path):
        super().__init__()
        self.links = []
        self.switcher = []
        self.anchors = set()
        self.lang = None
        self.feed(path.read_text(encoding="utf-8"))
        self.close()

    def handle_starttag(self, tag, attrs):
        attributes = dict(attrs)
        if tag == "html":
            self.lang = attributes.get("lang")
        language_link = (tag == "a" and "lang-option" in (attributes.get("class") or "").split()) or (
            tag == "link" and attributes.get("rel") == "alternate")
        if tag == "a" and language_link:
            self.switcher.append((attributes["hreflang"], attributes["href"], "aria-current" in attributes))
        for name, value in attrs:
            if name in {"href", "src"} and value is not None:
                self.links.append((value, language_link))
            if name == "id":
                if value in self.anchors:
                    raise ValueError(f"Duplicate HTML id {value!r}")
                self.anchors.add(value)


def resolve(mount, path, link):
    dest = urlsplit(urljoin(mount + path, link))
    resolved = unquote(dest.path)
    if not resolved.startswith(mount):
        raise ValueError(f"{path}: {link!r} exits the site at {mount}")
    target = resolved.removeprefix(mount)
    if target == "" or target.endswith("/"):
        target += "index.html"
    return target, unquote(dest.fragment)


def check_links(mount, pages, index_links):
    count = 0
    all_links = {path: page.links for path, page in pages.items()}
    all_links["llms.txt"] = [(link, False) for link in index_links]
    for path, links in all_links.items():
        locale = locale_of(path)
        for link, language_link in links:
            url = urlsplit(link)
            if url.scheme or url.netloc:
                continue
            target, fragment = resolve(mount, path, link)
            if not (PUBLIC / target).is_file():
                raise ValueError(f"{path}: {link!r} is missing at {mount}")
            if target in pages and fragment and fragment not in pages[target].anchors:
                raise ValueError(f"{path}: {link!r} points to a missing anchor at {mount}")
            # Ordinary navigation stays inside the reader's language; shared files live at the root.
            if not language_link and not target.startswith(SHARED) and locale_of(target) != locale:
                raise ValueError(f"{path}: {link!r} leaves the {LOCALES[locale][0]} pages at {mount}")
            count += 1
    print(f"{mount} {count} local links resolved")


def check_switcher(mount, pages):
    count = 0
    for prefix, (lang, _) in LOCALES.items():
        for page in PAGES:
            path = f"{prefix}{page}index.html"
            parsed = pages[path]
            if parsed.lang != lang:
                raise ValueError(f"{path}: expected <html lang={lang!r}>, found {parsed.lang!r}")
            expected = [(other, f"{other_prefix}{page}index.html", other_prefix == prefix)
                        for other_prefix, (other, _) in LOCALES.items()]
            found = [(hreflang, resolve(mount, path, href)[0], current)
                     for hreflang, href, current in parsed.switcher]
            if found != expected:
                raise ValueError(f"{path}: language menu {found} should be {expected} at {mount}")
            count += len(found)
    print(f"{mount} {count} language menu links reach the same page in each language")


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
        languages = {}
        for prefix, (lang, source) in LOCALES.items():
            canonical = (REPO / source / f"{slug}.md").read_text(encoding="utf-8")
            expected = list(fenced_examples(canonical))
            rendered = (PUBLIC / prefix / "docs" / slug / "index.html").read_text(encoding="utf-8")
            blocks = RENDERED_CODE.findall(rendered)
            if len(expected) != len(blocks):
                raise ValueError(f"{lang} {slug}: expected {len(expected)} code blocks, found {len(blocks)}")
            languages[lang] = [language for language, _ in blocks]
            for number, ((language, text), (rendered_language, html)) in enumerate(zip(expected, blocks), 1):
                label = f"{lang} {slug} code block {number}"
                if rendered_language != language or unescape(HTML_TAG.sub("", html)) != text:
                    raise ValueError(f"{label} differs from its source fence")
                check_highlighting(label, language, text, html)
            count += len(blocks)
        if len({tuple(tags) for tags in languages.values()}) != 1:
            raise ValueError(f"{slug}: code blocks differ across languages: {languages}")
    print(f"{count} rendered code blocks match their sources across {len(CHAPTERS)} chapters "
          f"in {len(LOCALES)} languages, with the same count and tags in each. Highlighting checks passed.")


def check_highlighting(label, language, source, html):
    if language in {"js", "ts"}:
        literals = [unescape(value) for kind, value in HIGHLIGHT_SPAN.findall(html) if kind == "literal"]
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


EXPECTED_CJK_HERO_TITLES = {
    "zh-hans/index.html": "iOS 开发 App 内自更新",
    "zh-hant/index.html": "iOS 開發 App 內自動更新",
}


class HomePage(HTMLParser):
    def __init__(self, path):
        super().__init__()
        self.headings = {"h1": [], "h2": []}
        self.prompt_text_found = False
        self.prompt_outer_code = False
        self.prompt_agent_code = []
        self._stack = []
        self._heading_buf = None
        self._code_buf = None
        self.feed(path.read_text(encoding="utf-8"))
        self.close()

    def _has_class(self, attrs, name):
        return name in (attrs.get("class") or "").split()

    def _in_class(self, name):
        return any(self._has_class(attrs, name) for _, attrs in self._stack)

    def _in_tag(self, tag):
        return any(name == tag for name, _ in self._stack)

    def handle_starttag(self, tag, attrs):
        attributes = dict(attrs)
        if tag in ("h1", "h2"):
            self._heading_buf = (tag, [])
        if self._in_class("prompt-bar"):
            if self._has_class(attributes, "prompt-text"):
                self.prompt_text_found = True
                if self._in_tag("code"):
                    self.prompt_outer_code = True
            elif tag == "code":
                in_prompt_text = self._in_class("prompt-text")
                in_agent_link = any(
                    name == "a" and "data-agent-index" in a for name, a in self._stack
                )
                if not in_prompt_text:
                    self.prompt_outer_code = True
                elif in_agent_link:
                    self._code_buf = []
        self._stack.append((tag, attributes))

    def handle_data(self, data):
        if self._heading_buf is not None:
            self._heading_buf[1].append(data)
        if self._code_buf is not None:
            self._code_buf.append(data)

    def handle_endtag(self, tag):
        if self._heading_buf is not None and self._heading_buf[0] == tag:
            self.headings[tag].append("".join(self._heading_buf[1]).strip())
            self._heading_buf = None
        if self._code_buf is not None and tag == "code":
            self.prompt_agent_code.append("".join(self._code_buf).strip())
            self._code_buf = None
        for index in range(len(self._stack) - 1, -1, -1):
            if self._stack[index][0] == tag:
                del self._stack[index:]
                break


def check_home_pages():
    for prefix in LOCALES:
        rel = f"{prefix}index.html"
        home = HomePage(PUBLIC / rel)
        if not home.prompt_text_found:
            raise ValueError(f"{rel}: prompt bar is missing .prompt-text")
        if home.prompt_outer_code:
            raise ValueError(f"{rel}: prompt bar must not wrap natural-language prompt in an outer <code>")
        if home.prompt_agent_code != ["/llms.txt"]:
            raise ValueError(
                f"{rel}: expected <a ... data-agent-index><code>/llms.txt</code></a> inside .prompt-text, "
                f"found {home.prompt_agent_code!r}"
            )
        if rel in EXPECTED_CJK_HERO_TITLES:
            expected_h1 = EXPECTED_CJK_HERO_TITLES[rel]
            if home.headings["h1"] != [expected_h1]:
                raise ValueError(f"{rel}: expected <h1> {expected_h1!r}, found {home.headings['h1']!r}")
            for tag in ("h1", "h2"):
                for text in home.headings[tag]:
                    if text.endswith(("。", ".")):
                        raise ValueError(f"{rel}: <{tag}> must not end with punctuation: {text!r}")
    print(f"Home page headings and prompt-bar markup verified across {len(LOCALES)} languages.")


def main():
    required = {
        ".nojekyll", "llms.txt", "llms-full.txt",
        "assets/site.css", "assets/site.js", "assets/sparkle.svg", *MIRRORS,
        *(f"{prefix}{page}index.html" for prefix in LOCALES for page in PAGES),
    }
    for path in sorted(required):
        if not (PUBLIC / path).is_file():
            raise ValueError(f"Missing {path}")
    for prefix in LOCALES:
        if prefix and any((PUBLIC / prefix / shared.rstrip("/")).exists() for shared in SHARED):
            raise ValueError(f"{prefix} must not copy the shared assets or English agent resources")

    corpus = (PUBLIC / "llms-full.txt").read_bytes()
    for target, source in MIRRORS.items():
        original = (REPO / source).read_bytes()
        if (PUBLIC / target).read_bytes() != original:
            raise ValueError(f"{target} differs from {source}")
        english = locale_of(target) == "" and target != "TRADEMARKS.md"
        if target.endswith(".md") and english and original not in corpus:
            raise ValueError(f"llms-full.txt is missing {target}")
        if not english and original in corpus:
            raise ValueError(f"llms-full.txt must stay English but includes {target}")

    pages = {path.relative_to(PUBLIC).as_posix(): Page(path) for path in PUBLIC.rglob("*.html")}
    index = (PUBLIC / "llms.txt").read_text(encoding="utf-8")
    index_links = re.findall(r"\[[^\]]+\]\(([^\s()]+)\)", index)
    targets = {f"./{path}" for path in MIRRORS if path.startswith(("docs/", "agent/"))}
    targets.add("./llms-full.txt")
    if set(index_links) != targets:
        raise ValueError("llms.txt must link the seven English chapters, both agent resources, and the full text")
    print(f"{len(required)} expected files present across {len(LOCALES)} languages. Raw mirrors match their sources.")
    check_home_pages()
    check_code_examples()
    for mount in ("/", "/iOSparkle/"):
        check_links(mount, pages, index_links)
        check_switcher(mount, pages)


if __name__ == "__main__":
    main()
