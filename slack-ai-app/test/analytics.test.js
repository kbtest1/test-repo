import assert from 'node:assert/strict';
import test, { after, beforeEach } from 'node:test';

// `src/services/openAiClient.js` builds its client at import time, so a dummy
// key keeps the module importable. No request is made: every test injects its
// own `complete` function.
process.env.OPENAI_API_KEY ??= 'test-key';

const {
  ANALYTICS_EVENTS,
  CHANNEL_TYPES,
  ERROR_CLASSES,
  channelTypeOf,
  classifyErrorClass,
  sanitizeProperties
} = await import('../src/services/analytics.js');
const { FALLBACK_REPLY, getModelName } = await import('../src/services/openAiClient.js');
const { registerMessageHandler } = await import('../src/handlers/messageHandler.js');

const UUID_V4 =
  /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/;

const realFetch = globalThis.fetch;
let sent = [];
let nextTs = 0;

function message(overrides = {}) {
  nextTs += 1;

  return {
    type: 'message',
    user: 'U1',
    text: 'how do I deploy the service?',
    channel: 'C123',
    ts: `1700000000.${String(nextTs).padStart(6, '0')}`,
    ...overrides
  };
}

function harness({
  complete = async () => 'assistant reply',
  threadMessages = [],
  say,
  replies
} = {}) {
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
          replies: replies ?? (async () => ({ messages: threadMessages }))
        }
      },
      say: say ?? (async (reply) => said.push(reply)),
      logger: { error() {} },
      context: { botUserId: 'UBOT', teamId: 'T123' }
    });

  return { run, said, handlers };
}

async function flush() {
  for (let pass = 0; pass < 3; pass += 1) {
    // eslint-disable-next-line no-await-in-loop
    await new Promise((resolve) => setImmediate(resolve));
  }
}

beforeEach(() => {
  sent = [];
  globalThis.fetch = async (url, init) => {
    sent.push({ url: String(url), body: JSON.parse(init.body) });
    return { ok: true, status: 200 };
  };
  process.env.ANALYTICS_API_KEY = 'phc_test_key';
  process.env.ANALYTICS_USER_SALT = 'test-salt';
  delete process.env.ANALYTICS_TEST_CHANNEL_IDS;
  delete process.env.ANALYTICS_TEST_USER_IDS;
});

after(() => {
  globalThis.fetch = realFetch;
  delete process.env.ANALYTICS_API_KEY;
  delete process.env.ANALYTICS_USER_SALT;
});

test('a normal message emits the journey in order and leaks no message text', async () => {
  const { run, said } = harness({ threadMessages: [{ user: 'U1', text: 'thread question' }] });

  await run(message());
  await flush();

  const events = sent.map((request) => request.body.event);

  assert.deepEqual(events, [
    ANALYTICS_EVENTS.MESSAGE_RECEIVED,
    ANALYTICS_EVENTS.THREAD_CONTEXT_LOADED,
    ANALYTICS_EVENTS.MODEL_COMPLETION_FINISHED,
    ANALYTICS_EVENTS.REPLY_POSTED
  ]);

  // The full vocabulary, in journey order.
  assert.deepEqual(Object.values(ANALYTICS_EVENTS), [
    'first_run',
    'message_received',
    'thread_context_loaded',
    'model_completion_finished',
    'reply_posted',
    'handler_failed',
    'ask_ai_command_invoked'
  ]);

  for (const { body } of sent) {
    assert.match(body.distinct_id, /^T123:[0-9a-f]{32}$/);
    assert.equal('user_id' in body.properties, false);
    assert.match(body.properties.user_key, /^[0-9a-f]{32}$/);
    assert.equal('text' in body.properties, false);
    assert.equal('prompt' in body.properties, false);
    assert.equal('channel_name' in body.properties, false);
  }

  const serialized = JSON.stringify(sent);

  assert.equal(serialized.includes('how do I deploy the service?'), false);
  assert.equal(serialized.includes('assistant reply'), false);
  assert.equal(serialized.includes('thread question'), false);
  assert.equal(serialized.includes('C123'), false);
  assert.equal(said[0].text, 'assistant reply');
});

test('the Slack user id is hashed, stable and never sent raw', async () => {
  const { run, handlers } = harness();

  await run(message({ user: 'U1' }));
  await run(message({ user: 'U1' }));
  await flush();

  const received = sent.filter((request) => request.body.event === 'message_received');
  const keys = received.map((request) => request.body.properties.user_key);

  assert.equal(keys.length, 2);
  assert.equal(keys[0], keys[1], 'the same person maps to the same value');
  assert.match(keys[0], /^[0-9a-f]{32}$/);
  assert.equal(received[0].body.properties.team_id, 'T123', 'the team id stays readable');
  assert.equal(JSON.stringify(sent).includes('U1'), false);

  const respond = [];

  await handlers['command:/ask-ai']({
    ack: async () => {},
    respond: async (payload) => respond.push(payload),
    command: { team_id: 'T123', user_id: 'U9', channel_id: 'C1', text: 'summarize' },
    logger: { error() {} }
  });
  await flush();

  assert.equal(sent.at(-1).body.properties.source, 'slash_command');
  assert.match(sent.at(-1).body.properties.user_key, /^[0-9a-f]{32}$/);
  assert.equal(JSON.stringify(sent).includes('U9'), false);
});

