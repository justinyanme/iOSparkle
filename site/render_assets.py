#!/usr/bin/env python3
"""Render supersampled OG cards (1200x630), apple-touch-icon (180x180), and favicon (32x32)."""

import os
import shutil
import subprocess
import sys
import tempfile
from html import escape
from pathlib import Path

sys.dont_write_bytecode = True

OUT_DIR = Path(__file__).resolve().parent / "assets"

CARDS = {
    "en": {
        "file": "og-en.png",
        "lang": "en",
        "headline": "Self-updates for<br>iOS dev builds.",
        "subtitle": 'Publish four static files from CI to update dev builds <span class="nw">in-app</span> with zero App Store residue.',
        "pill_stack": "SwiftUI &amp; UIKit · Static HTTPS",
        "phone_installed": "MyApp Dev · Installed 1.3.9 (117)",
        "alert_title": "MyApp Dev Update Available",
        "alert_later": "Later",
        "alert_update": "Update",
    },
    "zh-hans": {
        "file": "og-zh-hans.png",
        "lang": "zh-Hans",
        "headline": "iOS 开发<br>App 内自更新",
        "subtitle": "在 CI 中发布四个静态文件，<br>让开发构建在 App 内完成更新，App Store 版本零残留。",
        "pill_stack": "SwiftUI 与 UIKit · 纯静态 HTTPS",
        "phone_installed": "MyApp Dev · 已安装：1.3.9 (117)",
        "alert_title": "发现新版本",
        "alert_later": "稍后",
        "alert_update": "更新",
    },
    "zh-hant": {
        "file": "og-zh-hant.png",
        "lang": "zh-Hant",
        "headline": "iOS 開發<br>App 內自動更新",
        "subtitle": "在 CI 中發佈四個靜態檔案，<br>讓開發組建直接在 App 內更新，App Store 版本零殘留。",
        "pill_stack": "SwiftUI 與 UIKit · 純靜態 HTTPS",
        "phone_installed": "MyApp Dev · 已安裝：1.3.9 (117)",
        "alert_title": "有可用更新",
        "alert_later": "稍後",
        "alert_update": "更新",
    },
}

SPARKLE_SVG = """<svg viewBox="0 0 1024 1024" aria-hidden="true">
  <path d="M760 552v112a184 184 0 0 1-184 184H360a184 184 0 0 1-184-184V448a184 184 0 0 1 184-184h112" fill="none" stroke="#ededef" stroke-width="68" stroke-linecap="round"/>
  <path d="m716 152 44 116 116 44-116 44-44 116-44-116-116-44 116-44Z" fill="#f1c177"/>
</svg>"""


def find_chrome():
    env_chrome = os.environ.get("CHROME_PATH")
    if env_chrome:
        if os.access(env_chrome, os.X_OK):
            return env_chrome
        raise SystemExit(f"CHROME_PATH is not executable: {env_chrome}")
    mac_chrome = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
    if os.access(mac_chrome, os.X_OK):
        return mac_chrome
    for name in ("google-chrome", "chromium", "chromium-browser"):
        found = shutil.which(name)
        if found:
            return found
    raise SystemExit("Chrome or Chromium is required to render assets. Set CHROME_PATH to its executable.")


