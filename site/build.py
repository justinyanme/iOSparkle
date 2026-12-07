#!/usr/bin/env python3
"""Build the iOSparkle site from the canonical Markdown with Python's stdlib."""

import os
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
SITE_ORIGIN = os.environ.get("SITE_ORIGIN", "https://iosparkle.justinyan.app").rstrip("/")
PAGE = Template((SITE / "page.html").read_text(encoding="utf-8"))
HOME = Template((SITE / "home.html").read_text(encoding="utf-8"))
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
# Pages a reader can link to from home. The localized anchor is the heading at
# the same position in the translated chapter.
HOME_ANCHORS = {"wire_anchor": ("quickstart", "3-wire-it-up"),
                "audit_anchor": ("cli-and-audit", "iosparkle-audit-appstore")}

# Human-facing pages exist in every locale; agent resources stay English-only.
LOCALES = {
    "en": {
        "lang": "en",
        "og_locale": "en_US",
        "og_image": "assets/og-en.png",
        "og_alt": "iOSparkle — Self-updates for iOS dev builds.",
        "prefix": "",
        "source": "docs",
        "short": "EN",
        "name": "English",
        "overview": OVERVIEW,
        "chapters": CHAPTERS,
        "nav_label": "Main navigation",
        "nav_docs": "Docs",
        "language_label": "Language: English",
        "theme_label": "Toggle color theme",
        "footer": "Inspired by Sparkle for macOS; not affiliated with the Sparkle Project or Apple Inc.",
        "faq": "FAQ",
        "copy_title": "Copy manually",
        "copy_label": "Select and copy this text to your clipboard.",
        "copy_close": "Close",
        "table_label": "Scrollable table",
        "anchor_label": "Link to section: {}",
        "pager_label": "Chapter navigation",
        "prev_chapter": "Previous",
        "next_chapter": "Next",
        "docs_title": "Documentation",
        "docs_intro": "Set up, publish, and audit development updates with iOSparkle.",
        "docs_agent": "Agent index and raw Markdown",
        "chapters_label": "Documentation chapters",
        "raw_markdown": "Raw Markdown",
        "copy_md": "Copy .md",
        "home": {
            "hero_title": "Self-updates for iOS dev builds.",
            "hero_subtitle": "Publish four static files from CI to update dev builds in-app with zero App Store residue.",
            "prompt": 'Read <a href="{root}llms.txt" data-agent-index><code>/llms.txt</code></a> and <span class="nw">set up iOSparkle.</span>',
            "copy_for_agent": "Copy for Agent",
            "read_docs": "Read Docs",
            "phone_label": "iOS Developer Updates screen showing installed build 1.3.9 (117) and an Update Available alert for 1.4.0 (118) with Later and Update actions",
            "ios_settings": "Settings",
            "ios_dev_updates": "Developer Updates",
            "ios_installed_header": "INSTALLED BUILD",
            "ios_version": "Version",
            "alert_title": "Update Available",
            "alert_notes": "Faster cold launch and offline cache fixes.",
            "alert_later": "Later",
            "alert_update": "Update",
            "handoff_title": "What will the agent change in your project?",
            "handoff_bundle_title": "Install dev and production side by side",
            "handoff_bundle_text": "The dev build gets its own Bundle ID, such as {bundle_id}.",
            "handoff_framework_title": "The dev build adds the iOSparkle framework",
            "handoff_framework_text": "Developer Updates appears in the app’s settings.",
            "handoff_install_title": "Testers install the dev build",
            "handoff_install_text": "After it’s published, testers install from a webpage once, then update in the app.",
            "handoff_audit_title": "The App Store build is unaffected.",
            "handoff_audit_text": "The agent checks the shipping archive to confirm it contains no iOSparkle.",
            "host_title": "Three lines in your Host App.",
            "host_text": "Use an explicit build flag so only development builds check your Channel.",
            "host_link": "Wire it up in SwiftUI or UIKit",
            "channel_title": "Four static files on your Channel.",
            "channel_text": "Publish them to any static HTTPS host.",
            "file_feed": "Current build and release notes",
            "file_manifest": "Install instructions for iOS",
            "file_ipa": "Signed development build",
            "file_index": "First-time install page",
            "channel_link": "Read the Channel spec",
            "audit_title": "Zero bytes in the App Store.",
            "audit_text": "Run the App Store Audit on each shipping archive before you upload it.",
            "audit_link": "See the five audit checks",
        },
    },
    "zh-hans": {
        "lang": "zh-Hans",
        "og_locale": "zh_CN",
        "og_image": "assets/og-zh-hans.png",
        "og_alt": "iOSparkle — iOS 开发 App 内自更新",
        "prefix": "zh-hans/",
        "source": "docs/zh-Hans",
        "short": "简",
        "name": "简体中文",
        "overview": "iOSparkle 为 iOS 与 iPadOS 开发构建提供 App 内无线自更新，App Store 构建零残留。",
        "chapters": {
            "quickstart": "配置仅限开发构建的更新，并审计正式归档。",
            "client-sdk": "配置更新器，并在 SwiftUI 或 UIKit 中展示更新。",
            "channel-and-feed-spec": "发布并验证 Channel 中的四个文件。",
            "self-hosting": "通过 HTTPS 提供公开或私有 Channel。",
            "cli-and-audit": "使用 CLI 发布、验证并运行 App Store Audit。",
            "troubleshooting": "诊断更新、安装、发布与审计故障。",
            "faq": "关于签名、设备安装、私有网络与 App Store 合规的解答。",
        },
        "nav_label": "主导航",
        "nav_docs": "文档",
        "language_label": "语言：简体中文",
        "theme_label": "切换配色主题",
        "footer": "受 macOS 上的 Sparkle 启发；与 Sparkle Project 及 Apple Inc. 无关联。",
        "faq": "常见问题",
        "copy_title": "手动复制",
        "copy_label": "请选中以下文本并复制到剪贴板。",
        "copy_close": "关闭",
        "table_label": "可横向滚动表格",
        "anchor_label": "小节链接：{}",
        "pager_label": "章节导览",
        "prev_chapter": "上一章",
        "next_chapter": "下一章",
        "docs_title": "文档",
        "docs_intro": "使用 iOSparkle 配置、发布并审计开发版更新。",
        "docs_agent": "Agent 索引与原始 Markdown",
        "chapters_label": "文档章节",
        "raw_markdown": "原始 Markdown",
        "copy_md": "复制 .md",
        "home": {
            "hero_title": "iOS 开发 App 内自更新",
            "hero_subtitle": "在 CI 中发布四个静态文件，让开发构建在 App 内完成更新，App Store 版本零残留。",
            "prompt": '阅读 <a href="{root}llms.txt" data-agent-index><code>/llms.txt</code></a> 并帮我<span class="nw">配置好 iOSparkle。</span>',
            "copy_for_agent": "复制给 Agent",
            "read_docs": "阅读文档",
            "phone_label": "iOS 开发版更新界面，显示已安装构建 1.3.9 (117) 及 1.4.0 (118)“发现新版本”弹窗（含“稍后”和“更新”操作）",
            "ios_settings": "设置",
            "ios_dev_updates": "开发版更新",
            "ios_installed_header": "已安装构建",
            "ios_version": "版本",
            "alert_title": "发现新版本",
            "alert_notes": "优化冷启动耗时并修复离线缓存问题。",
            "alert_later": "稍后",
            "alert_update": "更新",
            "handoff_title": "Agent 会怎样改动你的项目？",
            "handoff_bundle_title": "开发版可与正式版同时安装",
            "handoff_bundle_text": "开发版使用独立的 Bundle ID，例如 {bundle_id}。",
            "handoff_framework_title": "开发版接入 iOSparkle 框架",
            "handoff_framework_text": "设置里多一个「开发版更新」入口。",
            "handoff_install_title": "测试者安装开发版",
            "handoff_install_text": "发布后，首次从网页安装，之后在 App 内更新。",
            "handoff_audit_title": "App Store 版不受影响。",
            "handoff_audit_text": "Agent 会检查上架包，确认其中不含 iOSparkle。",
            "host_title": "Host App 中只需三行代码",
            "host_text": "用显式编译条件确保只有开发构建会检查你的 Channel。",
            "host_link": "在 SwiftUI 或 UIKit 中接入",
            "channel_title": "Channel 上只需四个静态文件",
            "channel_text": "发布到任意支持 HTTPS 的静态托管即可。",
            "file_feed": "当前构建与更新说明",
            "file_manifest": "iOS 安装清单",
            "file_ipa": "已签名的开发构建",
            "file_index": "首次安装页面",
            "channel_link": "阅读 Channel 规范",
            "audit_title": "App Store 版本零字节残留",
            "audit_text": "每次上传正式归档前，先运行 App Store Audit。",
            "audit_link": "查看五项审计检查",
        },
    },
    "zh-hant": {
        "lang": "zh-Hant",
        "og_locale": "zh_TW",
        "og_image": "assets/og-zh-hant.png",
        "og_alt": "iOSparkle — iOS 開發 App 內自動更新",
        "prefix": "zh-hant/",
        "source": "docs/zh-Hant",
        "short": "繁",
        "name": "繁體中文",
        "overview": "iOSparkle 為 iOS 與 iPadOS 開發組建提供 App 內無線自動更新，App Store 組建零殘留。",
        "chapters": {
            "quickstart": "設定僅限開發組建的更新，並稽核正式封存檔。",
            "client-sdk": "設定更新器，並在 SwiftUI 或 UIKit 中呈現更新。",
            "channel-and-feed-spec": "發佈並驗證 Channel 中的四個檔案。",
            "self-hosting": "透過 HTTPS 提供公開或私有 Channel。",
            "cli-and-audit": "使用 CLI 發佈、驗證並執行 App Store Audit。",
            "troubleshooting": "診斷更新、安裝、發佈與稽核問題。",
            "faq": "關於簽署、裝置安裝、私有網路與 App Store 合規的解答。",
        },
        "nav_label": "主導覽",
        "nav_docs": "文件",
        "language_label": "語言：繁體中文",
        "theme_label": "切換色彩主題",
        "footer": "靈感來自 macOS 上的 Sparkle；與 Sparkle Project 及 Apple Inc. 無關聯。",
        "faq": "常見問題",
        "copy_title": "手動複製",
        "copy_label": "請選取以下文字並複製到剪貼簿。",
        "copy_close": "關閉",
        "table_label": "可橫向捲動表格",
        "anchor_label": "小節連結：{}",
        "pager_label": "章節導覽",
        "prev_chapter": "上一章",
        "next_chapter": "下一章",
        "docs_title": "文件",
        "docs_intro": "使用 iOSparkle 設定、發佈並稽核開發版更新。",
        "docs_agent": "Agent 索引與原始 Markdown",
        "chapters_label": "文件章節",
        "raw_markdown": "原始 Markdown",
        "copy_md": "複製 .md",
        "home": {
            "hero_title": "iOS 開發 App 內自動更新",
            "hero_subtitle": "在 CI 中發佈四個靜態檔案，讓開發組建在 App 內完成更新，App Store 版本零殘留。",
            "prompt": '閱讀 <a href="{root}llms.txt" data-agent-index><code>/llms.txt</code></a> 並幫我<span class="nw">設定好 iOSparkle。</span>',
            "copy_for_agent": "複製給 Agent",
            "read_docs": "閱讀文件",
            "phone_label": "iOS 開發版更新畫面，顯示已安裝組建 1.3.9 (117) 及 1.4.0 (118)「有可用更新」提示（含「稍後」與「更新」動作）",
            "ios_settings": "設定",
            "ios_dev_updates": "開發版更新",
            "ios_installed_header": "已安裝組建",
            "ios_version": "版本",
            "alert_title": "有可用更新",
            "alert_notes": "最佳化冷啟動速度並修正離線快取問題。",
            "alert_later": "稍後",
            "alert_update": "更新",
            "handoff_title": "Agent 會如何修改你的專案？",
            "handoff_bundle_title": "開發版可與正式版同時安裝",
            "handoff_bundle_text": "開發版使用獨立的 Bundle ID，例如 {bundle_id}。",
            "handoff_framework_title": "開發版整合 iOSparkle 框架",
            "handoff_framework_text": "設定裡會新增「開發版更新」選項。",
            "handoff_install_title": "測試人員安裝開發版",
            "handoff_install_text": "發佈後，第一次從網頁安裝，後續直接在 App 內更新。",
            "handoff_audit_title": "App Store 版不受影響。",
            "handoff_audit_text": "Agent 會檢查送審的封存檔，確認裡面沒有 iOSparkle。",
            "host_title": "Host App 只需三行程式碼",
            "host_text": "以明確的編譯條件，確保只有開發組建會檢查你的 Channel。",
            "host_link": "在 SwiftUI 或 UIKit 中整合",
            "channel_title": "Channel 上只需四個靜態檔案",
            "channel_text": "發佈到任何支援 HTTPS 的靜態託管服務即可。",
            "file_feed": "目前組建與版本說明",
            "file_manifest": "iOS 安裝資訊清單",
            "file_ipa": "已簽署的開發組建",
            "file_index": "首次安裝頁面",
            "channel_link": "閱讀 Channel 規格",
            "audit_title": "App Store 版本零位元組殘留",
            "audit_text": "每次上傳正式封存檔前，先執行 App Store Audit。",
            "audit_link": "查看五項稽核檢查",
        },
    },
}
CHECK = (
    '<svg viewBox="0 0 16 16" aria-hidden="true" fill="none" stroke="currentColor" '
    'stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="m3.5 8.5 3 3 6-6.5"/></svg>'
)
CHEVRON = (
    '<svg class="chapter-chevron" viewBox="0 0 16 16" aria-hidden="true" fill="none" '
    'stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round">'
    '<path d="m4 6 4 4 4-4"/></svg>'
)


