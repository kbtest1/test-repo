import { createServer } from 'node:http';

// Smallest readiness signal for a container. It serves only when PORT is set
// and it needs no Slack or OpenAI credentials: it answers while the app starts
// and reports ready once Bolt has started.
export function startHealthServer({ port = process.env.PORT, log = () => {} } = {}) {
  if (port === undefined || port === null || port === '') return null;

  let ready = false;

  const server = createServer((request, response) => {
    if (request.method !== 'GET' || request.url !== '/health') {
      response.writeHead(404);
      response.end();
      return;
    }

    response.writeHead(ready ? 200 : 503, { 'content-type': 'application/json' });
    response.end(JSON.stringify({ status: ready ? 'ok' : 'starting' }));
  });

  server.listen(Number(port), () => log(`Health check listening on port ${port}`));

  return {
    server,
    markReady() {
      ready = true;
    }
  };
}
