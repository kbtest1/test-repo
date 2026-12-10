# Setup

Use this file after the app code is in place. The manifest is the source of truth for scopes and events.

1. Create the app: open https://api.slack.com/apps, choose **Create New App** > **From an app manifest**, pick the workspace, and paste `slack-app-manifest.json`.
2. Open **Settings** > **Socket Mode**, enable Socket Mode, and create an app-level token with the `connections:write` scope; keep the `xapp-` value.
3. Open **Settings** > **Install App**, install the app to the workspace, and keep the bot token (`xoxb-`) and the signing secret.
4. Copy `.env.example` to `.env`, clear every placeholder value, then set `SLACK_BOT_TOKEN`, `SLACK_SIGNING_SECRET`, `SLACK_APP_TOKEN`, and `OPENAI_API_KEY`; a placeholder left in place is not empty, so the app starts and then fails with `invalid_auth` instead of a missing-variable message. Set `ANALYTICS_API_KEY` and `ANALYTICS_HOST` as well, because analytics sends no events while the key is empty; set `ANALYTICS_USER_SALT` if per-user metrics matter (without a salt, events carry the team id only), and set `ANALYTICS_TEST_CHANNEL_IDS` and `ANALYTICS_TEST_USER_IDS` before test traffic. The analytics code and these five variables arrive with the analytics pull request (https://github.com/kbtest1/test-repo/pull/27), and before it lands the app reads none of them.
5. From the repository root, run `git ls-files slack-ai-app/package-lock.json`; a printed path means run `npm ci` in `slack-ai-app/`, and no output means run `npm install --package-lock=false` there; then run `npm start` in `slack-ai-app/`, invite the bot to a channel, and send a message or run `/ask-ai`.

The manifest subscribes message events for public channels only, so messages in DMs and private groups reach the app only through `/ask-ai`.

The optional `MODEL`, `SYSTEM_PROMPT`, and `MAX_TOKENS` values can stay as they are in `.env.example`.

`PORT` is read with a default of 3000 (`src/index.js:22` now, `src/app.js:15` after the startup-check change), it is not in `.env.example`, and set it only to change the port.