test('without a salt no user key is sent and events still flow', async () => {
  delete process.env.ANALYTICS_USER_SALT;

  const { run } = harness();

  await run(message({ user: 'U1' }));
  await flush();

  assert.equal(sent.length, 4);

  for (const { body } of sent) {
    assert.equal('user_key' in body.properties, false);
    assert.equal(body.distinct_id, 'T123');
  }
});

test('a bot message emits nothing', async () => {
  const { run, said } = harness();

  await run(message({ bot_id: 'B1', user: 'UBOT' }));
  await run(message({ subtype: 'bot_message' }));
  await flush();

  assert.deepEqual(sent, []);
  assert.deepEqual(said, []);
});

test('the same Slack ts twice emits one journey', async () => {
  const { run, said } = harness();
  const payload = message();

  await run(payload);
  await run({ ...payload });
  await flush();

  assert.equal(sent.length, 4);
  assert.equal(said.length, 2, 'analytics de-duplicates; replies are unchanged');
});

test('a test channel or test user is not counted', async () => {
  process.env.ANALYTICS_TEST_CHANNEL_IDS = 'C_TEST';
  process.env.ANALYTICS_TEST_USER_IDS = 'U_QA';

  const { run } = harness();

  await run(message({ channel: 'C_TEST' }));
  await run(message({ user: 'U_QA' }));
  await flush();

  assert.deepEqual(sent, []);
});

test('a fallback answer is reported as fallback and the reply is unchanged', async () => {
  const { run, said } = harness({ complete: async () => FALLBACK_REPLY });

  await run(message());
  await flush();

  const [, , model, reply] = sent.map((request) => request.body.properties);

  assert.equal(model.outcome, 'fallback');
  assert.equal(reply.outcome, 'fallback');
  assert.equal(said[0].text, FALLBACK_REPLY);
});

test('a failing step emits handler_failed without the error text', async () => {
  const { run } = harness({
    complete: async () => {
      throw new Error('model exploded on how do I deploy the service?');
    }
  });

  await run(message());
  await flush();

  const failed = sent.at(-1).body.properties;

  assert.equal(sent.at(-1).body.event, ANALYTICS_EVENTS.HANDLER_FAILED);
  assert.equal(failed.failed_step, 'model_completion_finished');
  assert.equal(failed.error_type, 'Error');
  assert.equal(JSON.stringify(sent).includes('model exploded'), false);
});

test('the slash command journey is tagged and counted once per trigger', async () => {
  const { handlers } = harness();
  const respond = [];
  const command = { team_id: 'T123', user_id: 'U9', channel_id: 'C1', text: 'summarize', trigger_id: 't1' };
  const runCommand = () =>
    handlers['command:/ask-ai']({
      ack: async () => {},
      respond: async (payload) => respond.push(payload),
      command,
      logger: { error() {} }
    });

  await runCommand();
  await runCommand();
  await flush();

  assert.deepEqual(
    sent.map((request) => request.body.event),
    [
      ANALYTICS_EVENTS.ASK_AI_COMMAND_INVOKED,
      ANALYTICS_EVENTS.MODEL_COMPLETION_FINISHED,
      ANALYTICS_EVENTS.REPLY_POSTED
    ]
  );
  assert.equal(sent[0].body.properties.source, 'slash_command');
  assert.equal(respond.length, 2, 'the re-delivered command is still answered');
});

test('the handler runs normally with analytics switched off', async () => {
  delete process.env.ANALYTICS_API_KEY;

  const { run, said } = harness();

  await assert.doesNotReject(run(message()));
  await flush();

  assert.deepEqual(sent, []);
  assert.equal(said.length, 1);
});

test('sanitizeProperties drops anything outside the allow-list', () => {
  assert.deepEqual(
    sanitizeProperties({
      team_id: 'T1',
      user_key: 'a'.repeat(32),
      user_id: 'U1',
      outcome: 'ok',
      text: 'message text',
      prompt: 'prompt text',
      output: 'model output',
      channel_name: '#secret',
      user_name: 'Ada',
      api_key: 'sk-live'
    }),
    { team_id: 'T1', user_key: 'a'.repeat(32), outcome: 'ok' }
  );
});

