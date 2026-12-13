import assert from 'node:assert/strict';
import { mkdirSync, mkdtempSync, rmSync, unlinkSync, writeFileSync } from 'node:fs';
import { homedir, tmpdir } from 'node:os';
import { join } from 'node:path';
import test, { after, beforeEach } from 'node:test';

// `src/services/openAiClient.js` builds its client at import time, so a dummy
// key keeps the module importable. No request is made.
process.env.OPENAI_API_KEY ??= 'test-key';

const { ANALYTICS_EVENTS, createAnalytics, sanitizeProperties, utcDay } = await import(
  '../src/services/analytics.js'
);
const { createFileInstallStore, createMemoryInstallStore, resolveMarkerPath } = await import(
  '../src/services/installMarker.js'
);
const { registerMessageHandler } = await import('../src/handlers/messageHandler.js');
const { FALLBACK_REPLY } = await import('../src/services/openAiClient.js');

const realFetch = globalThis.fetch;
const INSTALL_ID_KEYS = ['install_id', 'first_run_at', 'first_run_day'];
const BLOCKED_PROPERTIES = [
  'text',
  'prompt',
  'output',
  'user_id',
  'user_name',
  'channel_name',
  'channel_id',
  'user_key_raw'
];

let sent = [];
// Distinct from the hard-coded ts values a few tests use below: the handler
// de-duplicates a journey by ts, so a repeated value would be dropped.
let nextTs = 1000;
const tempDirs = [];

function recorder() {
  return async (url, init) => {
    sent.push({ url: String(url), body: JSON.parse(init.body) });
    return { ok: true, status: 200 };
  };
}

function markerPath() {
  const dir = mkdtempSync(join(tmpdir(), 'slack-ai-install-'));

  tempDirs.push(dir);

  return join(dir, 'analytics-install.json');
}

async function flush() {
  for (let pass = 0; pass < 3; pass += 1) {
    // eslint-disable-next-line no-await-in-loop
    await new Promise((resolve) => setImmediate(resolve));
  }
}

function client(overrides = {}) {
  return createAnalytics({ fetchImpl: recorder(), ...overrides });
}

beforeEach(() => {
  sent = [];
  globalThis.fetch = recorder();
  process.env.ANALYTICS_API_KEY = 'phc_test_key';
  process.env.ANALYTICS_USER_SALT = 'test-salt';
  delete process.env.ANALYTICS_TEST_CHANNEL_IDS;
  delete process.env.ANALYTICS_TEST_USER_IDS;
});

after(() => {
  globalThis.fetch = realFetch;
  delete process.env.ANALYTICS_API_KEY;
  delete process.env.ANALYTICS_USER_SALT;

  for (const dir of tempDirs) rmSync(dir, { recursive: true, force: true });

  try {
    unlinkSync(join(homedir(), '.slack-ai-app', 'analytics-install.json'));
    rmSync(join(homedir(), '.slack-ai-app'), { recursive: true, force: true });
  } catch {
    // Nothing to clean up.
  }
});

test('first_run fires once on the first run', async () => {
  const analytics = client({ installStore: createMemoryInstallStore() });

  assert.equal(analytics.recordFirstRun({ teamId: 'T123' }), true);
  await flush();

  assert.equal(sent.length, 1);
  assert.equal(sent[0].body.event, ANALYTICS_EVENTS.FIRST_RUN);
  assert.equal(sent[0].body.event, 'first_run');
  assert.equal(sent[0].body.distinct_id, 'T123', 'team-level identity, no user');

  const properties = sent[0].body.properties;

  assert.equal(properties.team_id, 'T123');
  assert.equal(properties.day, utcDay(Date.now()));
  assert.match(properties.install_key, /^[0-9a-f]{32}$/);
  assert.equal(properties.user_key, undefined, 'no user at startup, so no user_key');
});

test('a restart does not fire it twice', async () => {
  const path = markerPath();
  const first = client({ installStore: createFileInstallStore(path) });

  assert.equal(first.recordFirstRun({ teamId: 'T123' }), true);
  await flush();

  // A restart: a new client over the same data directory.
  const restarted = client({ installStore: createFileInstallStore(path) });

  assert.equal(restarted.recordFirstRun({ teamId: 'T123' }), false);
  await flush();

  assert.equal(sent.length, 1, 'the marker survives the restart');
  assert.equal(sent[0].body.event, 'first_run');
  assert.equal(first.recordFirstRun({ teamId: 'T123' }), false, 'the same process does not repeat it either');
  await flush();

  assert.equal(sent.length, 1);
});