def chapter_linker(locale, site_root):
    """Map Markdown links in a locale's chapters to that locale's built pages."""
    source = locale["source"]
    routes = {f"{source}/{slug}.md": f"../{slug}/" for slug in CHAPTERS}
    routes.update({path: f"{site_root}{target}" for target, (path, _, _) in AGENT_FILES.items()})

    def chapter_link(url):
        destination = urlsplit(url)
        if destination.scheme or destination.netloc or not destination.path:
            return url
        path = posixpath.normpath(posixpath.join(source, destination.path))
        if path not in routes:
            raise ValueError(f"Unknown documentation link in {source}: {url}")
        return urlunsplit(destination._replace(path=routes[path]))

    return chapter_link


def write_page(output, locale_code, page, title, description, main, docs=False):
    """Write one page. `page` is its path inside a locale tree ('', 'docs/', 'docs/<slug>/')."""
    locale = LOCALES[locale_code]
    depth = (locale["prefix"] + page).count("/")
    site_root = "../" * depth or "./"
    locale_root = "../" * page.count("/") or "./"
    options, alternates, og_alternates = [], [], []
    for code, other in LOCALES.items():
        href = f"{site_root}{other['prefix']}{page}" or "./"
        current = ' aria-current="true"' if code == locale_code else ""
        options.append(
            f'          <a class="lang-option" href="{href}" hreflang="{other["lang"]}" '
            f'lang="{other["lang"]}"{current}><span>{other["name"]}</span>{CHECK}</a>'
        )
        alternates.append(f'  <link rel="alternate" hreflang="{other["lang"]}" href="{href}">')
        if code == "en":
            alternates.append(f'  <link rel="alternate" hreflang="x-default" href="{href}">')
        if code != locale_code:
            og_alternates.append(
                f'  <meta property="og:locale:alternate" content="{escape(other["og_locale"], quote=True)}">'
            )
    canonical_url = f"{SITE_ORIGIN}/{locale['prefix']}{page}"
    og_type = "article" if (docs and page != "docs/") else "website"
    og_image_url = f"{SITE_ORIGIN}/{locale['og_image']}"
    path = output / locale["prefix"] / page / "index.html"
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(PAGE.substitute(
        lang=locale["lang"],
        title=escape(title, quote=True),
        description=escape(description, quote=True),
        site_root=site_root,
        locale_root=locale_root,
        canonical_url=escape(canonical_url, quote=True),
        alternates="\n".join(alternates),
        og_type=escape(og_type, quote=True),
        og_locale=escape(locale["og_locale"], quote=True),
        og_alternates="\n".join(og_alternates),
        og_image_url=escape(og_image_url, quote=True),
        og_image_alt=escape(locale["og_alt"], quote=True),
        nav_label=escape(locale["nav_label"]),
        nav_docs=escape(locale["nav_docs"]),
        docs_current=' aria-current="true"' if docs else "",
        language_label=escape(locale["language_label"]),
        language_short=locale["short"],
        language_options="\n".join(options),
        theme_label=escape(locale["theme_label"]),
        footer=escape(locale["footer"]),
        faq=escape(locale["faq"]),
        copy_title=escape(locale["copy_title"]),
        copy_label=escape(locale["copy_label"]),
        copy_close=escape(locale["copy_close"]),
        main=main,
    ), encoding="utf-8")
    return site_root


