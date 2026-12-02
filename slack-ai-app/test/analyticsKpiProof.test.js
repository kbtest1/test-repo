// End-to-end proof for the five Slack KPIs (M1-M5) against the analytics
// schema shipped at this commit.
//
// Slack-shaped payloads go through the handler seam (`registerMessageHandler`
// with an injected `complete`), never through Bolt. The analytics module is
// pointed at a local HTTP server that records every captured body, so the
// assertions run over what the app actually sent, not over a fixture. No
// provider exists and none is configured.
//
// Schema notes verified against `src/services/analytics.js` and
// `src/handlers/messageHandler.js` at this commit:
//
//   - Event names carry no `slack_`/`ask_ai_` prefix: `message_received`,
//     `thread_context_loaded`, `model_completion_finished`, `reply_posted`,
//     `handler_failed`, `ask_ai_command_invoked`.
//   - `model_completion_finished` carries both `duration_ms` and `latency_ms`;
//     `reply_posted` and `handler_failed` carry `latency_ms`.
//   - `ALLOWED_PROPERTY_KEYS` is module-private, so this suite reads the list
//     from the shipped source instead of guessing it.
//   - A failing `say` is simulated by throwing, because the handler records
//     `slack_ok: true` for any `say` that returns, even `{ ok: false }`.
//   - A Slack rate-limit error raised while loading the thread has no numeric
//     status, so `classifyErrorClass` reports `unknown_error`, not
//     `rate_limit`. The suite asserts the shipped mapping.

import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { createServer } from 'node:http';
import test, { after, before, beforeEach } from 'node:test';

// `src/services/openAiClient.js` builds its client at import time, so a dummy
// key keeps the module importable. Every test injects its own `complete`.
process.env.OPENAI_API_KEY ??= 'test-key';

const { ANALYTICS_EVENTS, sanitizeProperties } = await import('../src/services/analytics.js');
const { FALLBACK_REPLY } = await import('../src/services/openAiClient.js');
const { registerMessageHandler } = await import('../src/handlers/messageHandler.js');

const ANALYTICS_SOURCE = readFileSync(
  new URL('../src/services/analytics.js', import.meta.url),
  'utf8'
);
const ALLOWED_LIST_MATCH = ANALYTICS_SOURCE.match(/const ALLOWED_PROPERTY_KEYS = \[([\s\S]*?)\];/);

if (!ALLOWED_LIST_MATCH) {
  throw new Error('could not read ALLOWED_PROPERTY_KEYS from src/services/analytics.js');
}

// The shipped allow-list, read from source because the module does not export it.
const ALLOWED_PROPERTY_KEYS = [...ALLOWED_LIST_MATCH[1].matchAll(/'([a-z_]+)'/g)].map(
  (match) => match[1]
);

const UUID_V4 = /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/;
const USER_KEY = /^[0-9a-f]{32}$/;

const realNow = Date.now;
const START_DAY = '2026-11-20';
let clockMs = Date.parse(`${START_DAY}T12:00:00.000Z`);
let server;
let received = [];
let sequence = 0;

function message(overrides = {}) {
  sequence += 1;

  return {
    type: 'message',
    user: 'U1',
    text: 'where is the deployment guide?',
    channel: 'C123',
    team_id: 'T123',
    ts: `1700000000.${String(sequence).padStart(6, '0')}`,
    ...overrides
  };
}

/** Fake sink: records every capture request (path, body, raw text) and answers 200. */
function startSink() {
  received = [];
  server = createServer((request, response) => {
    let raw = '';

    request.on('data', (chunk) => {
      raw += chunk;
    });
    request.on('end', () => {
      received.push({ path: request.url, raw, body: JSON.parse(raw) });

      response.writeHead(200, { 'content-type': 'application/json' });
      response.end('{"status":1}');
    });
  });

  return new Promise((resolve) => {
    server.listen(0, '127.0.0.1', () => {
      process.env.ANALYTICS_HOST = `http://127.0.0.1:${server.address().port}`;
      process.env.ANALYTICS_API_KEY = 'phc_proof_key';
      process.env.ANALYTICS_USER_SALT = 'proof-salt';
      delete process.env.ANALYTICS_TEST_CHANNEL_IDS;
      delete process.env.ANALYTICS_TEST_USER_IDS;
      resolve();
    });
  });
}

function stopSink() {
  if (!server) return Promise.resolve();

  server.closeAllConnections();
  return new Promise((resolve) => server.close(resolve));
}