def og_html(spec):
    return f"""<!doctype html>
<html lang="{spec['lang']}">
<head>
<meta charset="utf-8">
<style>
  :root {{
    --sans: system-ui, -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, "Helvetica Neue", Arial, sans-serif;
    --mono: ui-monospace, "SF Mono", Menlo, Consolas, "Liberation Mono", monospace;
    --ink: #ededef;
    --muted: #a2a2a8;
    --amber: #f1c177;
  }}
  :root:lang(zh-Hans) {{
    --sans: system-ui, -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, "Helvetica Neue", Arial, "PingFang SC", "Hiragino Sans GB", "Noto Sans CJK SC", "Noto Sans SC", "Source Han Sans SC", "Microsoft YaHei UI", "Microsoft YaHei", sans-serif;
    --mono: ui-monospace, "SF Mono", Menlo, Consolas, "Liberation Mono", "Noto Sans Mono CJK SC", "PingFang SC", "Microsoft YaHei UI", monospace;
  }}
  :root:lang(zh-Hant) {{
    --sans: system-ui, -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, "Helvetica Neue", Arial, "PingFang TC", "PingFang HK", "Noto Sans CJK TC", "Noto Sans TC", "Source Han Sans TC", "Microsoft JhengHei UI", "Microsoft JhengHei", sans-serif;
    --mono: ui-monospace, "SF Mono", Menlo, Consolas, "Liberation Mono", "Noto Sans Mono CJK TC", "PingFang TC", "PingFang HK", "Microsoft JhengHei UI", monospace;
  }}
  * {{ box-sizing: border-box; }}
  html, body {{
    margin: 0;
    width: 1200px;
    height: 630px;
    overflow: hidden;
    background: #111113;
    color: var(--ink);
    font-family: var(--sans);
  }}
  :is(:lang(zh-Hans), :lang(zh-Hant)) {{
    font-synthesis-weight: none;
    font-synthesis-style: none;
    text-spacing-trim: space-first;
    text-autospace: normal;
  }}
  .canvas {{
    position: relative;
    width: 1200px;
    height: 630px;
    overflow: hidden;
    background-color: #111113;
    background-image:
      radial-gradient(ellipse 560px 420px at 78% 54%, rgba(241, 193, 119, 0.09), transparent 70%),
      radial-gradient(ellipse 620px 460px at 26% 24%, rgba(45, 50, 62, 0.55), transparent 72%),
      radial-gradient(ellipse 520px 380px at 74% 84%, rgba(50, 50, 56, 0.42), transparent 68%);
    box-shadow: inset 0 0 0 1px rgba(237, 237, 239, 0.09);
  }}
  .left {{
    position: absolute;
    left: 76px;
    top: 74px;
    bottom: 82px;
    width: 590px;
    display: flex;
    flex-direction: column;
    justify-content: space-between;
  }}
  .brand {{
    display: flex;
    align-items: center;
    gap: 12px;
  }}
  .brand-badge {{
    width: 44px;
    height: 44px;
    border-radius: 10px;
    background: #1c1c1f;
    border: 1px solid rgba(237, 237, 239, 0.14);
    display: flex;
    align-items: center;
    justify-content: center;
    flex: none;
  }}
  .brand-badge svg {{
    width: 34px;
    height: 34px;
  }}
  .brand-name {{
    font-size: 26px;
    font-weight: 650;
    letter-spacing: -0.02em;
    color: var(--ink);
    line-height: 1;
  }}
  :is(:lang(zh-Hans), :lang(zh-Hant)) .brand-name {{
    font-weight: 600;
  }}
  .copy {{
    display: flex;
    flex-direction: column;
    gap: 18px;
  }}
  h1 {{
    margin: 0;
    font-size: 58px;
    line-height: 1.06;
    font-weight: 700;
    letter-spacing: -0.03em;
    color: var(--ink);
  }}
  :is(:lang(zh-Hans), :lang(zh-Hant)) h1 {{
    font-size: 56px;
    line-height: 1.18;
    font-weight: 600;
    letter-spacing: 0;
  }}
  .subtitle {{
    margin: 0;
    font-size: 20.5px;
    line-height: 1.48;
    color: var(--muted);
    max-width: 536px;
  }}
  .nw {{ white-space: nowrap; }}
  :is(:lang(zh-Hans), :lang(zh-Hant)) .subtitle {{
    line-height: 1.56;
  }}
  .pills {{
    display: flex;
    align-items: center;
    gap: 10px;
  }}
  .pill {{
    height: 36px;
    padding: 0 14px;
    border-radius: 999px;
    background: #1c1c1f;
    border: 1px solid rgba(237, 237, 239, 0.14);
    display: inline-flex;
    align-items: center;
    gap: 8px;
    font-size: 13.5px;
    font-weight: 500;
    color: var(--muted);
    white-space: nowrap;
  }}
  .pill-mono {{
    color: var(--ink);
    font-family: var(--mono);
    font-size: 13px;
  }}
  .dot {{
    width: 8px;
    height: 8px;
    border-radius: 999px;
    background: var(--amber);
    flex: none;
  }}
  .phone {{
    position: absolute;
    right: 76px;
    top: 68px;
    width: 384px;
    height: 680px;
    border: 10px solid #080809;
    border-radius: 58px;
    outline: 1px solid #4b4b50;
    outline-offset: -2px;
    background: #18181b;
    box-shadow: 0 24px 60px rgba(0, 0, 0, 0.65);
    padding: 14px 18px 24px;
    overflow: hidden;
    font-variant-numeric: tabular-nums;
  }}
  .island {{
    position: absolute;
    top: 12px;
    left: 50%;
    transform: translateX(-50%);
    width: 104px;
    height: 28px;
    border-radius: 999px;
    background: #090c10;
    box-shadow: inset 0 0 0 1px rgba(255, 255, 255, 0.08);
    z-index: 3;
  }}
  .status {{
    position: relative;
    z-index: 2;
    display: flex;
    align-items: center;
    justify-content: space-between;
    height: 28px;
    padding-inline: 12px;
    font-size: 15px;
    font-weight: 600;
    color: var(--ink);
    line-height: 1;
  }}
  .installed {{
    position: relative;
    z-index: 2;
    margin: 26px 0 0;
    text-align: center;
    font-size: 14.5px;
    font-weight: 500;
    color: var(--muted);
  }}
  .scrim {{
    position: absolute;
    inset: 46px 0 0;
    z-index: 1;
    background: linear-gradient(to bottom, transparent, rgba(0, 0, 0, 0.38) 18px);
  }}
  .alert {{
    position: absolute;
    top: 196px;
    left: 22px;
    right: 22px;
    z-index: 4;
    border-radius: 22px;
    background: #222226;
    outline: 1px solid rgba(237, 237, 239, 0.16);
    outline-offset: -1px;
    filter: drop-shadow(0 18px 34px rgba(0, 0, 0, 0.62));
    text-align: center;
    overflow: hidden;
  }}
  .alert-copy {{
    padding: 20px 16px;
  }}
  .alert-title {{
    margin: 0 0 5px;
    font-size: 18.5px;
    font-weight: 650;
    color: var(--ink);
  }}
  :is(:lang(zh-Hans), :lang(zh-Hant)) .alert-title {{
    font-weight: 600;
  }}
  .alert-meta {{
    font-family: var(--mono);
    font-size: 13.5px;
    color: var(--muted);
  }}
  .alert-actions {{
    display: grid;
    grid-template-columns: 1fr 1fr;
    border-top: 1px solid rgba(237, 237, 239, 0.14);
    font-size: 17px;
  }}
  .alert-later {{
    padding: 13px 8px;
    color: var(--muted);
  }}
  .alert-update {{
    padding: 13px 8px;
    border-left: 1px solid rgba(237, 237, 239, 0.14);
    color: var(--amber);
    font-weight: 650;
  }}
  :is(:lang(zh-Hans), :lang(zh-Hant)) .alert-update {{
    font-weight: 600;
  }}
</style>
</head>
<body>
  <div class="canvas">
    <div class="left">
      <div class="brand">
        <div class="brand-badge">{SPARKLE_SVG}</div>
        <span class="brand-name">iOSparkle</span>
      </div>
      <div class="copy">
        <h1>{spec['headline']}</h1>
        <p class="subtitle">{spec['subtitle']}</p>
      </div>
      <div class="pills">
        <div class="pill"><span class="dot"></span><span class="pill-mono">iosparkle audit-appstore · exit 0</span></div>
        <div class="pill">{spec['pill_stack']}</div>
      </div>
    </div>
    <div class="phone">
      <div class="island"></div>
      <div class="status">
        <span>9:41</span>
        <svg viewBox="0 0 38 12" width="44" height="14" aria-hidden="true" fill="currentColor">
          <rect x="1" y="7.5" width="2.2" height="2.5" rx="0.6"/>
          <rect x="5" y="5.8" width="2.2" height="4.2" rx="0.6"/>
          <rect x="9" y="4" width="2.2" height="6" rx="0.6"/>
          <rect x="13" y="2" width="2.2" height="8" rx="0.6"/>
          <rect x="20" y="2" width="15" height="8" rx="2" fill="none" stroke="currentColor"/>
          <rect x="22" y="4" width="11" height="4" rx="1"/><path d="M36 4h1v4h-1z"/>
        </svg>
      </div>
      <p class="installed">{escape(spec['phone_installed'])}</p>
      <div class="scrim"></div>
      <div class="alert">
        <div class="alert-copy">
          <p class="alert-title">{escape(spec['alert_title'])}</p>
          <span class="alert-meta">1.4.0 (118) · 79806e2 · 24.4 MB</span>
        </div>
        <div class="alert-actions">
          <span class="alert-later">{escape(spec['alert_later'])}</span>
          <span class="alert-update">{escape(spec['alert_update'])}</span>
        </div>
      </div>
    </div>
  </div>
</body>
</html>"""