def docs_layout(locale, titles, article, site_root, slug=None):
    chapter_base = "../" if slug else "./"
    links = []
    for chapter, title in titles.items():
        current = ' aria-current="page"' if chapter == slug else ""
        links.append(f'<a href="{chapter_base}{chapter}/"{current}>{escape(title)}</a>')
    links = "\n".join(links)
    label = escape(locale["chapters_label"])
    selected = f"{escape(locale['nav_docs'])} · {escape(titles[slug])}" if slug else label
    return f"""<main class="docs">
  <details class="chapter-picker" data-chapter-picker>
    <summary><span>{selected}</span>{CHEVRON}</summary>
    <nav class="chapter-links" aria-label="{label}">{links}</nav>
  </details>
  <aside class="docs-sidebar">
    <nav class="chapter-links" aria-label="{label}">{links}</nav>
    <a class="agent-index" href="{site_root}llms.txt">/llms.txt</a>
  </aside>
  <article class="docs-article">
    {article}
  </article>
</main>"""


def chapter_pager(locale, slugs, index, titles):
    items = []
    if index > 0:
        prev_slug = slugs[index - 1]
        items.append(
            f'  <a class="pager-link pager-prev" href="../{prev_slug}/">'
            f'<span class="pager-dir"><span aria-hidden="true">←</span> {escape(locale["prev_chapter"])}</span>'
            f'<span class="pager-title">{escape(titles[prev_slug])}</span></a>'
        )
    if index + 1 < len(slugs):
        next_slug = slugs[index + 1]
        items.append(
            f'  <a class="pager-link pager-next" href="../{next_slug}/">'
            f'<span class="pager-dir">{escape(locale["next_chapter"])} <span aria-hidden="true">→</span></span>'
            f'<span class="pager-title">{escape(titles[next_slug])}</span></a>'
        )
    return f'<nav class="chapter-pager" aria-label="{escape(locale["pager_label"])}">\n' + "\n".join(items) + "\n</nav>"