/**
 * Capture is fire-and-forget, so wait until `expected` bodies arrived, then one
 * quiet pass, so an extra row fails an exact-count assertion.
 */
async function settle(expected) {
  const deadline = realNow() + 5000;

  while (received.length < expected && realNow() < deadline) {
    await new Promise((resolve) => setTimeout(resolve, 5));
  }

  await new Promise((resolve) => setTimeout(resolve, 100));

  return received.map((entry) => entry.body);
}

function harness({ complete = async () => 'assistant reply', replies, sayMode = 'ok' } = {}) {
  const handlers = {};

  registerMessageHandler(
    {
      message: (fn) => {
        handlers.message = fn;
      },
      command: (name, fn) => {
        handlers[`command:${name}`] = fn;
      }
    },
    { complete }
  );

  const said = [];
  const run = (payload) =>
    handlers.message({
      message: payload,
      client: {
        conversations: {
          replies: async () => {
            if (replies instanceof Error) throw replies;
            return { messages: [{ user: 'U2', text: 'earlier question', ts: '1.0' }] };
          }
        }
      },
      say: async (reply) => {
        said.push(reply);

        if (sayMode === 'throw') {
          throw Object.assign(new Error('slack api rejected the reply'), {
            name: 'slack_webapi_platform_error'
          });
        }

        return { ok: true };
      },
      logger: { error() {} },
      context: { botUserId: 'UBOT', teamId: 'T123' }
    });

  return { run, said, handlers };
}

/**
 * One handler attempt with a controlled model, thread read and Slack reply.
 *
 * kinds:
 *   ok           - real reply, Slack accepts it
 *   fallback     - model returns the fallback sentence
 *   model_error  - completion throws a TimeoutError
 *   context_error- conversations.replies throws a Slack rate-limit error
 *   reply_error  - Slack rejects the reply, so the error reply also fails
 */
async function attempt({ ts, kind = 'ok', latency = 100, ...payload } = {}) {
  const complete = async () => {
    clockMs += latency;

    if (kind === 'model_error') {
      throw Object.assign(new Error('upstream timed out after 30000ms'), { name: 'TimeoutError' });
    }

    return kind === 'fallback' ? FALLBACK_REPLY : 'assistant reply';
  };
  const replies =
    kind === 'context_error'
      ? Object.assign(new Error('slack conversations.replies was rate limited'), {
          name: 'slack_webapi_rate_limited_error'
        })
      : undefined;
  const sayMode = kind === 'reply_error' ? 'throw' : 'ok';

  const { run } = harness({ complete, replies, sayMode });

  await run(message({ ts, ...payload }));
}

// ---- KPI query layer --------------------------------------------------------

const EVENT = Object.freeze({
  received: ANALYTICS_EVENTS.MESSAGE_RECEIVED,
  completion: ANALYTICS_EVENTS.MODEL_COMPLETION_FINISHED,
  reply: ANALYTICS_EVENTS.REPLY_POSTED,
  failed: ANALYTICS_EVENTS.HANDLER_FAILED
});
const HANDLED_EVENTS = [EVENT.completion, EVENT.failed, EVENT.reply];
const SMALL_SAMPLE = 30;
const FALLBACK_OUTCOME = 'fallback';

const dayOf = (timestamp) => String(timestamp).slice(0, 10);

/**
 * Attempts of one day, keyed by `request_id` and dated by the day their
 * `message_received` event was captured, so an attempt that crosses midnight
 * stays on its start day.
 */
function attemptsOn(rows, day) {
  const startDay = new Map();

  for (const row of rows) {
    if (row.event === EVENT.received) startDay.set(row.properties.request_id, dayOf(row.timestamp));
  }

  const byAttempt = new Map();

  for (const row of rows) {
    if (startDay.get(row.properties.request_id) !== day) continue;
    if (!byAttempt.has(row.properties.request_id)) byAttempt.set(row.properties.request_id, []);
    byAttempt.get(row.properties.request_id).push(row);
  }

  return byAttempt;
}

function rate(numerator, denominator) {
  if (denominator === 0) return { numerator, denominator, value: 'n/a (no traffic)' };

  return {
    numerator,
    denominator,
    value: `${((numerator / denominator) * 100).toFixed(1)}%`,
    ...(denominator < SMALL_SAMPLE ? { flag: 'small sample' } : {})
  };
}