test('the install event is written to no marker while analytics is off', async () => {
  delete process.env.ANALYTICS_API_KEY;

  const path = markerPath();
  const off = client({ installStore: createFileInstallStore(path) });

  assert.equal(off.recordFirstRun({ teamId: 'T123' }), false);
  await flush();
  assert.deepEqual(sent, []);

  // Analytics is enabled later: the first run with analytics on still counts.
  process.env.ANALYTICS_API_KEY = 'phc_test_key';

  const on = client({ installStore: createFileInstallStore(path) });

  assert.equal(on.recordFirstRun({ teamId: 'T123' }), true);
  await flush();
  assert.equal(sent.length, 1);
});

test('a test channel or test user suppresses the install event', async () => {
  process.env.ANALYTICS_TEST_CHANNEL_IDS = 'C_TEST';
  process.env.ANALYTICS_TEST_USER_IDS = 'U_QA';

  const analytics = client({ installStore: createMemoryInstallStore() });

  assert.equal(analytics.recordFirstRun({ teamId: 'T123', channel: 'C_TEST' }), false);
  assert.equal(analytics.recordFirstRun({ teamId: 'T123', userId: 'U_QA' }), false);
  await flush();

  assert.deepEqual(sent, []);
  assert.equal(
    analytics.recordFirstRun({ teamId: 'T123' }),
    true,
    'suppressed test traffic must not consume the install marker'
  );
  await flush();
  assert.equal(sent.length, 1);
  assert.equal(sent[0].body.properties.team_id, 'T123');
});

test('the payload carries no blocked property', async () => {
  const analytics = client({ installStore: createMemoryInstallStore() });

  analytics.recordFirstRun({ teamId: 'T123', userId: 'U1' });
  await flush();

  const properties = sent[0].body.properties;
  const serialized = JSON.stringify(sent);

  for (const key of BLOCKED_PROPERTIES) {
    if (key === 'user_id') {
      assert.equal('user_id' in properties, false);
      continue;
    }

    assert.equal(key in properties, false, `${key} must not be sent`);
  }

  assert.deepEqual(
    properties,
    sanitizeProperties(properties),
    'every property survives the allow-list unchanged'
  );

  for (const key of INSTALL_ID_KEYS) {
    assert.equal(key in properties, false, `${key} stays local`);
  }

  assert.equal(serialized.includes('U1'), false, 'no raw Slack user id');
  assert.equal(/[0-9a-f]{32}/.test(properties.install_key), true);
  assert.equal(serialized.includes(properties.install_key.slice(0, 8)), true);
});

test('the day is the UTC day the run started, not the send day', async () => {
  const calls = [Date.parse('2026-03-01T23:59:30.000Z'), Date.parse('2026-03-02T00:00:10.000Z')];
  const analytics = client({
    installStore: createMemoryInstallStore(),
    now: () => calls.shift() ?? Date.parse('2026-03-02T00:00:10.000Z')
  });

  assert.equal(analytics.recordFirstRun({ teamId: 'T123' }), true);
  await flush();

  assert.equal(sent[0].body.properties.day, '2026-03-01');
  assert.equal(sent[0].body.timestamp, '2026-03-02T00:00:10.000Z');
});

test('the first successful reply carries the day of that reply', async () => {
  const store = createMemoryInstallStore();
  const analytics = client({ installStore: store });

  analytics.recordFirstRun({ teamId: 'T123' });
  await flush();
  sent = [];

  const handlers = {};

  registerMessageHandler(
    {
      message: (fn) => {
        handlers.message = fn;
      },
      command: () => {}
    },
    { complete: async () => 'assistant reply', analyticsClient: analytics }
  );

  const run = (payload) =>
    handlers.message({
      message: payload,
      client: { conversations: { replies: async () => ({ messages: [] }) } },
      say: async () => {},
      logger: { error() {} },
      context: { botUserId: 'UBOT', teamId: 'T123' }
    });

  await run({ type: 'message', user: 'U1', text: 'hello', channel: 'C123', ts: '1.001' });
  await run({ type: 'message', user: 'U1', text: 'again', channel: 'C123', ts: '1.002' });
  await flush();

  const replies = sent.filter((request) => request.body.event === ANALYTICS_EVENTS.REPLY_POSTED);

  assert.equal(replies.length, 2);
  assert.equal(replies[0].body.properties.first_reply_day, utcDay(Date.now()));
  assert.equal('first_reply_day' in replies[1].body.properties, false, 'only the first reply');
});

