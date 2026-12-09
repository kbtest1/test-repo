# Setup

Use this file after the app code is in place. The manifest is the source of truth for scopes and events.

1. Create the app: open https://api.slack.com/apps, choose **Create New App** > **From an app manifest**, pick the workspace, and paste `slack-app-manifest.json`.
2. Open **Settings** > **Socket Mode**, enable Socket Mode, and create an app-level token with the `connections:write` scope; keep the `xapp-` value.
3. Open **Settings** > **Install App**, install the app to the workspace, and keep the bot token (`xoxb-`) and the signing secret.
4. Copy `.env.example` to `.env`, clear every placeholder value, then set `SLACK_BOT_TOKEN`, `SLACK_SIGNING_SECRET`, `SLACK_APP_TOKEN`, and `OPENAI_API_KEY`; a placeholder left in place is not empty, so the app starts and then fails with `invalid_auth` instead of a missing-variable message.
5. Run `npm install` and `npm start` in `slack-ai-app/`, invite the bot to a channel, then send a message or run `/ask-ai`.

The optional `MODEL`, `SYSTEM_PROMPT`, `MAX_TOKENS`, and `PORT` values can stay as they are in `.env.example`.