def build_locale(output, code, english_headings):
    """Render one locale's docs and home page; return its chapter Markdown and headings."""
    locale = LOCALES[code]
    docs = output / locale["prefix"] / "docs"
    docs.mkdir(parents=True)
    chapters, titles = {}, {}
    for slug in CHAPTERS:
        raw = (REPO / locale["source"] / f"{slug}.md").read_bytes()
        chapters[slug] = raw.decode("utf-8")
        titles[slug] = chapters[slug].splitlines()[0].removeprefix("# ")
        (docs / f"{slug}.md").write_bytes(raw)

    chapter_root = "../" * (locale["prefix"] + "docs/x/").count("/")
    slugs = list(chapters)
    headings = {}
    overview_links = []
    for index, (slug, markdown) in enumerate(chapters.items()):
        title = titles[slug]
        description = locale["chapters"][slug]
        lines = markdown.splitlines()
        renderer = Markdown(
            chapter_linker(locale, chapter_root),
            locale["table_label"],
            locale["anchor_label"],
        )
        heading = renderer.blocks(lines[:1])
        body = renderer.blocks(lines[1:])
        headings[slug] = renderer.headings
        pager = chapter_pager(locale, slugs, index, titles)
        article = f"""<header class="chapter-heading">
  {heading}
  <div class="chapter-actions">
    <a href="../{slug}.md" data-raw-markdown>{escape(locale["raw_markdown"])}</a>
    <button class="button" type="button" data-copy="chapter"><span>{escape(locale["copy_md"])}</span></button>
  </div>
</header>
{body}
{pager}"""
        write_page(output, code, f"docs/{slug}/", f"{title} | iOSparkle", description,
                   docs_layout(locale, titles, article, chapter_root, slug), docs=True)
        overview_links.append(
            f'<li><a class="docs-index-link" href="./{slug}/">'
            f'<span class="docs-index-num" aria-hidden="true">{index + 1:02d}</span>'
            f'<span class="docs-index-copy">'
            f'<span class="docs-index-title">{escape(title)}</span>'
            f'<span class="docs-index-desc">{escape(description)}</span>'
            f'</span>'
            f'<span class="docs-index-arrow" aria-hidden="true">→</span>'
            f'</a></li>'
        )

    docs_root = "../" * (locale["prefix"] + "docs/").count("/")
    article = f"""<h1 id="documentation">{escape(locale["docs_title"])}</h1>
<p class="docs-intro">{escape(locale["docs_intro"])}</p>
<ol class="docs-index">{"".join(overview_links)}</ol>
<p class="docs-agent-note"><a href="{docs_root}llms.txt">/llms.txt</a> · {escape(locale["docs_agent"])}</p>"""
    write_page(output, code, "docs/", f"{locale['docs_title']} | iOSparkle", locale["overview"],
               docs_layout(locale, titles, article, docs_root), docs=True)

    english_headings = english_headings or headings
    home = dict(locale["home"])
    home_root = "../" * locale["prefix"].count("/") or "./"
    home["prompt"] = home["prompt"].format(root=home_root)
    home = {key: value if key == "prompt" else escape(value) for key, value in home.items()}
    home["dev_bundle_id"] = "com.example.app.dev"
    home["handoff_bundle_text"] = home["handoff_bundle_text"].format(
        bundle_id=f"<code>{home['dev_bundle_id']}</code>"
    )
    for key, (slug, anchor) in HOME_ANCHORS.items():
        position = english_headings[slug].index(anchor)
        if len(headings[slug]) != len(english_headings[slug]):
            raise ValueError(f"{locale['source']}/{slug}.md must keep the English heading structure")
        home[key] = headings[slug][position]
    write_page(output, code, "", "iOSparkle", locale["overview"], HOME.substitute(home))
    return chapters, titles, headings