test('one attempt carries a single v4 request id shared by every event', async () => {
  const { run } = harness();

  await run(message());
  await flush();
  await run(message());
  await flush();

  const firstAttempt = sent.slice(0, 4).map((request) => request.body.properties.request_id);
  const secondAttempt = sent.slice(4).map((request) => request.body.properties.request_id);

  assert.equal(firstAttempt.length, 4, 'every event of the attempt carries the id');
  assert.equal(new Set(firstAttempt).size, 1, 'the id is constant within one attempt');
  assert.equal(new Set(secondAttempt).size, 1);
  assert.notEqual(firstAttempt[0], secondAttempt[0], 'each attempt gets its own id');

  for (const id of [...firstAttempt, ...secondAttempt]) {
    assert.match(id, UUID_V4);
  }
});

test('request_id contains no channel id and no user id', async () => {
  const { run } = harness();
  const channel = 'C0LANTERN1';
  const user = 'U0LANTERN1';

  await run(message({ channel, user }));
  await flush();

  assert.equal(sent.length, 4);

  for (const { body } of sent) {
    const id = body.properties.request_id;

    assert.match(id, UUID_V4);
    assert.equal(id.includes(channel), false, 'no channel id in the request id');
    assert.equal(id.includes(user), false, 'no user id in the request id');
    assert.equal(id.toLowerCase().includes(channel.toLowerCase()), false);
    assert.equal(id.toLowerCase().includes(user.toLowerCase()), false);
  }

  const serialized = JSON.stringify(sent);

  assert.equal(serialized.includes(channel), false);
  assert.equal(serialized.includes(user), false);
});

test('channel_type is only channel, group or dm', async () => {
  const { run } = harness();

  await run(message({ channel: 'C1', channel_type: 'channel' }));
  await run(message({ channel: 'G1', channel_type: 'mpim' }));
  await run(message({ channel: 'D1', channel_type: 'im' }));
  await flush();

  assert.equal(sent.length, 12, 'three attempts emitted three events each');

  const types = sent
    .filter((request) => request.body.event === ANALYTICS_EVENTS.MESSAGE_RECEIVED)
    .map((request) => request.body.properties.channel_type);

  assert.deepEqual(types, ['channel', 'group', 'dm']);

  for (const { body } of sent) {
    assert.ok(
      CHANNEL_TYPES.includes(body.properties.channel_type),
      `unexpected channel_type: ${body.properties.channel_type}`
    );
  }

  assert.equal(channelTypeOf({ channelType: 'app_home' }), 'dm');
  assert.equal(channelTypeOf({ channelId: 'D0PRIVATE' }), 'dm');
  assert.equal(channelTypeOf({ channelId: 'G0PRIVATE' }), 'group');
  assert.equal(channelTypeOf({}), undefined, 'an unknown kind is omitted, not guessed');
});

test('the model completion records the model and its latency', async () => {
  const { run } = harness();

  await run(message());
  await flush();

  const completion = sent.find(
    (request) => request.body.event === ANALYTICS_EVENTS.MODEL_COMPLETION_FINISHED
  );
  const properties = completion.body.properties;

  assert.equal(properties.model, getModelName());
  assert.equal(typeof properties.latency_ms, 'number');
  assert.ok(properties.latency_ms >= 0);
  assert.equal(properties.outcome, 'ok');
});

test('a delivered reply records slack_ok and the end-to-end latency', async () => {
  const { run, said } = harness();

  await run(message());
  await flush();

  const reply = sent.find((request) => request.body.event === ANALYTICS_EVENTS.REPLY_POSTED);

  assert.equal(reply.body.properties.slack_ok, true);
  assert.equal(typeof reply.body.properties.latency_ms, 'number');
  assert.ok(reply.body.properties.latency_ms >= 0);
  assert.equal(said.length, 1);
});

test('slack_ok follows the result Slack returns from say', async () => {
  const accepted = harness({ say: async () => ({ ok: true }) });

  await accepted.run(message());
  await flush();

  const acceptedReply = sent.find((request) => request.body.event === ANALYTICS_EVENTS.REPLY_POSTED);

  assert.equal(acceptedReply.body.properties.slack_ok, true, 'an accepted reply is delivered');

  sent = [];
  const rejected = harness({ say: async () => ({ ok: false }) });

  await assert.doesNotReject(rejected.run(message()), 'an explicit failure does not throw');
  await flush();

  const rejectedReply = sent.find((request) => request.body.event === ANALYTICS_EVENTS.REPLY_POSTED);

  assert.equal(rejectedReply.body.properties.slack_ok, false, 'an explicit rejection is not delivered');
  assert.equal(
    sent.some((request) => request.body.event === ANALYTICS_EVENTS.HANDLER_FAILED),
    false,
    'no error path when Slack answers without throwing'
  );

  sent = [];
  const noPayload = harness({ say: async () => undefined });

  await noPayload.run(message());
  await flush();

  const noPayloadReply = sent.find(
    (request) => request.body.event === ANALYTICS_EVENTS.REPLY_POSTED
  );

  assert.equal(noPayloadReply.body.properties.slack_ok, true, 'a missing payload is treated as success');
});

