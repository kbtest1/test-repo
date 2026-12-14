#!/usr/bin/env node
// End-to-end proof of the R1 and R7 retention joins on the real capture wire.
//
// The fixture check (docs/analytics/retention-queries-check.sql) proves the
// query against hand-written `events` rows. This script proves the layer the
// fixture cannot reach: the bodies the shipped app actually POSTs, mapped the
// way a PostHog export has to be mapped, joined by `install_key`, with the
// return day read from the capture timestamp.
//
// Chain under test, left to right, nothing merged and no provider configured:
//
//   shipped startup path `analytics.recordFirstRun()`   (as src/index.js calls it)
//     + shipped Slack message handler, injected model and Slack client
//     -> shipped analytics client, real HTTP POST to <host>/capture/
//     -> stub capture endpoint on 127.0.0.1 (one raw NDJSON line per POST)
//     -> SQLite table shaped like a PostHog export
//     -> mapping view `events`
//     -> docs/analytics/retention-queries.sql, unchanged
//
// Every app "process" is a separate child process, and every process gets the
// clock of the instant it stands for, so a reply that lands on the next UTC day
// is a real reply from a later instant, not a hand-written row.
//
// TRAFFIC LABEL: single-run synthetic traffic. Every message, reply, latency and
// identifier below is generated here. Nothing is production data and no value is
// inserted into the store by hand: the R1 and R7 numbers come only from POST
// bodies the stub endpoint received.
//
// Run: cd slack-ai-app && npm run proof:retention
//
// Two controls are required, or this script exits non-zero: a copy of the query
// with the D1 window widened to 2 days must move a printed value, and a run
// with no ANALYTICS_USER_SALT must turn every rate into `n/a` with a visible
// unkeyed count.

