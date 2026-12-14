# k1pp

k1pp is the shared kit for the K1 app family (metronome, pitcher, imgedt and later apps). It holds what the apps have in common: design tokens, shared web files, the written spec, release and key scripts, and the LLM playbook. Each app repo gets a copy in its own `k1pp/` folder through `scripts/sync.sh`, so app repos stay self-contained for F-Droid.

## Folder map
- `tokens/`: colors, type scale and spacing as data files
- `web/`: shared CSS and page template
- `spec/`: Settings and Support screen layout, icon family rules
- `scripts/`: `keys.sh` (key helper), `sync.sh` (copy the kit into an app repo), `release.sh` (build, sign, verify, optionally publish), `app.env.example`
- `playbook/`: instructions for an LLM setting up or releasing an app, plus `lessons.log`
- `tests/`: bash tests, run all with `tests/run.sh`

## Rules
- Run `tests/run.sh` before every commit. Push only when all tests pass.
- Docs are loglog `.log` files.
- Never print, log or commit a key, a password or a keystore.
- Commit messages carry no Co-Authored-By and no Claude-Session lines.
- Every script starts with `set -euo pipefail`, passes `shellcheck` and prints usage when run with no arguments.
- Creating the GitHub repo or pushing needs the owner's approval.
