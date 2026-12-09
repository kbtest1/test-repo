# test-repo

A small demonstration repository that holds two independent apps. Neither app
shares code, a backend, or a database with the other.

| App | Folder | What it does |
| --- | --- | --- |
| Slack AI Assistant | [`slack-ai-app/`](slack-ai-app/) | Slack bot that answers messages and `/ask-ai` commands with OpenAI replies |
| Event website | [`website/`](website/) | Static conference landing page with a speaker grid |

## Slack AI Assistant (`slack-ai-app/`)

A Node.js Slack app built on [Slack Bolt](https://slack.dev/bolt-js) that sends
channel messages and `/ask-ai` commands to the OpenAI API. It answers a channel
message in that message's thread, and answers `/ask-ai` in the channel.

- Runs in **Socket Mode**, so you do not need a public URL or a tunnel for local
  development.
- Replies in-thread for channel messages, and loads earlier thread messages to
  give the model conversation context.
- Answers the `/ask-ai` slash command and posts the response in the channel.
- Reads its settings from environment variables (see
  [`slack-ai-app/.env.example`](slack-ai-app/.env.example)).

### Requirements

- Node.js 22 or later
- A Slack app with Socket Mode enabled, plus a bot token, an app-level token,
  and a signing secret
- An OpenAI API key

### Run the Slack app

```bash
cd slack-ai-app
npm install
cp .env.example .env    # then fill in the values
npm run dev             # nodemon, restarts on file changes
```

Use `npm start` to run it once without the watcher.

### Configuration

| Variable | Purpose |
| --- | --- |
| `SLACK_BOT_TOKEN` | Bot token from your Slack app (`xoxb-...`) |
| `SLACK_SIGNING_SECRET` | Signing secret from your Slack app |
| `SLACK_APP_TOKEN` | App-level token for Socket Mode (`xapp-...`) |
| `OPENAI_API_KEY` | OpenAI API key |
| `MODEL` | Optional. Chat model, defaults to `gpt-4o-mini` |
| `SYSTEM_PROMPT` | Optional. System message that steers the assistant |
| `MAX_TOKENS` | Optional. Maximum output tokens, defaults to `600` |
| `PORT` | Optional. Not in `.env.example`. Port value passed to Bolt, defaults to `3000` |
| `NODE_ENV` | Optional. Not in `.env.example`. Set to `production` to lower the log level |

All four variables are required: the Slack tokens let the app connect, and
`OPENAI_API_KEY` lets it answer a message.

### Code layout

```
slack-ai-app/
├── src/
│   ├── index.js                     # checks required env vars, then starts the app
│   ├── app.js                       # builds the Bolt app (Socket Mode) and starts it
│   ├── config.js                    # loads .env and reports missing variables
│   ├── handlers/messageHandler.js   # message events and the /ask-ai command
│   └── services/
│       ├── openAiClient.js          # OpenAI wrapper with thread context
│       └── analytics.js             # product analytics, inert without a key
├── test/                            # node --test suites for the handler and analytics
├── scripts/verify-analytics.mjs     # one-command analytics ingestion check
├── .env.example
└── package.json
```

See [`slack-ai-app/README.md`](slack-ai-app/README.md) for more detail on this
app.

## Event website (`website/`)

A static site with no build step and no framework. It has these sections:
hero, about, speakers, schedule, FAQ, registration call to action, and footer.

### Run the website

Open `website/index.html` in a browser, or serve the folder:

```bash
npx serve website
```

### Speaker grid

Speaker cards come from the `window.SPEAKERS` array in
[`website/speakers.js`](website/speakers.js). Each entry has `name`, `title`,
`company`, `bio`, and `photo`. Put headshots in `website/assets/speakers/`.
Cards render in array order. A card with no `photo` shows the speaker's
initials instead.

Other files:

- `website/main.js` builds the speaker cards and sets the footer year.
- `website/styles.css` holds the theme variables and layout.

See [`website/README.md`](website/README.md) for the asset rules.

## Repository layout

```
test-repo/
├── README.md              # this file
├── .gitignore             # ignores node_modules, .env files, .DS_Store
├── app.js                 # empty placeholder
├── package-lock.json      # empty placeholder if present; neither app reads it
├── slack-ai-app/          # Slack Bolt + OpenAI bot
└── website/               # static event landing page
```

## License

MIT
