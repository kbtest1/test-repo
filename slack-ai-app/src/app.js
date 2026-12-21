import http from 'node:http';
import { App, LogLevel } from '@slack/bolt';
import { registerMessageHandler } from './handlers/messageHandler.js';

let boltConnected = false;

const DEFAULT_HEALTH_HOST = '0.0.0.0';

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

export function startHealthServer(port, host = process.env.HOST || DEFAULT_HEALTH_HOST) {
  const server = createHealthServer();

  server.on('error', (error) => {
    // eslint-disable-next-line no-console
    console.error('Failed to start the health endpoint', error);
    process.exit(1);
  });

  // A container platform probe arrives on the container address, not loopback,
  // so the default is all interfaces. Set HOST=127.0.0.1 to keep the endpoint
  // reachable from this container only.
  server.listen(port, host, () => {
    // eslint-disable-next-line no-console
    console.log(`Health endpoint listening on ${host}:${port}`);
  });

  return server;
}

export async function startApp() {
  const app = new App({
    token: process.env.SLACK_BOT_TOKEN,
    signingSecret: process.env.SLACK_SIGNING_SECRET,
    socketMode: true,
    appToken: process.env.SLACK_APP_TOKEN,
    logLevel: process.env.NODE_ENV === 'production' ? LogLevel.INFO : LogLevel.DEBUG
  });

  registerMessageHandler(app);

  const port = Number(process.env.PORT ?? 3000);

  if (process.env.PORT) {
    startHealthServer(port);
  }

  await app.start(port);

  boltConnected = true;
  // eslint-disable-next-line no-console
  console.log(`⚡️ Slack AI Assistant is running on port ${port}`);
}
