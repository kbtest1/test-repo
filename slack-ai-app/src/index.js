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

  server.listen(port, () => {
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

start().catch((error) => {
  // eslint-disable-next-line no-console
  console.error('Failed to start Slack AI Assistant', error);
  process.exit(1);
});
