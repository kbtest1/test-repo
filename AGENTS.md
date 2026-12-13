# Agent instructions

This repository holds unrelated projects and leftover placeholder files at the root. Identify the part first, then use the commands for that part.

| Part | What it is | Command |
| --- | --- | --- |
| `slack-ai-app/` | Slack Bolt bot in Node ESM that answers with OpenAI | `cd slack-ai-app` then `npm ci` when `package-lock.json` is tracked there, otherwise `npm install --package-lock=false` |
| `website/` (if present) | Static event site, no build step | `npx serve website` at the repository root |

For test, lint, and CI jobs, read the `scripts` in the part's `package.json` and `.github/workflows/`; do not assume either exists. Inside `slack-ai-app`, `npm test` runs the tests when the scripts hold `test`, and exits 1 with `Missing script: "test"` when they hold only `start` and `dev`. Measured 2026-12-05 at `main` `b55a463` on Node 22.23.5: the repository has no `.github/workflows/` directory and `slack-ai-app` has only `start` and `dev`. When the tree holds `.github/workflows/ci.yml`, the CI-check change has landed. Install with the `git ls-files` rule above, and run `npm test` only when the scripts hold `test`; measured 2026-12-05 on the seven-PR tree, `npm test` exits 0 with 27 tests.

## Root placeholders

- `app.js` contains one newline and no code.
- `package-lock.json` is an empty lockfile stub and the repository root holds no `package.json`. Run npm only in a directory that holds the `package.json` you are changing; `npm install`, `npm ci`, and `npm test` fail with `ENOENT ... package.json` at the root. While this lockfile is tracked, a stray root `npm install` rewrites its `name` field, so restore it with `git checkout -- package-lock.json`; when the file is absent and `.gitignore` lists `/package-lock.json`, the same stray install leaves `git status` clean.
- `README.md` is a reader-facing README, either placeholder text or a description of both apps that may list run commands; it is not the instruction file. For setup, use the lockfile rule above and `slack-ai-app/README.md` plus `slack-ai-app/.env.example`; when `slack-ai-app/SETUP.md` and `slack-ai-app/slack-app-manifest.json` exist, read `SETUP.md` first and take the Slack scopes and events from the manifest.

## slack-ai-app

- Run `git ls-files slack-ai-app/package-lock.json` before you install. A printed path means the lockfile is tracked: use `npm ci`. No output means the lockfile is absent, as measured 2026-12-05 at `main` `b55a463`: `npm install` writes an untracked `slack-ai-app/package-lock.json`, `npm ci` exits 1 with `EUSAGE ... can only install with an existing package-lock.json`, and a later merge of a branch that adds that path aborts with `untracked working tree files would be overwritten by merge`. Then use `npm install --package-lock=false` and remove the untracked file before a merge.
- Setup, scripts, and environment variables: `slack-ai-app/README.md` and `slack-ai-app/.env.example`; when `slack-ai-app/SETUP.md` and `slack-ai-app/slack-app-manifest.json` exist, read `SETUP.md` first and take the Slack scopes and events from the manifest. The `git ls-files` lockfile rule above decides the install command even when another file gives one. The code in `slack-ai-app/src/` reads `PORT` (default `3000`) and `NODE_ENV`; both are optional and `.env.example` omits them; `NODE_ENV` changes only the log level. When the tree holds the health endpoint (the app logs `Health endpoint listening on port` and `slack-ai-app/Dockerfile` exists), `PORT` also starts a `/health` HTTP server on that port and the endpoint is disabled when `PORT` is unset; until that lands, `PORT` changes only the port. When the tree holds the install marker (`.env.example` lists `ANALYTICS_INSTALL_STATE_DIR`, from PR#35), that variable is optional: it sets the directory of the install marker, which defaults to `data/` next to the app and falls back to `~/.slack-ai-app/` when that directory cannot be written (the image from PR#30 runs as `node`, and `/app` is not writable), so set the variable to a mounted path when installs must survive a recreated container. Set every other variable the code reads, including any that `.env.example` omits: the analytics variables listed in `SETUP.md` step 4 when they exist (from PR#27).
- `npm start` runs `node src/index.js`; `npm run dev` runs the same file under `nodemon`. The entry point is `slack-ai-app/src/index.js`.
- If `npm start` exits with code 1, read the first error line, then read the installed `@slack/bolt` version from `slack-ai-app/node_modules/@slack/bolt/package.json`. A first line `Missing required environment variables: ...` means the code checks configuration at startup, as measured 2026-12-05 with the dependency refresh landed and `@slack/bolt` 5.1.0: copy `slack-ai-app/.env.example` to `slack-ai-app/.env`, fill every variable the message names, and run again. The copied placeholders are non-empty, so they satisfy the startup check and the app starts; a placeholder left in place then fails later as `invalid_auth` from Slack, so replace every placeholder with a real value. A first line `SyntaxError: Named export 'App' not found` means the installed `@slack/bolt` is a 3.x (CommonJS) release while `slack-ai-app/package.json` sets `"type": "module"`; measured 2026-12-05 at `main` `b55a463` on Node 22.23.5, the range `^3.17.1` resolves to `@slack/bolt` 3.22.0 and the error appears. `npm run dev` shows the same error while `nodemon` keeps watching. Report it; fix it only in a task about the Slack app.

## website

- If `website/index.html` exists, follow `website/README.md` and serve `website/` as the site root with `npx serve website` at the repository root, so the relative links in `website/index.html` resolve. The site has no `package.json`.

## If an instruction here is wrong

If a command in this file fails, or a path it names does not exist, and the working tree is at the commit the instruction was written for, report it.
When your session has the `report_instruction_issue` tool, call it with `instruction_type` `repo_instruction_file`, `source` `AGENTS.md`, and `repo_id` `github.com/kbtest1/test-repo`; include the file path, the line, the command that failed, and the observed output.
If your session has no such tool, tell the user instead. File one report per wrong instruction. Do not rewrite `AGENTS.md` unless the task asks for it.
