# Slack AI Assistant 👀

This project scaffolds a Slack app that uses the Slack Bolt framework together with the OpenAI API to deliver AI-assisted conversations directly in Slack. It comes with a simple event-driven architecture, development tooling, and guidance on how to configure secrets for local development.

## Features

- Responds to channel messages and `/ask-ai` slash command with OpenAI-powered answers
- Built with the [Slack Bolt](https://slack.dev/bolt-js) framework and the official [OpenAI Node SDK](https://github.com/openai/openai-node)
- Structured handlers and services to keep your AI logic modular
- Uses Socket Mode for local development without setting up a public URL

## Project Structure

```
slack-ai-app/
├── package.json
├── README.md
├── .env.example
├── src
│   ├── index.js
│   ├── handlers
│   │   └── messageHandler.js
│   └── services
│       ├── analytics.js
│       ├── installMarker.js
│       └── openAiClient.js
├── scripts
│   └── verify-analytics.mjs
└── test
    ├── activation.test.js
    ├── analytics.test.js
    └── messageHandlerBehavior.test.js
```

- `src/index.js` wires the Slack Bolt app, registers event handlers, and starts the app.
- `src/handlers/messageHandler.js` contains the chat message and slash command logic.
- `src/services/openAiClient.js` exports a convenience wrapper around the OpenAI chat completion API.
- `src/services/analytics.js` is the optional, provider-agnostic analytics client described below.

## Getting Started

Requires Node.js 22 or newer.

1. **Install dependencies**

   ```bash
   npm ci
   ```

2. **Duplicate the environment template**

   ```bash
   cp .env.example .env
   ```

3. **Fill in the required environment variables**

   - `SLACK_BOT_TOKEN`
   - `SLACK_SIGNING_SECRET`
   - `SLACK_APP_TOKEN`
   - `OPENAI_API_KEY`

   These should match the credentials from your Slack app configuration and OpenAI account.

4. **Run the development server**

   ```bash
   npm run dev
   ```

   This uses Socket Mode, so you do not need to expose a public URL. Make sure Socket Mode is enabled in your Slack app configuration.

5. **Deploying**

   For production deployments, disable Socket Mode and provide a public URL for Slack requests or host the app in an environment where Socket Mode is supported.

## Environment Variables

See `.env.example` for the full list of supported variables. The Bolt app accepts optional tuning parameters:

- `MODEL` – Override the default OpenAI chat model (defaults to `gpt-4o-mini`).
- `SYSTEM_PROMPT` – Custom system message to steer the assistant behaviour.
- `MAX_TOKENS` – Maximum number of tokens to generate in responses.

### Product analytics (optional)

Analytics is off by default. When `ANALYTICS_API_KEY` is empty, every capture call is a no-op and the app makes no analytics request.

- `ANALYTICS_API_KEY` – Project API key of a PostHog-compatible capture endpoint. Enables tracking when set.
- `ANALYTICS_HOST` – Capture endpoint base URL. Defaults to `https://us.i.posthog.com`. Events are POSTed to `<ANALYTICS_HOST>/capture/`. It must use `https:`; plain `http:` is accepted only for `localhost` and `127.0.0.1`.
- `ANALYTICS_USER_SALT` – Secret salt for hashing Slack user ids into the `user_key` property. Required for per-user metrics, and also required for `install_key`: without it a `first_run` event carries no install key, so install counts and the install→first-reply join cannot be computed. Without it, events carry the team id only. Use a long random value and keep it stable: a new salt splits user history.
- `ANALYTICS_TEST_CHANNEL_IDS` – Comma-separated Slack channel ids that are never tracked.
- `ANALYTICS_TEST_USER_IDS` – Comma-separated Slack user ids that are never tracked.
- `ANALYTICS_INSTALL_STATE_DIR` – Directory of the first-run marker that makes `first_run` fire once. Defaults to `data/` next to the app, then to `~/.slack-ai-app/` when that directory cannot be written. A new or misspelled directory starts a new install count, because the app cannot tell a fresh deployment from a typo: check the value before a release, and keep it on persistent storage.

To check delivery as soon as a key exists:

```bash
npm run verify:analytics
```

The command sends one `message_received` event for the test identity `T_VERIFY_ANALYTICS` / `U_VERIFY_ANALYTICS`, prints the HTTP status and the provider response, and exits non-zero when no key is configured or the request fails. It proves the transport and that the endpoint accepts the event. It does not prove dashboard rendering, property typing, or that the event reaches a specific insight.

To prove the activation join end to end, offline and without a provider:

```bash
cd slack-ai-app && npm run proof:activation
```

The command starts a capture stub on `127.0.0.1`, runs the real startup path and
the real message handler as separate app processes against a temporary marker
directory, appends every received POST body to NDJSON, loads that file into a
PostHog-shaped table with the mapping view `events`, and runs
`docs/analytics/activation-queries.sql` unchanged. It prints the A1 rows for the
1-day and 7-day windows, the unkeyed install count, and the per-event columns the
wire left NULL. It exits non-zero unless both mutation controls change the
printed values: a run with no `ANALYTICS_USER_SALT` must report `n/a` with a
visible unkeyed count, and a copy of the query with the 1-day window widened to
2 days must move an activated count. It needs no network, no key and no merge.

The Slack AI journey emits these events:

| Event | When it fires |
| --- | --- |
| `first_run` | The app started with analytics enabled for the first time on this install. |
| `message_received` | A person's message passed the bot and test-traffic filters. |
| `thread_context_loaded` | The thread history was fetched, with `context_message_count`. |
| `model_completion_finished` | The model call returned, with `duration_ms` and `outcome`. |
| `reply_posted` | The reply was posted to Slack. |
| `handler_failed` | A journey step failed, with `failed_step` and `error_type`. |
| `ask_ai_command_invoked` | The `/ask-ai` slash command was used. |

Payload rules:

- Identity keeps the Slack team id readable, because it is the group key. A raw Slack user id is never sent: it becomes `user_key`, the first 32 hex characters of `HMAC-SHA256(ANALYTICS_USER_SALT, user id)`. The same person always maps to the same value, and the id cannot be reversed without the salt. With no salt configured, events carry `team_id` only, so team-level metrics still work and per-user metrics do not.
- Event properties are an allow-list, so message text, prompts, model output, channel names, user names and secrets are never sent.
- `model_completion_finished` and `reply_posted` carry `outcome`: `ok` for a real answer, `fallback` when the model returned no usable text and the app sent its fixed fallback reply. The reply text itself is unchanged.
- `first_run` records only `day`, `team_id` when known, `user_key` when a salt is set, and `install_key`: the first 32 hex characters of `HMAC-SHA256(ANALYTICS_USER_SALT, install id)`, where the install id is a random value created on first start and kept in a local marker file. It groups one install without identifying a person.
- Once the marker exists, every event carries the same `install_key`, so an install's events join across days. When no team id is known, `distinct_id` is the `install_key` instead of a shared placeholder, so two installs never merge.
- There is no channel or user id at startup, so `ANALYTICS_TEST_CHANNEL_IDS` and `ANALYTICS_TEST_USER_IDS` cannot suppress `first_run`. For a smoke test, leave `ANALYTICS_API_KEY` empty, or delete the marker file afterwards.
- The first-run marker is `data/analytics-install.json` under this directory (git-ignored), or `analytics-install.json` in `ANALYTICS_INSTALL_STATE_DIR` when that is set. It holds the install id and the first `started` day, and it is what makes a restart emit nothing. Delete the file only when you want a new install counted. The marker is written only when analytics is on, so adding `ANALYTICS_API_KEY` later still emits the event. A path that is writable but wrong, such as a typo, is used without a warning: the app sees an empty directory and counts a new install, so verify the value before a release.
- When the directory cannot be created or written, the marker falls back to `~/.slack-ai-app/analytics-install.json`, so a read-only app directory still counts the install. The production image gives the `node` user no write access to `/app`; in a container, set `ANALYTICS_INSTALL_STATE_DIR` to a mounted volume so the marker survives a container that is recreated.
- `reply_posted` carries `first_reply_day` once per install, on the first reply with `outcome: ok`, so time to first reply is computable against `first_run` on the shared `install_key`.
- `day` is the UTC calendar day (`YYYY-MM-DD`) on which the step started, so a journey that crosses midnight stays on its start day.
- Message and reply lengths are reported as coarse buckets such as `1-200`, never as exact lengths.
- Messages from bots, from a configured test channel or test user, and Slack retries of the same message `ts` produce no events. `/ask-ai` invocations from a configured test user are skipped too.
- A failing analytics provider never delays or breaks a reply.

## Testing

The app uses the Node.js built-in test runner. Node.js 22 or newer is required.

```bash
npm test
```

The tests run offline: each test injects its own `complete` function and replaces the analytics transport with a recorder, so no request leaves the machine.

## Extending the App

- Add new handlers in `src/handlers` and register them in `src/index.js`.
- Use the OpenAI client wrapper to add tools such as function calling or embeddings.
- Implement persistence for conversation history or user preferences.

## Production Deployment

The repository ships a production `Dockerfile` for this app. It installs production dependencies with `npm ci --omit=dev`, runs as the non-root user `node` (uid 1000), and starts the app with `node src/index.js`.

### Node version constraint

The `Dockerfile` and `.nvmrc` pin Node **24.22.3** so that builds are reproducible: it is the version the lockfile was generated with. `@slack/bolt` 5.1.0 also runs on Node 22.23.5, and the test suite passes on both versions. Node 20 is outside the supported range, because `package.json` requires Node 22 or newer.

### Required environment variables

The app checks the environment before it loads any third-party module:

- `SLACK_BOT_TOKEN` – bot token (`xoxb-...`)
- `SLACK_SIGNING_SECRET` – app signing secret
- `SLACK_APP_TOKEN` – app-level token for Socket Mode (`xapp-...`)
- `OPENAI_API_KEY` – OpenAI API key

Optional: `MODEL`, `SYSTEM_PROMPT`, `MAX_TOKENS`, and `PORT` (see the health endpoint below).

A run with a missing variable prints every missing variable name and exits with code 1.

A run with dummy values for all four variables does not exit immediately. Bolt 5 retries the Socket Mode connection instead of exiting, so stop the container yourself. When Slack answers and rejects the credentials, the run ends with code 1 and `invalid_auth`.

Pass the variables at run time. Do not bake them into the image.

### Build and run the image

```bash
docker build -t slack-ai-app .
docker run --rm -e SLACK_BOT_TOKEN -e SLACK_SIGNING_SECRET -e SLACK_APP_TOKEN -e OPENAI_API_KEY slack-ai-app
```

The app uses Socket Mode, so the container needs outbound network access to Slack and to the OpenAI API. It does not need an inbound public URL.

### Health endpoint

The health endpoint is disabled by default. Set `PORT` to enable it:

```bash
docker run --rm -e PORT=3000 ... -p 3000:3000 slack-ai-app
```

- `GET /health` returns `503 {"status":"connecting"}` until Bolt has connected, then `200 {"status":"ready"}`.
- Any other path returns `404 {"status":"not_found"}`.

## License

MIT
