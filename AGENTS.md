# AGENTS.md

## Agent skills

### Issue tracker

Issues and Wayfinder maps are tracked in GitHub Issues (`justinyanme/iOSparkle`). See `docs/agents/issue-tracker.md`.

### Triage labels

Uses the five default canonical triage labels (`needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`). See `docs/agents/triage-labels.md`.

### Domain docs

Single-context domain layout (`GLOSSARY.md` + `docs/adr/` at repo root). See `docs/agents/domain.md`.

## Verification and release

Run all verification, CLI notarization/release, and site deployments locally. Use `./scripts/verify.sh --fast` for the fast local gate (library tests, CLI tests including subprocess smoke tests, and static site build/link checks; also triggered automatically by `.githooks/pre-push` via `core.hooksPath = .githooks`, which `scripts/verify.sh` configures idempotently). Run `./scripts/verify.sh` (or `./scripts/verify.sh --full`) before merging to execute iOS Simulator UIKit tests, `./scripts/ci-verify-audit.sh` (**App Store Audit** controls), and `./scripts/verify-site.sh`, and deploy the site locally via `npx --yes wrangler deploy --config site/wrangler.jsonc`. Never add or enable GitHub Actions workflows or GitHub-hosted/self-hosted runners on this repository.
