import http from 'node:http';
import { formatMissingEnvMessage, getMissingEnvVars } from './config.js';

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

async function main() {
  // Validate the environment before any third-party module is loaded, so a
  // clean checkout always reports the missing variable names instead of a
  // dependency stack trace.
  const missingEnvVars = getMissingEnvVars();

  if (missingEnvVars.length > 0) {
    // eslint-disable-next-line no-console
    console.error(formatMissingEnvMessage(missingEnvVars));
    // Set the code instead of exiting, so the message always flushes.
    process.exitCode = 1;
    return;
  }

  const port = Number(process.env.PORT ?? 3000);

  // Start the health endpoint before Slack connects, so orchestrators see a
  // 503 "connecting" answer instead of a closed port while Bolt retries.
  if (process.env.PORT) {
    startHealthServer(port);
  }

  const { startApp } = await import('./app.js');

  await startApp();

  boltConnected = true;
}

main().catch((error) => {
  // eslint-disable-next-line no-console
  console.error('Failed to start Slack AI Assistant', error);
  process.exit(1);
});
