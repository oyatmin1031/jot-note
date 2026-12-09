## Agent skills

### Issue tracker

Issues and specs are tracked as local markdown files under `.scratch/`. See `docs/agents/issue-tracker.md`.

### Triage labels

Uses the five default canonical triage labels (`needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`). See `docs/agents/triage-labels.md`.

### Domain docs

Single-context layout (`GLOSSARY.md` and `docs/adr/` at the repo root). See `docs/agents/domain.md`.

## Git and releases

- Commit directly to `main` with short English messages in the existing style (`feat:`, `fix:`, `docs:`, `chore:`). Run `swift test` first.
- Commit, push, or release only when asked.
- This repository is public. Commit with the GitHub noreply address already set in this repository's git config, never a personal email.
- Push only `main` and release tags. Older local branches may contain a personal email.
- Pushing a `vX.Y.Z` tag publishes a release that installed apps update to. Never move or reuse a published tag; fix problems with a new version.