test('classifyErrorClass maps a Slack rate limit without a numeric status', () => {
  assert.equal(classifyErrorClass({ code: 'slack_webapi_rate_limited_error' }), 'rate_limit');
  assert.equal(classifyErrorClass({ name: 'slack_webapi_rate_limited_error' }), 'rate_limit');
  assert.equal(classifyErrorClass({ data: { error: 'ratelimited' } }), 'rate_limit');
  assert.equal(classifyErrorClass({ status: 429 }), 'rate_limit', 'a numeric 429 still matches');
  assert.equal(classifyErrorClass({ status: 401 }), 'auth_error');
  assert.equal(
    classifyErrorClass({ code: 'slack_webapi_error' }, { step: ANALYTICS_EVENTS.REPLY_POSTED }),
    'slack_error',
    'a reply-step failure keeps its own class'
  );
  assert.equal(classifyErrorClass(new Error('unexpected failure')), 'unknown_error');
});

test('a reply Slack rejects records slack_ok false and a slack error class', async () => {
  const { run } = harness({
    say: async () => {
      throw Object.assign(new Error('channel_not_found for C1'), { code: 'slack_webapi_error' });
    }
  });

  await run(message());
  await flush();

  const failed = sent.at(-1);

  assert.equal(failed.body.event, ANALYTICS_EVENTS.HANDLER_FAILED);
  assert.equal(failed.body.properties.slack_ok, false);
  assert.equal(failed.body.properties.failed_step, 'reply_posted');
  assert.equal(failed.body.properties.error_class, 'slack_error');
  assert.equal(JSON.stringify(sent).includes('channel_not_found'), false);
});

test('an error becomes a bounded error class, never the raw message', async () => {
  const rateLimited = harness({
    complete: async () => {
      throw Object.assign(new Error('429 rate limit for C1 and U1 while asking how to deploy'), {
        status: 429
      });
    }
  });

  await rateLimited.run(message({ channel: 'C1', user: 'U1' }));
  await flush();

  const failed = sent.at(-1).body.properties;

  assert.equal(failed.error_class, 'rate_limit');
  assert.ok(ERROR_CLASSES.includes(failed.error_class));
  assert.equal(JSON.stringify(sent).includes('rate limit for'), false);
  assert.equal(JSON.stringify(sent).includes('how to deploy'), false);

  sent = [];
  const unknown = harness({
    complete: async () => {
      throw new Error('unexpected token sk-live-secret');
    }
  });

  await unknown.run(message());
  await flush();

  const unknownFailed = sent.at(-1).body.properties;

  assert.equal(unknownFailed.error_class, 'model_error', 'an unclassified model failure stays bounded');
  assert.ok(ERROR_CLASSES.includes(unknownFailed.error_class));
  assert.equal(JSON.stringify(sent).includes('sk-live-secret'), false);
});

test('sanitizeProperties drops blocked keys and out-of-set values', () => {
  const uuid = '3f2b8c1e-4a5d-4e6f-8a9b-0c1d2e3f4a5b';

  assert.deepEqual(
    sanitizeProperties({
      request_id: uuid,
      channel_type: 'dm',
      model: 'gpt-4o-mini',
      latency_ms: 42,
      slack_ok: true,
      error_class: 'timeout',
      // Blocked by contract, whatever the caller sends.
      user: 'U1',
      channel: 'C123',
      error_message: 'raw provider text',
      notification: { text: 'hi' }
    }),
    {
      request_id: uuid,
      channel_type: 'dm',
      model: 'gpt-4o-mini',
      latency_ms: 42,
      slack_ok: true,
      error_class: 'timeout'
    }
  );

  // A channel id or user id in the request id slot is refused outright.
  assert.deepEqual(sanitizeProperties({ request_id: 'C0LANTERN1' }), {});
  assert.deepEqual(sanitizeProperties({ request_id: 'U0LANTERN1' }), {});
  assert.deepEqual(sanitizeProperties({ channel_type: 'im' }), {}, 'Slack kinds are mapped only in code');
  assert.deepEqual(sanitizeProperties({ error_class: 'Error: boom' }), {});
  assert.deepEqual(sanitizeProperties({ model: 'model with spaces and text' }), {});
  assert.deepEqual(sanitizeProperties({ latency_ms: -1 }), {});
  assert.deepEqual(sanitizeProperties({ slack_ok: 'yes' }), {});
  assert.equal(classifyErrorClass({ status: 401 }), 'auth_error');
  assert.equal(classifyErrorClass({ code: 'ETIMEDOUT' }), 'timeout');
});
