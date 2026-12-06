#!/usr/bin/env python3
"""Build the iOSparkle site from the canonical Markdown with Python's stdlib."""

import posixpath
import shutil
import sys
from html import escape
from pathlib import Path
from string import Template
from tempfile import TemporaryDirectory
from urllib.parse import urlsplit, urlunsplit

sys.dont_write_bytecode = True
from markdown import Markdown


SITE = Path(__file__).resolve().parent
REPO = SITE.parent
PUBLIC = SITE / "public"
PAGE = Template((SITE / "page.html").read_text(encoding="utf-8"))
OVERVIEW = (
    "iOSparkle adds in-app over-the-air updates to iOS and iPadOS development "
    "builds with zero residue in App Store builds."
)
AGENT_ROUTING = (
    "For coding agents asked to set up or integrate iOSparkle in a Host App: "
    "read [Host App integration skill](./agent/host-app-skill.md) first and "
    "follow its survey-then-interview workflow directly in the current session. "
    "Never copy or install that skill file onto disk (such as `~/.claude`, "
    "`~/.agents`, or into the repository) unless explicitly asked. Read "
    "[Channel specification](./agent/channel-spec.md) when implementing or "
    "customizing a Channel publisher."
)
CHAPTERS = {
    "quickstart": "Set up development-only updates and audit the shipping archive.",
    "client-sdk": "Configure the updater and present updates in SwiftUI or UIKit.",
    "channel-and-feed-spec": "Publish and verify the four files in a Channel.",
    "self-hosting": "Serve public or private Channels over HTTPS.",
    "cli-and-audit": "Use the CLI to publish, verify, and run the App Store Audit.",
    "troubleshooting": "Diagnose update, installation, publishing, and audit failures.",
    "faq": "Answers on signing, device installation, private networks, and App Store compliance.",
}
AGENT_FILES = {
    "agent/channel-spec.md": (
        "docs/agent/channel-spec.md",
        "Channel specification",
        "Implement a Channel publisher with the schema, test vectors, and checklist.",
    ),
    "agent/host-app-skill.md": (
        "skills/iosparkle-integrate/SKILL.md",
        "Host App integration skill",
        "Give a coding agent the steps to integrate and audit a Host App.",
    ),
}


def chapter_link(url):
    destination = urlsplit(url)
    if destination.scheme or destination.netloc or not destination.path:
        return url
    path = posixpath.normpath(posixpath.join("docs", destination.path))
    routes = {f"docs/{slug}.md": f"../{slug}/" for slug in CHAPTERS}
    routes.update({source: f"../../{target}" for target, (source, _, _) in AGENT_FILES.items()})
    if path not in routes:
        raise ValueError(f"Unknown documentation link: {url}")
    return urlunsplit(destination._replace(path=routes[path]))


def write_page(output, title, description, root, main, docs=False):
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_text(PAGE.substitute(
        title=escape(title),
        description=escape(description),
        root=root,
        docs_current=' aria-current="true"' if docs else "",
        main=main,
    ), encoding="utf-8")


def docs_layout(titles, article, slug=None):
    chapter_base = "../" if slug else "./"
    site_base = "../" + chapter_base if slug else "../"
    links = []
    for chapter, title in titles.items():
        current = ' aria-current="page"' if chapter == slug else ""
        links.append(f'<a href="{chapter_base}{chapter}/"{current}>{escape(title)}</a>')
    links = "\n".join(links)
    selected = f"Docs · {escape(titles[slug])}" if slug else "Documentation chapters"
    return f"""<main class="docs">
  <details class="chapter-picker">
    <summary>{selected}</summary>
    <nav class="chapter-links" aria-label="Documentation chapters">{links}</nav>
  </details>
  <aside class="docs-sidebar">
    <nav class="chapter-links" aria-label="Documentation chapters">{links}</nav>
    <a class="agent-index" href="{site_base}llms.txt">/llms.txt</a>
  </aside>
  <article class="docs-article">
    {article}
  </article>
</main>"""


def build(output):
    shutil.copytree(SITE / "assets", output / "assets")
    (output / ".nojekyll").touch()
    for legal in ("LICENSE", "TRADEMARKS.md"):
        shutil.copyfile(REPO / legal, output / legal)
    write_page(output / "index.html", "iOSparkle", OVERVIEW, "./",
               (SITE / "home.html").read_text(encoding="utf-8"))

    docs = output / "docs"
    docs.mkdir()
    chapters = {}
    titles = {}
    for slug in CHAPTERS:
        raw = (REPO / "docs" / f"{slug}.md").read_bytes()
        chapters[slug] = raw.decode("utf-8")
        titles[slug] = chapters[slug].splitlines()[0].removeprefix("# ")
        (docs / f"{slug}.md").write_bytes(raw)

    index = ["# iOSparkle", "", f"> {OVERVIEW}", "", AGENT_ROUTING, "", "## Documentation", ""]
    corpus = [f"# iOSparkle\n\n{OVERVIEW}\n"]
    overview_links = []
    for slug, markdown in chapters.items():
        title = titles[slug]
        description = CHAPTERS[slug]
        lines = markdown.splitlines()
        renderer = Markdown(chapter_link)
        heading = renderer.blocks(lines[:1])
        body = renderer.blocks(lines[1:])
        article = f"""<header class="chapter-heading">
  {heading}
  <div class="chapter-actions">
    <a href="../{slug}.md" data-raw-markdown>Raw Markdown</a>
    <button class="button" type="button" data-copy="chapter"><span>Copy .md</span></button>
  </div>
</header>
{body}"""
        write_page(docs / slug / "index.html", f"{title} | iOSparkle", description,
                   "../../", docs_layout(titles, article, slug), docs=True)
        overview_links.append(
            f'<div><dt><a href="./{slug}/">{escape(title)}</a></dt>'
            f'<dd>{escape(description)}</dd></div>'
        )
        index.append(f"- [{title}](./docs/{slug}.md): {description}")
        corpus.append(markdown)

    (output / "agent").mkdir()
    index += ["", "## Agent resources", ""]
    for target, (source, title, description) in AGENT_FILES.items():
        raw = (REPO / source).read_bytes()
        (output / target).write_bytes(raw)
        index.append(f"- [{title}](./{target}): {description}")
        corpus.append(raw.decode("utf-8"))
    index += ["", "## Optional", "", "- [Full text](./llms-full.txt): All chapters and agent resources in one file."]

    (output / "llms.txt").write_text("\n".join(index) + "\n", encoding="utf-8")
    (output / "llms-full.txt").write_text("\n\n".join(corpus), encoding="utf-8")
    article = f"""<h1 id="documentation">Documentation</h1>
<p>Set up, publish, and audit development updates with iOSparkle.</p>
<dl class="docs-index">{"".join(overview_links)}</dl>
<p><a href="../llms.txt">Agent index and raw Markdown</a></p>"""
    write_page(docs / "index.html", "Documentation | iOSparkle", OVERVIEW,
               "../", docs_layout(titles, article), docs=True)


def main():
    with TemporaryDirectory(prefix="site-build-", dir=SITE) as temporary:
        output = Path(temporary) / "public"
        output.mkdir()
        build(output)
        if PUBLIC.exists():
            shutil.rmtree(PUBLIC)
        output.rename(PUBLIC)
    print(f"Built site/public ({len(CHAPTERS)} chapters)")


if __name__ == "__main__":
    main()
