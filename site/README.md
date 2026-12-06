# iOSparkle website

Build and preview from the repository root with Python 3.9 or newer.

```sh
python3 site/build.py
python3 -m http.server -d site/public
```

Open http://localhost:8000/ for the site and append `?theme=light` or
`?theme=dark` to preview either palette. The build regenerates the ignored
`site/public/` directory. Edit the canonical Markdown in `docs/` and
`skills/iosparkle-integrate/` to update the reader and agent resources.

GitHub Pages serves the build at the project path or a custom domain. Set the
Pages source to **GitHub Actions** and allow `v*` tags in the `github-pages`
environment if it restricts deployments. The release workflow deploys on tag
pushes when Pages is configured for Actions. For Cloudflare Workers Static
Assets, deploy to `https://iosparkle.justinyan.app/` with Wrangler using
`site/wrangler.jsonc`:

```sh
python3 site/build.py
npx --yes wrangler deploy --config site/wrangler.jsonc
```

Run `./scripts/verify-site.sh` to check every built page's links and raw mirrors.
Impeccable scans the shared assets, homepage, docs index, and Quickstart on disk.
It also scans the homepage and Quickstart in both themes at desktop and mobile
sizes. Set `CHROME_PATH` if Chrome is installed at a custom location, or
`IMPECCABLE_BIN` to select a local detector.
