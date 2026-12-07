# iOSparkle website

Build and preview from the repository root with Python 3.9 or newer.

```sh
python3 site/build.py
python3 -m http.server -d site/public
```

To regenerate the committed Open Graph social cards (`og-en.png`, `og-zh-hans.png`,
`og-zh-hant.png`), `apple-touch-icon.png`, and `favicon.png` in `site/assets/`:

```sh
python3 site/render_assets.py
```

Open http://localhost:8000/ for the site and append `?theme=light` or
`?theme=dark` to preview either palette. The build regenerates the ignored
`site/public/` directory. Edit the canonical Markdown in `docs/` and
`skills/iosparkle-integrate/` to update the reader and agent resources.

Reader pages are built in English at `/`, Simplified Chinese at `/zh-hans/`,
and Traditional Chinese at `/zh-hant/`. Keep `docs/zh-Hans/` and
`docs/zh-Hant/` in step with each English chapter: same headings and code
blocks, with links to sibling chapters in the same folder. `llms.txt`,
`llms-full.txt`, and `agent/` are built from the English sources only.

Deploy to `https://iosparkle.justinyan.app/` on Cloudflare Workers Static
Assets with Wrangler using `site/wrangler.jsonc`:

```sh
python3 site/build.py
npx --yes wrangler deploy --config site/wrangler.jsonc
```

Run `./scripts/verify-site.sh` to check every built page's links, language
menu, and raw mirrors in all three languages. Impeccable scans the shared
assets, homepage, docs index, and Quickstart on disk in each language. It also
scans each language's homepage and Quickstart in both themes at desktop and
mobile sizes, then measures the 390px topbar. Set `CHROME_PATH` if Chrome is installed at a custom location, or
`IMPECCABLE_BIN` to select a local detector.