import { spawn, spawnSync } from 'node:child_process';
import { appendFileSync, mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { createServer } from 'node:http';
import { dirname, join, resolve } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const appRoot = resolve(here, '..');
const selfPath = fileURLToPath(import.meta.url);

// ---- child role: one app process -------------------------------------------

/**
 * One "app process": the startup path plus, optionally, one handled message.
 *
 * Modules are imported after the environment and the clock are set, because the
 * shipped client resolves both per call. `recordFirstRun()` is called with no
 * arguments, exactly as `start()` in src/index.js calls it.
 */
async function runInstallProcess() {
  // src/services/openAiClient.js builds an OpenAI client at import time. A dummy
  // key keeps the module importable; the handler gets an injected `complete`, so
  // no request ever reaches OpenAI.
  process.env.OPENAI_API_KEY ??= 'proof-key-never-used';

  const clock = Date.parse(process.env.PROOF_CLOCK);
  const realNow = Date.now;
  Date.now = () => clock;

  const { analytics } = await import('../src/services/analytics.js');
  const { registerMessageHandler } = await import('../src/handlers/messageHandler.js');
  const { FALLBACK_REPLY } = await import('../src/services/openAiClient.js');

  // Count this process's captures so it can wait for the fire-and-forget sends
  // before it exits. The POST still goes out through the real global fetch.
  const pending = [];
  const realFetch = globalThis.fetch;
  globalThis.fetch = (...callArgs) => {
    const sent = realFetch(...callArgs);
    pending.push(sent.catch(() => {}));
    return sent;
  };

  const startupRecorded = analytics.recordFirstRun();

  const action = process.env.PROOF_ACTION ?? 'startup';
  let handled = null;

  if (action !== 'startup') {
    let handler;
    registerMessageHandler(
      {
        message: (fn) => {
          handler = fn;
        },
        command: () => {}
      },
      {
        complete: async () =>
          action === 'message:fallback' ? FALLBACK_REPLY : process.env.PROOF_REPLY_TEXT
      }
    );

    const teamId = process.env.PROOF_TEAM_ID;
    const channel = process.env.PROOF_CHANNEL;
    const user = process.env.PROOF_USER;

    await handler({
      message: {
        type: 'message',
        user,
        text: process.env.PROOF_MESSAGE_TEXT,
        channel,
        team_id: teamId,
        ts: `${Math.floor(clock / 1000)}.000100`
      },
      client: { conversations: { replies: async () => ({ messages: [] }) } },
      say: async () => ({ ok: true }),
      logger: { error() {} },
      context: { botUserId: 'UBOTPROOF', teamId }
    });

    handled = action;
  }

  // Let the queued microtask that calls fetch run, then wait for the POSTs.
  await new Promise((settle) => setTimeout(settle, 50));
  await Promise.all(pending);

  Date.now = realNow;
  globalThis.fetch = realFetch;

  process.stdout.write(
    `PROOF_CHILD ${JSON.stringify({ action, startupRecorded, handled, captures: pending.length })}\n`
  );
}

// ---- parent role -----------------------------------------------------------

const OUT_DIR = resolve(appRoot, '.proof-out');
const RETENTION_QUERIES = resolve(appRoot, '../docs/analytics/retention-queries.sql');
const RETENTION_CHECK = resolve(appRoot, '../docs/analytics/retention-queries-check.sql');
const SQLITE_RUNNER = resolve(appRoot, 'scripts/run-sqlite-check.py');

const API_KEY = 'phc_single_run_synthetic';
const SALT = 'single-run-synthetic-salt';
const PROJECT_COLUMN_VALUE = '777777';
const TEST_CHANNEL = 'CPROOFRETTEST';
const TEST_USER = 'UPROOFRETTEST';

// Must never reach the capture endpoint.
const MESSAGE_TEXT = 'synthetic retention question 9d1c';
const REPLY_TEXT = 'synthetic retention answer 5a7e';

// One install day, so R1 and R7 are read from the same cohort and a difference
// between them is a property of the data, not of the cohort.
//
//   install-1  same-day reply only      -> no return
//   install-2  reply on day 1           -> D1
//   install-3  no reply at all          -> no return, still in the denominator
//   install-4  reply on day 7           -> D7
//   install-5  fallback reply on day 1  -> not a counted reply, no return
//   install-6  reply on day 1 and day 7 -> D1 and D7
//   install-7  reply on day 2           -> neither, inside the widened window
//   install-8  reply on day 7           -> D7
//   install-9  reply on day 6           -> just inside a widened D7
//   install-10 reply on day 8           -> just outside D7
const INSTALLS = [
  {
    id: 'install-1',
    team: 'T0R1',
    channel: 'C0R1',
    user: 'U0R1',
    installClock: '2026-12-01T09:00:00.000Z',
    replies: [{ clock: '2026-12-01T09:05:00.000Z', kind: 'message:ok' }]
  },
  {
    id: 'install-2',
    team: 'T0R2',
    channel: 'C0R2',
    user: 'U0R2',
    installClock: '2026-12-01T09:10:00.000Z',
    restarts: 1,
    replies: [{ clock: '2026-12-02T10:00:00.000Z', kind: 'message:ok' }]
  },
  {
    id: 'install-3',
    team: 'T0R3',
    channel: 'C0R3',
    user: 'U0R3',
    installClock: '2026-12-01T09:20:00.000Z',
    replies: []
  },
  {
    id: 'install-4',
    team: 'T0R4',
    channel: 'C0R4',
    user: 'U0R4',
    installClock: '2026-12-01T09:30:00.000Z',
    replies: [{ clock: '2026-12-08T09:05:00.000Z', kind: 'message:ok' }]
  },
  {
    id: 'install-5',
    team: 'T0R5',
    channel: 'C0R5',
    user: 'U0R5',
    installClock: '2026-12-01T09:40:00.000Z',
    replies: [{ clock: '2026-12-02T11:00:00.000Z', kind: 'message:fallback' }],
    testTraffic: { clock: '2026-12-02T11:30:00.000Z' }
  },
  {
    id: 'install-6',
    team: 'T0R6',
    channel: 'C0R6',
    user: 'U0R6',
    installClock: '2026-12-01T09:50:00.000Z',
    replies: [
      { clock: '2026-12-02T12:00:00.000Z', kind: 'message:ok' },
      { clock: '2026-12-08T12:00:00.000Z', kind: 'message:ok' }
    ]
  },
  {
    id: 'install-7',
    team: 'T0R7',
    channel: 'C0R7',
    user: 'U0R7',
    installClock: '2026-12-01T10:00:00.000Z',
    replies: [{ clock: '2026-12-03T10:00:00.000Z', kind: 'message:ok' }]
  },
  {
    id: 'install-8',
    team: 'T0R8',
    channel: 'C0R8',
    user: 'U0R8',
    installClock: '2026-12-01T10:10:00.000Z',
    replies: [{ clock: '2026-12-08T10:00:00.000Z', kind: 'message:ok' }]
  },
  {
    id: 'install-9',
    team: 'T0R9',
    channel: 'C0R9',
    user: 'U0R9',
    installClock: '2026-12-01T10:20:00.000Z',
    replies: [{ clock: '2026-12-07T10:00:00.000Z', kind: 'message:ok' }]
  },
  {
    id: 'install-10',
    team: 'T0RA',
    channel: 'C0RA',
    user: 'U0RA',
    installClock: '2026-12-01T10:30:00.000Z',
    replies: [{ clock: '2026-12-09T10:00:00.000Z', kind: 'message:ok' }]
  }
];

const TOTAL_REPLIES = INSTALLS.reduce((sum, install) => sum + install.replies.length, 0);

// ---- stub capture endpoint --------------------------------------------------

let sinkPath = null;
let sinkBodies = [];
const sinkPaths = [];

function startStub() {
  const server = createServer((request, response) => {
    let raw = '';

    request.on('data', (chunk) => {
      raw += chunk;
    });
    request.on('end', () => {
      if (sinkPath) {
        appendFileSync(sinkPath, `${raw}\n`);
        sinkBodies.push(raw);
        sinkPaths.push(request.url);
      }

      response.writeHead(200, { 'content-type': 'application/json' });
      response.end('{"status":1}');
    });
  });

  return new Promise((listening) => {
    server.listen(0, '127.0.0.1', () => listening(server));
  });
}

function openStage(label) {
  const stageDir = join(OUT_DIR, label);

  rmSync(stageDir, { recursive: true, force: true });
  mkdirSync(stageDir, { recursive: true });

  sinkPath = join(OUT_DIR, `${label}.ndjson`);
  rmSync(sinkPath, { force: true });
  sinkBodies = [];
  sinkPaths.length = 0;

  return stageDir;
}

// ---- one app process per step ----------------------------------------------

const steps = [];

/**
 * Await the app process. `spawn` is asynchronous on purpose: the stub endpoint
 * lives in this process, so blocking the event loop here would stall the very
 * POSTs the proof is meant to observe.
 */
async function runChild(label, { markerDir, clock, action = 'startup', install, env }) {
  const childEnv = {
    ...process.env,
    PROOF_ROLE: 'install',
    PROOF_CLOCK: clock,
    PROOF_ACTION: action,
    PROOF_TEAM_ID: install.team,
    PROOF_CHANNEL: install.channel,
    PROOF_USER: install.user,
    PROOF_MESSAGE_TEXT: MESSAGE_TEXT,
    PROOF_REPLY_TEXT: REPLY_TEXT,
    ANALYTICS_INSTALL_STATE_DIR: markerDir,
    ...env
  };

  const before = sinkBodies.length;
  const child = spawn(process.execPath, [selfPath], {
    cwd: appRoot,
    env: childEnv,
    stdio: ['ignore', 'pipe', 'pipe']
  });

  let stdout = '';
  let stderr = '';

  child.stdout.on('data', (chunk) => {
    stdout += chunk;
  });
  child.stderr.on('data', (chunk) => {
    stderr += chunk;
  });

  const status = await new Promise((settled) => {
    const timer = setTimeout(() => child.kill('SIGKILL'), 30_000);

    child.on('close', (code) => {
      clearTimeout(timer);
      settled(code);
    });
  });

  const line = stdout
    .split('\n')
    .filter((row) => row.startsWith('PROOF_CHILD '))
    .pop();

  if (status !== 0 || !line) {
    throw new Error(`child ${label} failed (status ${status})\n${stdout}\n${stderr}`);
  }

  const report = JSON.parse(line.slice('PROOF_CHILD '.length));
  const captured = sinkBodies.length - before;

  steps.push({ label, clock, action, captured, ...report });

  return { ...report, captured };
}

async function driveStage({ label, salt, apiKey, host }) {
  const stageDir = openStage(label);
  const env = {
    ANALYTICS_HOST: host,
    ANALYTICS_API_KEY: apiKey ?? '',
    // Real values, not the shipped placeholders: the guard is only load-bearing
    // when it can match something.
    ANALYTICS_TEST_CHANNEL_IDS: TEST_CHANNEL,
    ANALYTICS_TEST_USER_IDS: TEST_USER
  };

  if (salt) env.ANALYTICS_USER_SALT = salt;
  else delete env.ANALYTICS_USER_SALT;

  steps.length = 0;

  for (const install of INSTALLS) {
    const markerDir = join(stageDir, 'markers', install.id);

    await runChild(`${install.id}:startup`, {
      markerDir,
      clock: install.installClock,
      install,
      env
    });

    for (let restart = 1; restart <= (install.restarts ?? 0); restart += 1) {
      await runChild(`${install.id}:restart${restart}`, {
        markerDir,
        clock: install.installClock.replace('09:10', `09:1${restart + 1}`),
        install,
        env
      });
    }

    for (const [index, reply] of install.replies.entries()) {
      await runChild(`${install.id}:reply${index + 1}`, {
        markerDir,
        clock: reply.clock,
        action: reply.kind,
        install,
        env
      });
    }

    if (install.testTraffic) {
      await runChild(`${install.id}:test-traffic`, {
        markerDir,
        clock: install.testTraffic.clock,
        action: 'message:test',
        install: { ...install, channel: TEST_CHANNEL, user: TEST_USER },
        env
      });
    }
  }

  // The stub appends asynchronously; give the last sockets a moment to land so
  // the line count matches what the children observed.
  sinkPath = null;

  const captured = sinkBodies.length;
  const capturedSteps = steps.reduce((sum, step) => sum + step.captured, 0);

  return {
    label,
    ndjsonPath: join(OUT_DIR, `${label}.ndjson`),
    stageDir,
    bodies: [...sinkBodies],
    paths: [...sinkPaths],
    steps: [...steps],
    captured,
    capturedSteps,
    parity: captured === capturedSteps
  };
}

// ---- load the capture file into a PostHog-shaped store ---------------------

function buildStore(label, bodies) {
  const dbPath = join(OUT_DIR, `${label}.db`);

  rmSync(dbPath, { force: true });

  const db = new DatabaseSync(dbPath);

  db.exec(`
    CREATE TABLE posthog_export (
      event TEXT,
      properties TEXT,
      distinct_id TEXT,
      timestamp TEXT,
      team_id TEXT
    );
  `);

  const insert = db.prepare(
    'INSERT INTO posthog_export (event, properties, distinct_id, timestamp, team_id) VALUES (?, ?, ?, ?, ?)'
  );

  for (const body of bodies) {
    const row = JSON.parse(body);

    insert.run(
      row.event,
      JSON.stringify(row.properties ?? {}),
      row.distinct_id,
      row.timestamp,
      // A PostHog export carries its own project `team_id` column. It is filled
      // here so the proof can show the mapping never reads it.
      PROJECT_COLUMN_VALUE
    );
  }

  // The mapping view.
  //
  //  * `team_id` comes from `properties.team_id`; the export's own column is
  //    never selected.
  //  * `user_key` falls back to the part of `distinct_id` after ':', because the
  //    app sends `${team_id}:${user_key}`. A `distinct_id` with no ':' is an
  //    install key (`first_run`), so it maps to NULL, never to a user key.
  //  * `slack_ok` and `thread_reply` are JSON booleans, which json_extract
  //    returns as 0/1, so they are mapped back to the text 'true'/'false'.
  //  * `timestamp` maps to `ts`. It is the capture instant, and for
  //    `reply_posted` it is the only day the return can be read from.
  db.exec(`
    CREATE VIEW events AS
    SELECT
      event AS event_name,
      json_extract(properties, '$.install_key') AS install_key,
      json_extract(properties, '$.day') AS day,
      json_extract(properties, '$.first_reply_day') AS first_reply_day,
      json_extract(properties, '$.outcome') AS outcome,
      json_extract(properties, '$.source') AS source,
      json_extract(properties, '$.team_id') AS team_id,
      COALESCE(
        json_extract(properties, '$.user_key'),
        CASE
          WHEN instr(distinct_id, ':') > 0 THEN substr(distinct_id, instr(distinct_id, ':') + 1)
          ELSE NULL
        END
      ) AS user_key,
      CASE json_extract(properties, '$.slack_ok')
        WHEN 1 THEN 'true'
        WHEN 0 THEN 'false'
        ELSE NULL
      END AS slack_ok,
      CASE json_extract(properties, '$.thread_reply')
        WHEN 1 THEN 'true'
        WHEN 0 THEN 'false'
        ELSE NULL
      END AS thread_reply,
      distinct_id AS distinct_id,
      timestamp AS ts
    FROM posthog_export;
  `);

  return { db, dbPath };
}

// ---- the reference query, unchanged ---------------------------------------

const retentionSql = readFileSync(RETENTION_QUERIES, 'utf8').trim().replace(/;$/, '');

function runRetention(db, statement = retentionSql) {
  return db.prepare(statement).all().map((row) => ({ ...row }));
}

// ---- formatting helpers ----------------------------------------------------

function pct(value) {
  return value === null || value === undefined ? 'NULL' : Number(value).toFixed(1);
}

function line(row) {
  return `RETENTION ${row.install_day} ${row.window_kind} installs=${row.installs} retained=${row.retained} pct=${pct(row.retention_pct)} publishable=${pct(row.publishable_pct)} sample=${row.sample} unkeyed=${row.first_runs_without_install_key}`;
}

function findRow(rows, day, kind) {
  return rows.find((row) => row.install_day === day && row.window_kind === kind);
}

function countEvents(bodies) {
  const counts = { first_run: 0, reply_posted: 0 };

  for (const body of bodies) {
    const row = JSON.parse(body);

    if (row.event in counts) counts[row.event] += 1;
  }

  return counts;
}

// ---- main ------------------------------------------------------------------

async function main() {
  mkdirSync(OUT_DIR, { recursive: true });

  const server = await startStub();
  const host = `http://127.0.0.1:${server.address().port}`;

  const salted = await driveStage({ label: 'salted', salt: SALT, apiKey: API_KEY, host });
  const unsalted = await driveStage({ label: 'no-salt', salt: null, apiKey: API_KEY, host });

  await new Promise((closed) => {
    server.closeAllConnections();
    server.close(closed);
  });

  // Fixture baseline, so this output shows both boundaries side by side. The
  // check runs through Python's sqlite3 module, because the sqlite3 CLI is not
  // on every machine.
  const fixtureRun = spawnSync(
    'python3',
    [SQLITE_RUNNER, RETENTION_CHECK, join(OUT_DIR, 'fixture-baseline.db')],
    { encoding: 'utf8' }
  );
  const fixtureTotal =
    fixtureRun.status === 0
      ? (fixtureRun.stdout ?? '')
          .split('\n')
          .filter((row) => row.startsWith('TOTAL|'))
          .pop()
      : null;

  // ---- stage 1: salted ----------------------------------------------------

  const saltedStore = buildStore('salted', salted.bodies);
  const saltedRows = runRetention(saltedStore.db);
  const saltedEvents = countEvents(salted.bodies);

  // ---- stage 2: no salt ---------------------------------------------------

  const unsaltedStore = buildStore('no-salt', unsalted.bodies);
  const unsaltedRows = runRetention(unsaltedStore.db);
  const unsaltedEvents = countEvents(unsalted.bodies);

  // ---- control B: widen the D1 window in a copy of the query -------------

  const widened = retentionSql.replace(
    "SELECT '1-day' AS window_kind, 1 AS min_days, 1 AS max_days",
    "SELECT '1-day' AS window_kind, 1 AS min_days, 2 AS max_days"
  );

  if (widened === retentionSql) {
    throw new Error(
      'control setup failed: the 1-day window line was not found in retention-queries.sql'
    );
  }

  const widenedRows = runRetention(saltedStore.db, widened);

  // ---- evidence -----------------------------------------------------------

  const firstRunBody = salted.bodies.find((body) => JSON.parse(body).event === 'first_run');
  const replyBody = salted.bodies.find((body) => {
    const row = JSON.parse(body);
    return row.event === 'reply_posted' && row.properties?.first_reply_day;
  });
  const laterReplyBody = salted.bodies.find((body) => {
    const row = JSON.parse(body);
    return (
      row.event === 'reply_posted' &&
      !row.properties?.first_reply_day &&
      row.properties?.outcome === 'ok' &&
      row.timestamp.startsWith('2026-12-02')
    );
  });

  // Every install, its install day and each posted reply's day, from the same
  // view the query reads, so a reviewer can recompute R1 and R7 by hand.
  const joinRows = saltedStore.db
    .prepare(
      `WITH installs AS (
         SELECT install_key,
                MIN(COALESCE(NULLIF(day, ''), substr(ts, 1, 10))) AS install_day
         FROM events
         WHERE event_name = 'first_run' AND install_key IS NOT NULL
         GROUP BY install_key
       )
       SELECT i.install_day,
              substr(i.install_key, 1, 8) AS install_key_prefix,
              (SELECT GROUP_CONCAT(r.offset, ',' ORDER BY r.offset)
                 FROM (SELECT DISTINCT CAST(julianday(substr(e.ts, 1, 10)) - julianday(i.install_day) AS INTEGER) AS offset
                         FROM events e
                        WHERE e.event_name = 'reply_posted'
                          AND e.install_key = i.install_key
                          AND e.outcome = 'ok') r) AS return_offsets
       FROM installs i
       ORDER BY i.install_day, i.install_key`
    )
    .all();

  const nullColumns = saltedStore.db
    .prepare(
      `SELECT event_name,
              COUNT(*) AS rows,
              SUM(day IS NULL) AS day_null,
              SUM(first_reply_day IS NULL) AS first_reply_day_null,
              SUM(install_key IS NULL) AS install_key_null,
              SUM(outcome IS NULL) AS outcome_null,
              SUM(ts IS NULL) AS ts_null
       FROM events GROUP BY event_name ORDER BY event_name`
    )
    .all();

  const saltedNdjson = readFileSync(salted.ndjsonPath, 'utf8');

  // ---- checks --------------------------------------------------------------

  const checks = [];
  const check = (name, ok, detail) => checks.push({ name, ok, detail });

  const cohortDay = '2026-12-01';
  const saltedD1 = findRow(saltedRows, cohortDay, '1-day');
  const saltedD7 = findRow(saltedRows, cohortDay, '7-day');
  const widenedD1 = findRow(widenedRows, cohortDay, '1-day');

  check(
    'fixture_check_passes',
    Boolean(fixtureTotal) && fixtureTotal.endsWith('|PASS'),
    fixtureTotal
      ? `docs/analytics/retention-queries-check.sql ${fixtureTotal}`
      : `the fixture check did not run: ${(fixtureRun.stderr ?? '').trim() || 'no output'}`
  );
  check(
    'stub_loopback',
    salted.paths.length > 0 &&
      salted.paths.every((path) => path === '/capture/') &&
      host.startsWith('http://127.0.0.1:'),
    `${salted.paths.length} POSTs, all to ${host}/capture/`
  );
  check(
    'capture_parity',
    salted.parity && unsalted.parity,
    `salted ${salted.captured}/${salted.capturedSteps}, no-salt ${unsalted.captured}/${unsalted.capturedSteps} bodies accounted for by the app processes`
  );
  check(
    'first_run_count',
    saltedEvents.first_run === INSTALLS.length,
    `${saltedEvents.first_run} first_run rows for ${INSTALLS.length} installs`
  );
  check(
    'restart_silent',
    salted.steps
      .filter((step) => step.label.includes(':restart'))
      .every((step) => step.captured === 0 && step.startupRecorded === false),
    `restarts emitted ${salted.steps.filter((step) => step.label.includes(':restart')).reduce((sum, step) => sum + step.captured, 0)} captures`
  );
  check(
    'test_traffic_silent',
    salted.steps
      .filter((step) => step.label.endsWith(':test-traffic'))
      .every((step) => step.captured === 0),
    'a message from the configured test channel and test user produced no capture'
  );
  check(
    'reply_rows',
    saltedEvents.reply_posted === TOTAL_REPLIES,
    `${saltedEvents.reply_posted} reply_posted rows for ${TOTAL_REPLIES} planned replies`
  );
  check(
    'no_secret_text',
    !saltedNdjson.includes(MESSAGE_TEXT) &&
      !saltedNdjson.includes(REPLY_TEXT) &&
      !saltedNdjson.includes('U0R1') &&
      !saltedNdjson.includes('C0R1'),
    'no message text, reply text, raw user id or channel id on the wire'
  );
  check(
    'return_day_from_ts_only',
    nullColumns.find((row) => row.event_name === 'reply_posted')?.day_null ===
      saltedEvents.reply_posted,
    `reply_posted: day is NULL on ${nullColumns.find((row) => row.event_name === 'reply_posted')?.day_null}/${saltedEvents.reply_posted} rows, so the return day can only come from ts`
  );
  check(
    'single_cohort_row_count',
    saltedRows.length === 2,
    `${saltedRows.length} rows for one install day and two windows`
  );
  check(
    'r1_greater_than_zero',
    Number(saltedD1?.retained) > 0,
    `${cohortDay} 1-day installs=${saltedD1?.installs} retained=${saltedD1?.retained}`
  );
  check(
    'r1_rate_not_one',
    saltedD1?.installs === INSTALLS.length && Number(saltedD1?.retention_pct) < 100,
    `${cohortDay} 1-day pct=${pct(saltedD1?.retention_pct)} over ${saltedD1?.installs} installs, with at least one install that never returned`
  );
  check(
    'r7_differs_from_r1',
    Number(saltedD7?.retained) !== Number(saltedD1?.retained),
    `retained R1=${saltedD1?.retained} vs R7=${saltedD7?.retained} on the same cohort: the day-7 returns are not day-1 returns`
  );
  const offsetsSeen = [
    ...new Set(
      joinRows.flatMap((row) =>
        row.return_offsets ? row.return_offsets.split(',').map(Number) : []
      )
    )
  ].sort((left, right) => left - right);
  const installsWithoutReturn = joinRows.filter((row) => !row.return_offsets).length;

  check(
    'r7_boundary_on_the_wire',
    offsetsSeen.includes(6) && offsetsSeen.includes(8) && Number(saltedD7?.retained) === 3,
    `return offsets seen: ${offsetsSeen.join(', ')}; ${installsWithoutReturn} installs never returned; R7 counts ${saltedD7?.retained}, so offsets 6 and 8 are outside the window`
  );
  check(
    'same_day_reply_is_not_d1',
    joinRows.filter((row) => row.return_offsets === '0').length === 1 &&
      Number(saltedD1?.retained) === 2 &&
      Number(saltedD1?.installs) === INSTALLS.length,
    `one install has only a same-day reply (offset 0), and R1 counts ${saltedD1?.retained}/${saltedD1?.installs}`
  );
  check(
    'fallback_reply_is_not_a_return',
    Number(saltedD7?.retained) === 3 && Number(saltedD1?.retained) === 2,
    `install-5 posted a fallback on day 1 and is in neither count: retained R1=${saltedD1?.retained}, R7=${saltedD7?.retained} of ${saltedD1?.installs} installs`
  );
  check(
    'publication_rules',
    saltedRows.every((row) => row.sample === 'small sample' && row.publishable_pct === null),
    `${saltedRows.length} rows, all small sample with a NULL publishable_pct`
  );
  check(
    'unkeyed_zero_with_salt',
    saltedRows.every((row) => Number(row.first_runs_without_install_key) === 0),
    'no unkeyed installs when the salt is set'
  );

  // Control A: no salt.
  // One window kind only: every install day appears once per window, so summing
  // both would double the install count.
  const oneDayOnly = (rows) => rows.filter((row) => row.window_kind === '1-day');
  const saltedInstalls = oneDayOnly(saltedRows).reduce((sum, row) => sum + Number(row.installs), 0);
  const unsaltedUnkeyed = oneDayOnly(unsaltedRows).reduce(
    (sum, row) => sum + Number(row.first_runs_without_install_key),
    0
  );
  const unsaltedInstalls = oneDayOnly(unsaltedRows).reduce(
    (sum, row) => sum + Number(row.installs),
    0
  );
  const unsaltedNa = unsaltedRows.every(
    (row) =>
      row.sample === 'n/a' && row.retention_pct === null && row.publishable_pct === null
  );

  check(
    'control_salt_removed',
    unsaltedInstalls === 0 && unsaltedUnkeyed === INSTALLS.length && unsaltedNa,
    `salt removed: installs ${saltedInstalls} -> ${unsaltedInstalls}, unkeyed 0 -> ${unsaltedUnkeyed}, every row n/a with NULL percentages`
  );

  // Control B: widened D1 window.
  check(
    'control_window_widened',
    saltedD1?.retained === 2 && widenedD1?.retained === 3,
    `1-day window 1 -> 1..2: ${cohortDay} retained ${saltedD1?.retained} -> ${widenedD1?.retained}, pct ${pct(saltedD1?.retention_pct)} -> ${pct(widenedD1?.retention_pct)}`
  );

  // ---- report --------------------------------------------------------------

  const out = [];
  const say = (text = '') => out.push(text);

  say('# Retention proof: shipped startup + handler -> stub capture -> NDJSON -> SQLite -> view events -> retention-queries.sql');
  say('# Label: single-run synthetic traffic. No provider, no merge, no production data.');
  say('# Run: cd slack-ai-app && npm run proof:retention');
  say(`# Node ${process.version}; app ${appRoot}`);
  say(`# Stub capture host: ${host} (plain HTTP, accepted only because it is 127.0.0.1)`);
  say(`# Capture file (salted): ${salted.ndjsonPath}`);
  say(`# Capture file (no salt): ${unsalted.ndjsonPath}`);
  say(`# SQLite store: ${saltedStore.dbPath}, ${unsaltedStore.dbPath}`);
  say('');
  say('## Fixture baseline: the layer that was already proven');
  say(
    fixtureTotal
      ? `FIXTURE ${fixtureTotal}`
      : `FIXTURE skipped (python3 or ${SQLITE_RUNNER} unavailable: ${(fixtureRun.stderr ?? '').trim() || 'no output'})`
  );
  say('');
  say('## App processes: what each one did on the real wire');
  for (const stage of [salted, unsalted]) {
    say(
      `STAGE ${stage.label} bodies=${stage.captured} first_run=${countEvents(stage.bodies).first_run} reply_posted=${countEvents(stage.bodies).reply_posted}`
    );
    for (const step of stage.steps) {
      say(
        `  STEP ${step.label} clock=${step.clock} recordFirstRun=${step.startupRecorded} captured=${step.captured}`
      );
    }
  }
  say('');
  say('## Bodies exactly as the stub received them');
  if (firstRunBody) say(`BODY first_run ${firstRunBody}`);
  if (replyBody) say(`BODY reply_posted(first reply) ${replyBody}`);
  if (laterReplyBody) say(`BODY reply_posted(later reply) ${laterReplyBody}`);
  say('');
  say('## The join, row by row: install day and the day offsets of its ok replies');
  for (const row of joinRows) {
    say(
      `JOIN ${row.install_day} ${row.install_key_prefix} return_offsets=${row.return_offsets ?? '(none)'}`
    );
  }
  say('');
  say('## R1 and R7 from docs/analytics/retention-queries.sql, unchanged');
  for (const row of saltedRows) say(line(row));
  say(
    `NUMBERS installs=${saltedD1?.installs} r1_retained=${saltedD1?.retained} r7_retained=${saltedD7?.retained} r1_pct=${pct(saltedD1?.retention_pct)} r7_pct=${pct(saltedD7?.retention_pct)} widened_d1_retained=${widenedD1?.retained}`
  );
  say('');
  say('## Columns the wire left NULL, per event');
  for (const row of nullColumns) {
    say(
      `NULLCOLS ${row.event_name} rows=${row.rows} day=${row.day_null} first_reply_day=${row.first_reply_day_null} install_key=${row.install_key_null} outcome=${row.outcome_null} ts=${row.ts_null}`
    );
  }
  say('');
  say('## Control A: run with no ANALYTICS_USER_SALT');
  say(`STAGE no-salt bodies=${unsalted.captured}`);
  for (const row of unsaltedRows) say(line(row));
  say(
    `CONTROL salt_removed ${unsaltedInstalls === 0 && unsaltedUnkeyed === INSTALLS.length ? 'changed' : 'unchanged'} :: salted installs=${saltedInstalls} unkeyed=0 -> no salt installs=${unsaltedInstalls} unkeyed=${unsaltedUnkeyed}`
  );
  say('');
  say('## Control B: the D1 window widened to 2 days in a query copy');
  for (const row of widenedRows) {
    say(
      `MUTATED ${row.install_day} ${row.window_kind} installs=${row.installs} retained=${row.retained} pct=${pct(row.retention_pct)} publishable=${pct(row.publishable_pct)} sample=${row.sample} unkeyed=${row.first_runs_without_install_key}`
    );
  }
  say(
    `CONTROL window_widened ${saltedD1?.retained !== widenedD1?.retained ? 'changed' : 'unchanged'} :: ${cohortDay} 1-day retained ${saltedD1?.retained} -> ${widenedD1?.retained} (pct ${pct(saltedD1?.retention_pct)} -> ${pct(widenedD1?.retention_pct)})`
  );
  say('');
  say('## Checks');
  for (const result of checks) {
    say(`CHECK ${result.name} ${result.ok ? 'pass' : 'FAIL'} :: ${result.detail}`);
  }

  const failed = checks.filter((result) => !result.ok);
  const controlA = checks.find((result) => result.name === 'control_salt_removed');
  const controlB = checks.find((result) => result.name === 'control_window_widened');
  const controlsChanged = controlA?.ok === true && controlB?.ok === true;

  say('');
  say(
    failed.length === 0 && controlsChanged
      ? 'RESULT ok'
      : `RESULT failed (${failed.length} failing checks${controlsChanged ? '' : ', a control did not change a value'})`
  );

  const report = `${out.join('\n')}\n`;

  process.stdout.write(report);
  writeFileSync(join(OUT_DIR, 'last-retention-run.txt'), report);

  saltedStore.db.close();
  unsaltedStore.db.close();

  if (failed.length > 0 || !controlsChanged) process.exitCode = 1;
}

// Dispatch runs last, after every module-level constant is initialised: the
// child role starts its own app process before the parent's state exists.
if (process.env.PROOF_ROLE === 'install') {
  await runInstallProcess();
} else {
  await main();
}