/** M1: distinct attempts that reached completion, error, or reply. */
function messagesHandled(rows, day) {
  let count = 0;

  for (const attemptRows of attemptsOn(rows, day).values()) {
    if (attemptRows.some((row) => HANDLED_EVENTS.includes(row.event))) count += 1;
  }

  return count;
}

/** M2: attempts whose reply carried real model output and Slack accepted it. */
function replySuccessRate(rows, day) {
  let numerator = 0;

  for (const attemptRows of attemptsOn(rows, day).values()) {
    const delivered = attemptRows.some(
      (row) =>
        row.event === EVENT.reply &&
        row.properties.outcome === 'ok' &&
        row.properties.slack_ok === true
    );

    if (delivered) numerator += 1;
  }

  return rate(numerator, messagesHandled(rows, day));
}

function nearestRank(sorted, p) {
  return sorted[Math.max(Math.ceil((p / 100) * sorted.length), 1) - 1];
}

/** M3: p50 and p95 of latency_ms on non-fallback completions. */
function modelLatency(rows, day) {
  const values = [];

  for (const attemptRows of attemptsOn(rows, day).values()) {
    for (const row of attemptRows) {
      if (row.event === EVENT.completion && row.properties.outcome !== FALLBACK_OUTCOME) {
        values.push(row.properties.latency_ms);
      }
    }
  }

  if (values.length === 0) return { samples: 0, p50: 'n/a (no samples)', p95: 'n/a (no samples)' };

  const sorted = [...values].sort((a, b) => a - b);

  return {
    samples: sorted.length,
    p50: nearestRank(sorted, 50),
    p95: nearestRank(sorted, 95),
    ...(sorted.length < SMALL_SAMPLE ? { flag: 'small sample' } : {})
  };
}

/** M4: attempts that reached a catch block. */
function errorRate(rows, day) {
  let numerator = 0;

  for (const attemptRows of attemptsOn(rows, day).values()) {
    if (attemptRows.some((row) => row.event === EVENT.failed)) numerator += 1;
  }

  return rate(numerator, messagesHandled(rows, day));
}

/** M5: completions that returned the fallback sentence. */
function fallbackRate(rows, day) {
  const completions = [];

  for (const attemptRows of attemptsOn(rows, day).values()) {
    for (const row of attemptRows) {
      if (row.event === EVENT.completion) completions.push(row);
    }
  }

  const numerator = completions.filter((row) => row.properties.outcome === FALLBACK_OUTCOME).length;

  return rate(numerator, completions.length);
}

// ---- tests -----------------------------------------------------------------

before(async () => {
  Date.now = () => clockMs;
  await startSink();
});

beforeEach(async () => {
  await stopSink();
  await startSink();
  clockMs = Date.parse(`${START_DAY}T12:00:00.000Z`);
});

after(async () => {
  await stopSink();
  Date.now = realNow;
  delete process.env.ANALYTICS_API_KEY;
  delete process.env.ANALYTICS_USER_SALT;
  delete process.env.ANALYTICS_HOST;
  delete process.env.ANALYTICS_TEST_CHANNEL_IDS;
  delete process.env.ANALYTICS_TEST_USER_IDS;
});

test('one attempt is four rows with one request_id; a redelivery adds none', async () => {
  const first = message({ ts: '1700000100.000100' });

  await attempt({ ts: first.ts });
  await attempt({ ts: first.ts }); // the same Slack delivery, twice

  let rows = await settle(4);

  assert.equal(rows.length, 4, 'the redelivery adds no captured event');
  assert.deepEqual(
    rows.map((row) => row.event).sort(),
    ['message_received', 'model_completion_finished', 'reply_posted', 'thread_context_loaded'],
    'one attempt emits exactly the four journey events'
  );

  const attemptIds = new Set(rows.map((row) => row.properties.request_id));

  assert.equal(attemptIds.size, 1, 'every event of the attempt shares one request_id');
  assert.match([...attemptIds][0], UUID_V4, 'request_id is a v4 UUID');
  assert.equal(new Set(rows.map((row) => row.properties.source)).size, 1);
  assert.equal(rows[0].properties.source, 'message');
  assert.equal(messagesHandled(rows, START_DAY), 1, 'exactly one countable handled row');

  // Schema shape: the thread flag belongs to `message_received` alone, and the
  // completion carries both timings while the reply carries the attempt latency.
  const byEvent = Object.fromEntries(rows.map((row) => [row.event, row.properties]));

  assert.equal('thread_reply' in byEvent[EVENT.received], true);
  assert.equal('message_length_bucket' in byEvent[EVENT.received], true);
  assert.equal('thread_reply' in byEvent[EVENT.completion], false);
  assert.equal('thread_reply' in byEvent[EVENT.reply], false);
  assert.equal(typeof byEvent[EVENT.completion].duration_ms, 'number');
  assert.equal(typeof byEvent[EVENT.completion].latency_ms, 'number');
  assert.equal(typeof byEvent[EVENT.reply].latency_ms, 'number');
  assert.equal(byEvent[EVENT.reply].slack_ok, true);
  assert.equal(byEvent[EVENT.received].channel_type, 'channel');

  await attempt({ ts: '1700000100.000200' }); // a second person, immediately after

  rows = await settle(8);

  assert.equal(rows.length, 8, 'two back-to-back attempts emit eight rows');
  assert.equal(new Set(rows.map((row) => row.properties.request_id)).size, 2);
  assert.equal(messagesHandled(rows, START_DAY), 2);

  // Negative control: counting rows instead of distinct attempts inflates the
  // count, so request_id dedup is load-bearing.
  assert.ok(rows.length > messagesHandled(rows, START_DAY));
});

