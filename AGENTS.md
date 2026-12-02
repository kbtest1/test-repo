# Agent instructions

This repository holds two unrelated projects and leftover placeholder files at the root. Identify the part first, then use the commands for that part.

| Part | What it is | Command |
| --- | --- | --- |
| `slack-ai-app/` | Slack Bolt bot in Node ESM that answers with OpenAI | `cd slack-ai-app && npm install` |
| `website/` | Static event site, no build step | `npx serve website` at the repository root |

The repository has no tests, no lint script, and no CI.

## Root placeholders

- `app.js` contains one newline and no code.
- `package-lock.json` is an empty lockfile. The root has no `package.json`, so `npm install` at the root fails with `ENOENT ... package.json`. Run npm only inside `slack-ai-app/`.
- `README.md` is filler text.

## slack-ai-app

- Setup, scripts, and environment variables: `slack-ai-app/README.md` and `slack-ai-app/.env.example`. The code also reads `PORT` (default `3000`) and `NODE_ENV`, which `.env.example` does not list.
- `npm start` runs `node src/index.js`; `npm run dev` runs the same file under `nodemon`. The entry point is `slack-ai-app/src/index.js`.
- Neither command starts the app: `npm start` exits with code 1, and `npm run dev` prints the same error while `nodemon` keeps watching. Both report `SyntaxError: Named export 'App' not found`, because `@slack/bolt` 3.x is CommonJS and `slack-ai-app/package.json` sets `"type": "module"`. Report it; fix it only in a task about the Slack app.

## website

- Follow `website/README.md`. The site has no `package.json`. Serve `website/` as the site root so the relative links in `website/index.html` resolve.
