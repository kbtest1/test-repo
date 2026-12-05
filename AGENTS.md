# Agent instructions

This repository holds unrelated projects and leftover placeholder files at the root. Identify the part first, then use the commands for that part.

| Part | What it is | Command |
| --- | --- | --- |
| `slack-ai-app/` | Slack Bolt bot in Node ESM that answers with OpenAI | `cd slack-ai-app` then `npm ci` if `package-lock.json` exists there, otherwise `npm install --package-lock=false` |
| `website/` (if present) | Static event site, no build step | `npx serve website` at the repository root |

For test, lint, and CI jobs, read the `scripts` in the part's `package.json` and `.github/workflows/`; do not assume either exists. On 2026-12-05 `main` has no `.github/workflows/` directory, and `slack-ai-app` has only `start` and `dev`, so `npm test` exits 1 with `Missing script: "test"`.

## Root placeholders

- `app.js` contains one newline and no code.
- `package-lock.json` is an empty lockfile. Run npm only in a directory that holds the `package.json` you are changing; `npm install` and `npm ci` fail with `ENOENT ... package.json` where there is none. `npm install` still rewrites the `name` field in this tracked file, so run `git checkout -- package-lock.json` after a stray run.
- `README.md` holds placeholder or overview text, not instructions.

## slack-ai-app

- `npm install` in `slack-ai-app` writes an untracked `slack-ai-app/package-lock.json`, and a later merge of a branch that adds that path aborts with `untracked working tree files would be overwritten by merge`. `npm ci` works only when that lockfile is tracked; on `main` it exits 1 with `EUSAGE ... can only install with an existing package-lock.json`. Use `npm install --package-lock=false` while the file is absent, and remove the untracked file before a merge.
- Setup, scripts, and environment variables: `slack-ai-app/README.md` and `slack-ai-app/.env.example`. The code in `slack-ai-app/src/` reads `PORT` (default `3000`) and `NODE_ENV`; set every variable the code reads, including any that `.env.example` omits.
- `npm start` runs `node src/index.js`; `npm run dev` runs the same file under `nodemon`. The entry point is `slack-ai-app/src/index.js`.
- If `npm start` exits with code 1, read the first error line. A `SyntaxError: Named export 'App' not found` means the installed `@slack/bolt` is a 3.x (CommonJS) release while `slack-ai-app/package.json` sets `"type": "module"`; read the installed version from `slack-ai-app/node_modules/@slack/bolt/package.json`. Measured 2026-12-05 on Node 22.23.5 with `@slack/bolt` 3.22.0, the version `^3.17.1` resolves today: the error appears. The error depends on the installed Bolt major and on the Node version, so read the version file instead of waiting for the error. `npm run dev` shows the same error while `nodemon` keeps watching. Report it; fix it only in a task about the Slack app.

## website

- If `website/index.html` exists, follow `website/README.md` and serve `website/` as the site root with `npx serve website` at the repository root, so the relative links in `website/index.html` resolve. The site has no `package.json`.

## If an instruction here is wrong

If a command in this file fails, or a path it names does not exist, and the working tree is at the commit the instruction was written for, report it.
When your session has the `report_instruction_issue` tool, call it with `instruction_type` `repo_instruction_file`, `source` `AGENTS.md`, and `repo_id` `github.com/kbtest1/test-repo`; include the file path, the line, the command that failed, and the observed output.
If your session has no such tool, tell the user instead. File one report per wrong instruction. Do not rewrite `AGENTS.md` unless the task asks for it.
