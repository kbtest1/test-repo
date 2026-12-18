import http from 'node:http';
import { App, LogLevel } from '@slack/bolt';
import { config } from 'dotenv';
import { registerMessageHandler } from './handlers/messageHandler.js';

config();

if (!process.env.SLACK_BOT_TOKEN || !process.env.SLACK_SIGNING_SECRET) {
  throw new Error('Missing Slack credentials. Please set SLACK_BOT_TOKEN and SLACK_SIGNING_SECRET.');
}

const app = new App({
  token: process.env.SLACK_BOT_TOKEN,
  signingSecret: process.env.SLACK_SIGNING_SECRET,
  socketMode: true,
  appToken: process.env.SLACK_APP_TOKEN,
  logLevel: process.env.NODE_ENV === 'production' ? LogLevel.INFO : LogLevel.DEBUG
});

registerMessageHandler(app);

let boltConnected = false;

function sendJson(response, statusCode, payload) {
  response.writeHead(statusCode, { 'content-type': 'application/json' });
  response.end(JSON.stringify(payload));
}

function createHealthServer() {
  return http.createServer((request, response) => {
    const path = (request.url ?? '/').split('?')[0];

    if (path !== '/health') {
      sendJson(response, 404, { status: 'not_found' });
      return;
    }

    if (boltConnected) {
      sendJson(response, 200, { status: 'ready' });
      return;
    }

    sendJson(response, 503, { status: 'connecting' });
  });
}

function startHealthServer(port) {
  const server = createHealthServer();

  server.on('error', (error) => {
    // eslint-disable-next-line no-console
    console.error('Failed to start the health endpoint', error);
    process.exit(1);
  });

  // Loopback only: this worker is outbound-only, so the health endpoint must
  // stay unreachable from outside the container.
  server.listen(port, '127.0.0.1', () => {
    // eslint-disable-next-line no-console
    console.log(`Health endpoint listening on port ${port}`);
  });
}

async function start() {
  const port = Number(process.env.PORT ?? 3000);

  if (process.env.PORT) {
    startHealthServer(port);
  }

  await app.start(port);

  boltConnected = true;
  // eslint-disable-next-line no-console
  console.log(`⚡️ Slack AI Assistant is running on port ${port}`);
}

let failed = false;

function failDeterministically(error) {
  // Both the awaited app.start() and Bolt's own socket-mode promise can reject
  // for the same bad token. Report the first one only.
  if (failed) return;
  failed = true;

  const reason = error instanceof Error ? error.message : String(error);

  // One stable line, no stack: one bad token must not print two crash shapes.
  process.exitCode = 1;

  // Print after Bolt's own socket-mode diagnostic has landed, so the app's
  // message is always the last line instead of racing it, and exit once the
  // line is flushed.
  setTimeout(() => {
    process.stderr.write(`Failed to start Slack AI Assistant: ${reason}\n`, () => {
      process.exit(1);
    });
  }, 25);
}

// Bolt's Socket Mode client can reject after app.start() has settled. Without
// this handler Node prints a raw unhandled-rejection stack instead of the line
// above, so one bad token would produce two different crash shapes.
process.on('unhandledRejection', failDeterministically);

start().catch(failDeterministically);