test('bot, bot_message, own bot user, test channel and test user leave no row', async () => {
  process.env.ANALYTICS_TEST_CHANNEL_IDS = 'C_TEST';
  process.env.ANALYTICS_TEST_USER_IDS = 'U_QA';

  await attempt({ ts: '1700000200.000100', user: 'U1', bot_id: 'B1' });
  await attempt({ ts: '1700000200.000200', subtype: 'bot_message' });
  await attempt({ ts: '1700000200.000300', user: 'UBOT' }); // the app's own bot user
  await attempt({ ts: '1700000200.000400', channel: 'C_TEST' });
  await attempt({ ts: '1700000200.000500', user: 'U_QA' });

  let rows = await settle(0);

  assert.equal(rows.length, 0, 'no dropped attempt reaches the sink');
  assert.equal(messagesHandled(rows, START_DAY), 0);

  await attempt({ ts: '1700000200.000600' });

  rows = await settle(4);

  assert.equal(rows.length, 4, 'only the human attempt is captured');
  assert.equal(messagesHandled(rows, START_DAY), 1);
});

test('an attempt that crosses midnight is attributed to its start day', async () => {
  clockMs = Date.parse('2026-11-29T23:59:50.000Z');

  await attempt({ ts: '1700000300.000100', latency: 12000 });

  const rows = await settle(4);
  const at = (event) => rows.find((row) => row.event === event).timestamp;

  assert.equal(at(EVENT.received), '2026-11-29T23:59:50.000Z', 'the attempt starts on 11-29');
  assert.equal(at(EVENT.reply), '2026-11-30T00:00:02.000Z', 'and finishes on 11-30');

  assert.equal(messagesHandled(rows, '2026-11-29'), 1, 'counted on the start day');
  assert.equal(messagesHandled(rows, '2026-11-30'), 0, 'not counted after midnight');

  const successRate = replySuccessRate(rows, '2026-11-29');

  assert.deepEqual(successRate, {
    numerator: 1,
    denominator: 1,
    value: '100.0%',
    flag: 'small sample'
  });
  assert.ok(parseFloat(successRate.value) <= 100, 'a rate can never exceed 100%');
  assert.ok(parseFloat(errorRate(rows, '2026-11-29').value) <= 100);
  assert.ok(parseFloat(fallbackRate(rows, '2026-11-29').value) <= 100);
  assert.equal(replySuccessRate(rows, '2026-11-30').value, 'n/a (no traffic)');
});

test('a day with zero attempts reports n/a, never 0 or 0%', async () => {
  const rows = await settle(0);
  const day = '2026-11-21';

  assert.deepEqual(rows, []);
  assert.equal(messagesHandled(rows, day), 0, 'a count of nothing is 0');

  for (const query of [replySuccessRate, errorRate, fallbackRate]) {
    assert.deepEqual(query(rows, day), { numerator: 0, denominator: 0, value: 'n/a (no traffic)' });
  }

  assert.deepEqual(modelLatency(rows, day), {
    samples: 0,
    p50: 'n/a (no samples)',
    p95: 'n/a (no samples)'
  });
});