function handlerHarness(analyticsClient, { complete = async () => 'assistant reply' } = {}) {
  const handlers = {};

  registerMessageHandler(
    {
      message: (fn) => {
        handlers.message = fn;
      },
      command: () => {}
    },
    { complete, analyticsClient }
  );

  return (overrides = {}) => {
    // The handler de-duplicates on the message ts, so every call needs a fresh
    // value from the shared counter.
    nextTs += 1;

    return handlers.message({
      message: {
        type: 'message',
        user: 'U1',
        text: 'hello',
        channel: 'C123',
        ts: `1.${String(nextTs).padStart(3, '0')}`,
        ...overrides
      },
      client: { conversations: { replies: async () => ({ messages: [] }) } },
      say: async () => {},
      logger: { error() {} },
      context: { botUserId: 'UBOT', teamId: 'T123' }
    });
  };
}

test('the install key joins the install event to its replies', async () => {
  const path = markerPath();
  const analytics = client({ installStore: createFileInstallStore(path) });

  analytics.recordFirstRun({ teamId: 'T123' });
  await flush();

  const run = handlerHarness(analytics);

  await run();
  await flush();

  const firstRun = sent.find((request) => request.body.event === 'first_run');
  const reply = sent.find((request) => request.body.event === 'reply_posted');

  assert.match(firstRun.body.properties.install_key, /^[0-9a-f]{32}$/);
  assert.equal(
    reply.body.properties.install_key,
    firstRun.body.properties.install_key,
    'both events carry the same install key'
  );
  assert.equal(reply.body.properties.first_reply_day, utcDay(Date.now()));
});

test('a fallback reply does not consume the first reply day', async () => {
  const store = createMemoryInstallStore();
  const analytics = client({ installStore: store });

  analytics.recordFirstRun({ teamId: 'T123' });
  await flush();
  sent = [];

  const run = handlerHarness(analytics, { complete: async () => FALLBACK_REPLY });

  await run();
  await flush();

  const reply = sent.find((request) => request.body.event === 'reply_posted');

  assert.equal(reply.body.properties.outcome, 'fallback');
  assert.equal('first_reply_day' in reply.body.properties, false);
  assert.equal('first_reply_day' in store.read(), false, 'the marker stays open for the first real answer');
});

test('a reply without an install marker carries no first reply day', async () => {
  const analytics = client({ installStore: createMemoryInstallStore() });
  const run = handlerHarness(analytics);

  await run();
  await flush();

  const reply = sent.find((request) => request.body.event === 'reply_posted');

  assert.equal(reply.body.properties.outcome, 'ok');
  assert.equal('first_reply_day' in reply.body.properties, false);
});

test('a corrupt marker file is rewritten instead of blocking the install event', async () => {
  const path = markerPath();

  mkdirSync(join(path, '..'), { recursive: true });
  writeFileSync(path, 'not json');

  const analytics = client({ installStore: createFileInstallStore(path) });

  assert.equal(analytics.recordFirstRun({ teamId: 'T123' }), true);
  await flush();

  assert.equal(sent.length, 1);
  assert.equal(sent[0].body.event, 'first_run');
  assert.equal(client({ installStore: createFileInstallStore(path) }).recordFirstRun(), false, 'the marker is valid again');
});

test('the marker directory comes from ANALYTICS_INSTALL_STATE_DIR', () => {
  const dir = markerPath().replace(/\/analytics-install\.json$/, '');
  const path = resolveMarkerPath({ ANALYTICS_INSTALL_STATE_DIR: dir });

  assert.equal(path, join(dir, 'analytics-install.json'));
});

test('an unwritable data directory still emits first_run once', async () => {
  // A regular file where the directory should be: creating the directory fails
  // for every user, which is the same failure the production image hits.
  const blocker = join(markerPath(), 'blocker');

  mkdirSync(blocker, { recursive: true });
  writeFileSync(join(blocker, 'file'), '');

  const path = resolveMarkerPath({ ANALYTICS_INSTALL_STATE_DIR: join(blocker, 'file', 'state') });

  assert.equal(path, join(homedir(), '.slack-ai-app', 'analytics-install.json'), 'falls back to home');

  const first = client({ installStore: createFileInstallStore(path) });

  assert.equal(first.recordFirstRun({ teamId: 'T123' }), true);
  await flush();
  assert.equal(sent.length, 1);

  const restarted = client({ installStore: createFileInstallStore(path) });

  assert.equal(restarted.recordFirstRun({ teamId: 'T123' }), false);
  await flush();
  assert.equal(sent.length, 1, 'the fallback marker dedupes a restart too');
});
