"""Check the built site under both supported hosting paths."""

from html import unescape
from html.parser import HTMLParser
import os
from pathlib import Path
import re
import struct
from urllib.parse import unquote, urljoin, urlsplit
import xml.etree.ElementTree as ET

SITE = Path(__file__).resolve().parent
REPO = SITE.parent
PUBLIC = SITE / "public"
SITE_ORIGIN = os.environ.get("SITE_ORIGIN", "https://iosparkle.justinyan.app").rstrip("/")
PLAUSIBLE_SCRIPT_SRC = "https://stat.xyzrank.com/js/pa-DGuaqCS_YWR2GOblJ3eJC.js"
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
LOCALE_OG = {
    "": ("en_US", "assets/og-en.png"),
    "zh-hans/": ("zh_CN", "assets/og-zh-hans.png"),
    "zh-hant/": ("zh_TW", "assets/og-zh-hant.png"),
}
PNG_SPECS = {
    "assets/og-en.png": (1200, 630, 2),
    "assets/og-zh-hans.png": (1200, 630, 2),
    "assets/og-zh-hant.png": (1200, 630, 2),
    "assets/apple-touch-icon.png": (180, 180, 2),
    "assets/favicon.png": (32, 32, 6),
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
SHARED = ("assets/", "agent/", "llms.txt", "llms-full.txt", "LICENSE", "TRADEMARKS.md", "robots.txt", "sitemap.xml")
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
        self.title = ""
        self._in_title = False
        self.canonical = []
        self.apple_touch_icons = []
        self.theme_colors = []
        self.meta_name = {}
        self.meta_property = {}
        self.scripts = []
        self.feed(path.read_text(encoding="utf-8"))
        self.close()

    def handle_starttag(self, tag, attrs):
        attributes = dict(attrs)
        if tag == "html":
            self.lang = attributes.get("lang")
        elif tag == "title":
            self._in_title = True
        elif tag == "link":
            rel = attributes.get("rel")
            if rel == "canonical" and "href" in attributes:
                self.canonical.append(attributes["href"])
            elif rel == "apple-touch-icon" and "href" in attributes:
                self.apple_touch_icons.append((attributes["href"], attributes.get("sizes")))
        elif tag == "meta":
            name = attributes.get("name")
            prop = attributes.get("property")
            content = attributes.get("content")
            if name == "theme-color":
                self.theme_colors.append((content, attributes.get("media")))
            elif name is not None and content is not None:
                self.meta_name.setdefault(name, []).append(content)
            if prop is not None and content is not None:
                self.meta_property.setdefault(prop, []).append(content)
        elif tag == "script" and "src" in attributes:
            self.scripts.append((attributes["src"], "async" in attributes))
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

    def handle_data(self, data):
        if self._in_title:
            self.title += data

    def handle_endtag(self, tag):
        if tag == "title":
            self._in_title = False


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
EXPECTED_HOME_PREVIEWS = {
    "en": ("Developer Updates", "Update Available", "Later", "Update"),
    "zh-Hans": ("开发版更新", "发现新版本", "稍后", "更新"),
    "zh-Hant": ("開發版更新", "有可用更新", "稍後", "更新"),
}


class HomePage(HTMLParser):
    def __init__(self, path):
        super().__init__()
        self.headings = {"h1": [], "h2": []}
        self.prompt_text_found = False
        self.prompt_outer_code = False
        self.prompt_agent_code = []
        self.prompt_icons = set()
        self.preview_text = {
            name: [] for name in ("ios-nav-title", "ios-val", "alert-title", "alert-meta", "alert-actions")
        }
        self.main_children = []
        self.handoff_parts = []
        self._stack = []
        self._heading_buf = None
        self._code_buf = None
        self.feed(path.read_text(encoding="utf-8"))
        self.close()

    def _has_class(self, attrs, name):
        return name in (attrs.get("class") or "").split()

    def _in_class(self, name):
        return any(self._has_class(attrs, name) for _, attrs, _ in self._stack)

    def _in_tag(self, tag):
        return any(name == tag for name, _, _ in self._stack)

    def handle_starttag(self, tag, attrs):
        attributes = dict(attrs)
        if self._stack and self._stack[-1][0] == "main":
            self.main_children.append((tag, attributes))
        handoff_text = None
        if self._in_class("handoff"):
            handoff_text = []
            self.handoff_parts.append((self._stack[-1][0], tag, attributes, handoff_text))
        if tag in ("h1", "h2"):
            self._heading_buf = (tag, [])
        if self._in_class("hero") and self._in_class("prompt-bar"):
            if self._has_class(attributes, "prompt-text"):
                self.prompt_text_found = True
                if self._in_tag("code"):
                    self.prompt_outer_code = True
            elif tag == "code":
                in_prompt_text = self._in_class("prompt-text")
                in_agent_link = any(
                    name == "a" and "data-agent-index" in a for name, a, _ in self._stack
                )
                if not in_prompt_text:
                    self.prompt_outer_code = True
                elif in_agent_link:
                    self._code_buf = []
            elif tag == "svg" and any(
                name == "button" and a.get("data-copy") == "prompt" for name, a, _ in self._stack
            ):
                self.prompt_icons.update((attributes.get("class") or "").split())
        self._stack.append((tag, attributes, handoff_text))

    def handle_data(self, data):
        if self._heading_buf is not None:
            self._heading_buf[1].append(data)
        if self._code_buf is not None:
            self._code_buf.append(data)
        # Keep inline markup's text in the containing heading or paragraph.
        for _, _, handoff_text in self._stack:
            if handoff_text is not None:
                handoff_text.append(data)
        if data.strip() and self._in_class("hero") and self._in_class("phone"):
            for name, parts in self.preview_text.items():
                if self._in_class(name):
                    parts.append(data.strip())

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


def check_handoff(rel, home):
    sections = [(tag, attrs.get("class")) for tag, attrs in home.main_children]
    if sections != [("section", "hero"), ("section", "handoff"), ("div", "overview")]:
        raise ValueError(f"{rel}: the handoff must sit between the complete hero and technical overview")

    parts = [(parent, tag, attrs, "".join(chunks).strip())
             for parent, tag, attrs, chunks in home.handoff_parts]
    structure = [part for part in parts if part[1] in {"h2", "ol", "li", "h3", "p"}]
    step = [("ol", "li"), ("li", "h3"), ("li", "p")]
    expected_parts = [("section", "h2"), ("section", "ol"), *(step * 3), ("section", "p")]
    if [(parent, tag) for parent, tag, _, _ in structure] != expected_parts:
        raise ValueError(f"{rel}: expected a handoff heading, three numbered changes, and a separate audit note")

    section = home.main_children[1][1]
    heading_id = structure[0][2].get("id")
    if section.get("id") != "project-changes" or not heading_id or section.get("aria-labelledby") != heading_id:
        raise ValueError(f"{rel}: project changes section must be addressable and labelled by its heading")

    if any(not text for _, tag, _, text in structure if tag in {"h2", "h3"}):
        raise ValueError(f"{rel}: the handoff must have localized headings")
    descriptions = [text for parent, tag, _, text in structure if (parent, tag) == ("li", "p")]
    for number, description in enumerate(descriptions, 1):
        if not description:
            raise ValueError(f"{rel}: project change {number} requires a nonempty description")
    numbers = [text for parent, _, attrs, text in parts
               if parent == "li" and "step-number" in (attrs.get("class") or "").split()]
    code = [text for _, tag, _, text in parts if tag == "code"]
    bundle_id = "com.example.app.dev"
    if numbers != ["1.", "2.", "3."] or code != [bundle_id] or bundle_id not in descriptions[0]:
        raise ValueError(f"{rel}: expected changes numbered 1–3 and the example .dev Bundle ID")
    audit_note = structure[-1][3]
    if "App Store" not in audit_note or "iOSparkle" not in audit_note:
        raise ValueError(f"{rel}: expected the App Store assurance and the iOSparkle audit in the note")


def check_home_pages():
    for prefix, (lang, _) in LOCALES.items():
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
        if not {"icon-copy", "icon-check"} <= home.prompt_icons:
            raise ValueError(f'{rel}: expected copy and check icons inside button[data-copy="prompt"]')
        nav, title, later, update = EXPECTED_HOME_PREVIEWS[lang]
        preview = {
            "ios-nav-title": [nav],
            "ios-val": ["1.3.9 (117)", "com.example.app.dev"],
            "alert-title": [title],
            "alert-meta": ["1.4.0 (118) · 79806e2 · 24.4 MB"],
            "alert-actions": [later, update],
        }
        for name, expected in preview.items():
            actual = home.preview_text[name]
            if actual != expected:
                raise ValueError(f"{rel}: expected .{name} text {expected!r}, found {actual!r}")
        if rel in EXPECTED_CJK_HERO_TITLES:
            expected_h1 = EXPECTED_CJK_HERO_TITLES[rel]
            if home.headings["h1"] != [expected_h1]:
                raise ValueError(f"{rel}: expected <h1> {expected_h1!r}, found {home.headings['h1']!r}")
            for tag in ("h1", "h2"):
                for text in home.headings[tag]:
                    if text.endswith(("。", ".")):
                        raise ValueError(f"{rel}: <{tag}> must not end with punctuation: {text!r}")
        check_handoff(rel, home)
    print(f"Home page headings, prompt bar, iOS preview, and project changes verified across {len(LOCALES)} languages.")


def check_png_assets():
    for rel, (expected_w, expected_h, expected_color_type) in PNG_SPECS.items():
        data = (PUBLIC / rel).read_bytes()
        if len(data) < 26 or data[:8] != b"\x89PNG\r\n\x1a\n" or data[12:16] != b"IHDR":
            raise ValueError(f"{rel}: invalid PNG header")
        width, height, _, color_type = struct.unpack(">IIBB", data[16:26])
        if (width, height) != (expected_w, expected_h):
            raise ValueError(f"{rel}: expected {expected_w}x{expected_h}, found {width}x{height}")
        if color_type != expected_color_type:
            raise ValueError(f"{rel}: expected PNG color type {expected_color_type}, found {color_type}")
    print(f"Verified {len(PNG_SPECS)} PNG assets (headers, IHDR dimensions, and alpha channels).")


def check_page_metadata(pages):
    expected_theme_colors = {
        ("#ececea", "(prefers-color-scheme: light)"),
        ("#111113", "(prefers-color-scheme: dark)"),
    }
    checked = 0
    for prefix in LOCALES:
        og_locale, og_image_rel = LOCALE_OG[prefix]
        expected_alternates = sorted(
            other_og for other_prefix, (other_og, _) in LOCALE_OG.items() if other_prefix != prefix
        )
        expected_og_image = f"{SITE_ORIGIN}/{og_image_rel}"
        for page in PAGES:
            rel = f"{prefix}{page}index.html"
            parsed = pages[rel]
            expected_canonical = f"{SITE_ORIGIN}/{prefix}{page}"
            expected_og_type = "article" if page.startswith("docs/") and page != "docs/" else "website"
            if parsed.canonical != [expected_canonical]:
                raise ValueError(f"{rel}: expected canonical {expected_canonical!r}, found {parsed.canonical!r}")
            description = parsed.meta_name.get("description", [])
            if len(description) != 1 or not description[0]:
                raise ValueError(f"{rel}: missing or duplicate meta description")
            if parsed.meta_property.get("og:title") != [parsed.title] or not parsed.title:
                raise ValueError(f"{rel}: og:title mismatch ({parsed.meta_property.get('og:title')!r} vs {parsed.title!r})")
            if parsed.meta_property.get("og:description") != description:
                raise ValueError(f"{rel}: og:description mismatch")
            if parsed.meta_property.get("og:type") != [expected_og_type]:
                raise ValueError(f"{rel}: expected og:type {expected_og_type!r}, found {parsed.meta_property.get('og:type')!r}")
            if parsed.meta_property.get("og:url") != [expected_canonical]:
                raise ValueError(f"{rel}: expected og:url {expected_canonical!r}, found {parsed.meta_property.get('og:url')!r}")
            if parsed.meta_property.get("og:site_name") != ["iOSparkle"]:
                raise ValueError(f"{rel}: expected og:site_name 'iOSparkle'")
            if parsed.meta_property.get("og:locale") != [og_locale]:
                raise ValueError(f"{rel}: expected og:locale {og_locale!r}, found {parsed.meta_property.get('og:locale')!r}")
            if sorted(parsed.meta_property.get("og:locale:alternate", [])) != expected_alternates:
                raise ValueError(
                    f"{rel}: expected og:locale:alternate {expected_alternates!r}, "
                    f"found {parsed.meta_property.get('og:locale:alternate')!r}"
                )
            og_images = parsed.meta_property.get("og:image", [])
            if og_images != [expected_og_image]:
                raise ValueError(f"{rel}: expected og:image {expected_og_image!r}, found {og_images!r}")
            if not (PUBLIC / og_image_rel).is_file():
                raise ValueError(f"{rel}: og:image target {og_image_rel} missing in site/public")
            if parsed.meta_property.get("og:image:type") != ["image/png"]:
                raise ValueError(f"{rel}: expected og:image:type 'image/png'")
            if parsed.meta_property.get("og:image:width") != ["1200"]:
                raise ValueError(f"{rel}: expected og:image:width '1200'")
            if parsed.meta_property.get("og:image:height") != ["630"]:
                raise ValueError(f"{rel}: expected og:image:height '630'")
            og_alt = parsed.meta_property.get("og:image:alt", [])
            if len(og_alt) != 1 or not og_alt[0]:
                raise ValueError(f"{rel}: missing og:image:alt")
            if parsed.meta_name.get("twitter:card") != ["summary_large_image"]:
                raise ValueError(f"{rel}: expected twitter:card 'summary_large_image'")
            if parsed.meta_name.get("twitter:title") != [parsed.title]:
                raise ValueError(f"{rel}: twitter:title mismatch")
            if parsed.meta_name.get("twitter:description") != description:
                raise ValueError(f"{rel}: twitter:description mismatch")
            if parsed.meta_name.get("twitter:image") != [expected_og_image]:
                raise ValueError(f"{rel}: twitter:image mismatch")
            if parsed.meta_name.get("twitter:image:alt") != og_alt:
                raise ValueError(f"{rel}: twitter:image:alt mismatch")
            if len(parsed.apple_touch_icons) != 1:
                raise ValueError(f"{rel}: expected one apple-touch-icon link, found {parsed.apple_touch_icons!r}")
            icon_href, icon_sizes = parsed.apple_touch_icons[0]
            if resolve("/", rel, icon_href)[0] != "assets/apple-touch-icon.png" or icon_sizes != "180x180":
                raise ValueError(f"{rel}: invalid apple-touch-icon {parsed.apple_touch_icons[0]!r}")
            if set(parsed.theme_colors) != expected_theme_colors:
                raise ValueError(f"{rel}: expected light & dark theme-color tags, found {parsed.theme_colors!r}")
            if (PLAUSIBLE_SCRIPT_SRC, True) not in parsed.scripts:
                raise ValueError(f"{rel}: missing async Plausible script {PLAUSIBLE_SCRIPT_SRC}")
            checked += 1
    print(f"Verified Open Graph, Twitter Card, canonical, icons, theme-color, and Plausible metadata across {checked} pages.")


def check_robots_and_sitemap():
    robots = (PUBLIC / "robots.txt").read_text(encoding="utf-8")
    expected_sitemap_line = f"Sitemap: {SITE_ORIGIN}/sitemap.xml"
    if expected_sitemap_line not in robots.splitlines():
        raise ValueError(f"robots.txt missing {expected_sitemap_line!r}")

    ns = {
        "sm": "http://www.sitemaps.org/schemas/sitemap/0.9",
        "xhtml": "http://www.w3.org/1999/xhtml",
    }
    root = ET.fromstring((PUBLIC / "sitemap.xml").read_text(encoding="utf-8"))
    urls = root.findall("sm:url", ns)
    expected_locs = [f"{SITE_ORIGIN}/{prefix}{page}" for prefix in LOCALES for page in PAGES]
    found_locs = []
    for url_el in urls:
        loc_el = url_el.find("sm:loc", ns)
        if loc_el is None or not loc_el.text:
            raise ValueError("sitemap.xml contains <url> without <loc>")
        found_locs.append(loc_el.text)
        links = {
            (el.attrib.get("hreflang"), el.attrib.get("href"))
            for el in url_el.findall("xhtml:link", ns)
            if el.attrib.get("rel") == "alternate"
        }
        if len(links) != 4:
            raise ValueError(f"sitemap.xml <url> {loc_el.text} expected 4 xhtml:link alternates, found {links!r}")
    if len(found_locs) != len(expected_locs) or set(found_locs) != set(expected_locs):
        raise ValueError(f"sitemap.xml <loc> URLs mismatch: expected {len(expected_locs)}, found {len(found_locs)}")
    print(f"Verified robots.txt and sitemap.xml ({len(found_locs)} canonical URLs with hreflang alternates).")


def main():
    required = {
        ".nojekyll", "llms.txt", "llms-full.txt", "robots.txt", "sitemap.xml",
        "assets/site.css", "assets/site.js", "assets/sparkle.svg",
        *PNG_SPECS, *MIRRORS,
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
    check_png_assets()
    check_page_metadata(pages)
    check_robots_and_sitemap()
    check_home_pages()
    check_code_examples()
    for mount in ("/", "/iOSparkle/"):
        check_links(mount, pages, index_links)
        check_switcher(mount, pages)


if __name__ == "__main__":
    main()
