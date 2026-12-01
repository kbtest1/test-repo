import assert from 'node:assert/strict';
import { once } from 'node:events';
import test from 'node:test';

const { startHealthServer } = await import('../src/health.js');

async function get(port, path = '/health') {
  const response = await fetch(`http://127.0.0.1:${port}${path}`);

  return { status: response.status, body: await response.json().catch(() => null) };
}

test('the health route is off when PORT is not set', () => {
  assert.equal(startHealthServer({ port: undefined }), null);
  assert.equal(startHealthServer({ port: '' }), null);
});

test('GET /health needs no credentials and reports readiness', async () => {
  const health = startHealthServer({ port: 0 });

  if (!health.server.listening) await once(health.server, 'listening');

  const { port } = health.server.address();

  assert.deepEqual(await get(port), { status: 503, body: { status: 'starting' } });

  health.markReady();

  assert.deepEqual(await get(port), { status: 200, body: { status: 'ok' } });
  assert.equal((await get(port, '/nope')).status, 404);

  health.server.closeAllConnections();
  await new Promise((resolve) => health.server.close(resolve));
});