test('the sink never receives text, ids, tokens or a key outside the allow-list', async () => {
  await attempt({
    ts: '1700000400.000100',
    user: 'U777',
    channel: 'C888',
    text: 'the confidential roadmap question'
  });

  const rows = await settle(4);

  assert.equal(rows.length, 4);
  assert.ok(ALLOWED_PROPERTY_KEYS.length > 0, 'the allow-list was read from source');

  for (const row of rows) {
    for (const key of Object.keys(row.properties)) {
      assert.ok(ALLOWED_PROPERTY_KEYS.includes(key), `unexpected property ${key}`);
    }

    assert.equal(row.properties.channel_type, 'channel', 'only the coarse class');
    assert.match(row.properties.user_key, USER_KEY, 'the user id left as a salted hash');
    assert.match(row.properties.request_id, UUID_V4);
  }

  // The sanitizer is the shipped gate: a key it drops is not on the allow-list.
  assert.deepEqual(sanitizeProperties({ text: 'secret' }), {});
  assert.deepEqual(sanitizeProperties({ channel: 'C888' }), {});

  for (const entry of received) {
    const serialized = entry.raw;

    assert.equal(serialized.includes('the confidential roadmap question'), false);
    assert.equal(serialized.includes('assistant reply'), false);
    assert.equal(serialized.includes('U777'), false);
    assert.equal(serialized.includes('C888'), false);
    assert.equal(
      /xox[baprs]-|xapp-|sk-[A-Za-z0-9]{16,}/.test(serialized),
      false,
      'no token-shaped string'
    );
    // The project key is the transport credential the capture protocol requires,
    // not event data. Nothing else on the wire carries a credential.
    assert.equal(entry.body.api_key, 'phc_proof_key');
  }
});

test('the five KPIs compute from what the sink received', async () => {
  const day = START_DAY;

  // Six attempts, one of them redelivered: two okay replies, one fallback,
  // one model timeout, one thread-read rate limit, one rejected Slack reply.
  await attempt({ ts: '1700000500.000100', latency: 100 }); // ok, Slack ok
  await attempt({ ts: '1700000500.000100', latency: 100 }); // redelivery: no capture
  await attempt({ ts: '1700000500.000200', latency: 200 }); // ok, Slack ok
  await attempt({ ts: '1700000500.000300', latency: 50, kind: 'fallback' }); // fallback
  await attempt({ ts: '1700000500.000400', kind: 'model_error' }); // timeout
  await attempt({ ts: '1700000500.000500', kind: 'context_error' }); // rate limited read
  await attempt({ ts: '1700000500.000600', latency: 300, kind: 'reply_error' }); // rejected

  const rows = await settle(21);

  assert.equal(rows.length, 21);
  assert.equal(new Set(rows.map((row) => row.properties.request_id)).size, 6);

  assert.equal(messagesHandled(rows, day), 6);

  assert.deepEqual(replySuccessRate(rows, day), {
    numerator: 2,
    denominator: 6,
    value: '33.3%',
    flag: 'small sample'
  });

  assert.deepEqual(modelLatency(rows, day), {
    samples: 3,
    p50: 200,
    p95: 300,
    flag: 'small sample'
  });

  assert.deepEqual(errorRate(rows, day), {
    numerator: 3,
    denominator: 6,
    value: '50.0%',
    flag: 'small sample'
  });

  assert.deepEqual(fallbackRate(rows, day), {
    numerator: 1,
    denominator: 4,
    value: '25.0%',
    flag: 'small sample'
  });

  // Negative control: counting handled rows instead of distinct attempts
  // inflates M1 from 6 to 10, so request_id dedup is load-bearing.
  const rowCount = rows.filter((row) => HANDLED_EVENTS.includes(row.event)).length;

  assert.equal(rowCount, 10);
  assert.notEqual(rowCount, messagesHandled(rows, day));
  assert.ok(rows.length > messagesHandled(rows, day));

  // The error cohort is bounded, and no raw error message reaches the sink.
  // Shipped mapping: a Slack rate-limit error on the thread read has no numeric
  // status, so classifyErrorClass reports `unknown_error`, not `rate_limit`.
  const failureClasses = rows
    .filter((row) => row.event === EVENT.failed)
    .map((row) => row.properties.error_class)
    .sort();

  assert.deepEqual(failureClasses, ['slack_error', 'timeout', 'unknown_error']);
  assert.equal(JSON.stringify(rows).includes('upstream timed out'), false);
  assert.equal(JSON.stringify(rows).includes('rate limited'), false);
});