def icon_html(size, rounded):
    rx = ' rx="224"' if rounded else ""
    bg = "transparent" if rounded else "#1c1c1f"
    return f"""<!doctype html>
<html><meta charset="utf-8"><style>
html, body {{ margin: 0; width: {size}px; height: {size}px; overflow: hidden; background: {bg}; }}
svg {{ display: block; width: {size}px; height: {size}px; }}
</style><body>
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024">
  <rect width="1024" height="1024"{rx} fill="#1c1c1f"/>
  <path d="M760 552v112a184 184 0 0 1-184 184H360a184 184 0 0 1-184-184V448a184 184 0 0 1 184-184h112" fill="none" stroke="#ededef" stroke-width="68" stroke-linecap="round"/>
  <path d="m716 152 44 116 116 44-116 44-44 116-44-116-116-44 116-44Z" fill="#f1c177"/>
</svg>
</body></html>"""


def render_png(chrome, html, width, height, dest, transparent=False, scale=2):
    with tempfile.TemporaryDirectory() as tmp:
        tmp_path = Path(tmp)
        html_file = tmp_path / "page.html"
        raw_png = tmp_path / "raw.png"
        html_file.write_text(html, encoding="utf-8")
        cmd = [
            chrome,
            "--headless",
            "--disable-gpu",
            "--no-first-run",
            "--no-default-browser-check",
            "--hide-scrollbars",
            f"--force-device-scale-factor={scale}",
            f"--window-size={width},{height}",
            f"--screenshot={raw_png}",
        ]
        if transparent:
            cmd.append("--default-background-color=00000000")
        cmd.append(html_file.as_uri())
        subprocess.run(cmd, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        subprocess.run(
            ["sips", "-z", str(height), str(width), str(raw_png), "--out", str(dest)],
            check=True,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )


def main():
    chrome = find_chrome()
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    for spec in CARDS.values():
        render_png(chrome, og_html(spec), 1200, 630, OUT_DIR / spec["file"], transparent=False, scale=2)
    render_png(chrome, icon_html(180, rounded=False), 180, 180, OUT_DIR / "apple-touch-icon.png", transparent=False, scale=2)
    render_png(chrome, icon_html(32, rounded=True), 32, 32, OUT_DIR / "favicon.png", transparent=True, scale=4)
    print(f"Rendered 5 PNG assets to {OUT_DIR}")


if __name__ == "__main__":
    main()
