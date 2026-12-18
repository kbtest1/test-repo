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
└── src
    ├── index.js
    ├── handlers
    │   └── messageHandler.js
    └── services
        └── openAiClient.js
```

- `src/index.js` wires the Slack Bolt app, registers event handlers, and starts the app.
- `src/handlers/messageHandler.js` contains the chat message and slash command logic.
- `src/services/openAiClient.js` exports a convenience wrapper around the OpenAI chat completion API.

## Getting Started

1. **Install dependencies**

   ```bash
   npm install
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

## Extending the App

- Add new handlers in `src/handlers` and register them in `src/index.js`.
- Use the OpenAI client wrapper to add tools such as function calling or embeddings.
- Implement persistence for conversation history or user preferences.

## Production Deployment

The repository ships a production `Dockerfile` for this app. It installs production dependencies with `npm ci --omit=dev`, runs as the non-root user `node` (uid 1000), and starts the app with `node src/index.js`.

### Node version constraint

Node **24.22.3** is required, and both the `Dockerfile` and `.nvmrc` pin that version. `@slack/bolt` 3.x is a CommonJS package that Node exposes to ES module importers only from version 24. Node 20 and Node 22 fail at startup with `SyntaxError: Named export 'App' not found`.

### Required environment variables

The app exits at startup when a required variable is missing:

- `SLACK_BOT_TOKEN` – bot token (`xoxb-...`)
- `SLACK_SIGNING_SECRET` – app signing secret
- `SLACK_APP_TOKEN` – app-level token for Socket Mode (`xapp-...`)
- `OPENAI_API_KEY` – OpenAI API key

Optional: `MODEL`, `SYSTEM_PROMPT`, `MAX_TOKENS`, and `PORT` (see the health endpoint below).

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
docker run --rm -e PORT=3000 ... slack-ai-app
```

The endpoint listens on loopback inside the container, so do not publish a port; a published port cannot reach it. Probe it from inside the container, or from the host through `docker exec`:

```bash
docker exec <container> node -e "fetch('http://127.0.0.1:3000/health').then(async (response) => console.log(response.status, await response.text()))"
```

- `GET /health` returns `503 {"status":"connecting"}` until Bolt has connected, then `200 {"status":"ready"}`.
- Any other path returns `404 {"status":"not_found"}`.

## License

MIT
