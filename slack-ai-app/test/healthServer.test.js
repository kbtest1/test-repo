import assert from 'node:assert/strict';
import os from 'node:os';
import test from 'node:test';
import { startHealthServer } from '../src/app.js';

function nonLoopbackIpv4() {
  for (const addresses of Object.values(os.networkInterfaces())) {
    for (const address of addresses ?? []) {
      if (address.family === 'IPv4' && !address.internal) {
        return address.address;
      }
    }
  }

  return undefined;
}

function listen(port, host) {
  const server = host === undefined ? startHealthServer(port) : startHealthServer(port, host);

  return new Promise((resolve) => {
    server.once('listening', () => resolve(server));
  });
}

function close(server) {
  return new Promise((resolve) => {
    server.close(() => resolve());
  });
}

const probeAddress = nonLoopbackIpv4();
const skip = probeAddress ? false : 'no non-loopback IPv4 address on this machine';

test(
  'the health server answers a probe on the non-loopback address by default',
  { skip },
  async () => {
    assert.equal(process.env.HOST, undefined, 'HOST must be unset for the default case');

    const server = await listen(0);
    const bound = server.address();

    try {
      // The bind address is the thing under test, so read it, do not assume it.
      assert.equal(bound.address, '0.0.0.0');

      const health = await fetch(`http://${probeAddress}:${bound.port}/health`);
      assert.equal(health.status, 503);
      assert.deepEqual(await health.json(), { status: 'connecting' });

      const other = await fetch(`http://${probeAddress}:${bound.port}/nope`, {
        signal: AbortSignal.timeout(2000)
      });
      assert.equal(other.status, 404);
      assert.deepEqual(await other.json(), { status: 'not_found' });
    } finally {
      await close(server);
    }
  }
);

test('HOST=127.0.0.1 keeps the health server off the non-loopback address', { skip }, async () => {
  const previousHost = process.env.HOST;
  process.env.HOST = '127.0.0.1';

  const server = await listen(0);
  const bound = server.address();

  try {
    // Same call, different printed address: the control must change the value.
    assert.equal(bound.address, '127.0.0.1');

    await assert.rejects(
      fetch(`http://${probeAddress}:${bound.port}/health`, {
        signal: AbortSignal.timeout(2000)
      }),
      (error) => error.cause?.code === 'ECONNREFUSED'
    );

    // Loopback still works, so the rejection above is the bind, not a broken server.
    const health = await fetch(`http://127.0.0.1:${bound.port}/health`);
    assert.equal(health.status, 503);
    assert.deepEqual(await health.json(), { status: 'connecting' });
  } finally {
    await close(server);

    if (previousHost === undefined) {
      delete process.env.HOST;
    } else {
      process.env.HOST = previousHost;
    }
  }
});