def build(output):
    shutil.copytree(SITE / "assets", output / "assets")
    (output / ".nojekyll").touch()
    for legal in ("LICENSE", "TRADEMARKS.md"):
        shutil.copyfile(REPO / legal, output / legal)

    chapters, titles, english_headings = build_locale(output, "en", None)
    for code in LOCALES:
        if code != "en":
            build_locale(output, code, english_headings)

    index = ["# iOSparkle", "", f"> {OVERVIEW}", "", AGENT_ROUTING, "", "## Documentation", ""]
    corpus = [f"# iOSparkle\n\n{OVERVIEW}\n"]
    for slug, markdown in chapters.items():
        index.append(f"- [{titles[slug]}](./docs/{slug}.md): {CHAPTERS[slug]}")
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
    (output / "robots.txt").write_text(
        f"User-agent: *\nAllow: /\n\nSitemap: {SITE_ORIGIN}/sitemap.xml\n",
        encoding="utf-8",
    )
    pages = ("", "docs/", *(f"docs/{slug}/" for slug in CHAPTERS))
    sitemap_lines = [
        '<?xml version="1.0" encoding="UTF-8"?>',
        '<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9"',
        '        xmlns:xhtml="http://www.w3.org/1999/xhtml">',
    ]
    for locale in LOCALES.values():
        for page in pages:
            loc = escape(f"{SITE_ORIGIN}/{locale['prefix']}{page}", quote=True)
            sitemap_lines.append("  <url>")
            sitemap_lines.append(f"    <loc>{loc}</loc>")
            for code, other in LOCALES.items():
                href = escape(f"{SITE_ORIGIN}/{other['prefix']}{page}", quote=True)
                sitemap_lines.append(
                    f'    <xhtml:link rel="alternate" hreflang="{escape(other["lang"], quote=True)}" href="{href}"/>'
                )
                if code == "en":
                    sitemap_lines.append(
                        f'    <xhtml:link rel="alternate" hreflang="x-default" href="{href}"/>'
                    )
            sitemap_lines.append("  </url>")
    sitemap_lines.append("</urlset>")
    (output / "sitemap.xml").write_text("\n".join(sitemap_lines) + "\n", encoding="utf-8")


def main():
    with TemporaryDirectory(prefix="site-build-", dir=SITE) as temporary:
        output = Path(temporary) / "public"
        output.mkdir()
        build(output)
        if PUBLIC.exists():
            shutil.rmtree(PUBLIC)
        output.rename(PUBLIC)
    print(f"Built site/public ({len(CHAPTERS)} chapters in {len(LOCALES)} languages)")


if __name__ == "__main__":
    main()
