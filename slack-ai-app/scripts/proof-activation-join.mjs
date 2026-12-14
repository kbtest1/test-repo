#!/usr/bin/env node
// End-to-end proof of the A1 activation join on the real wire.
//
// The fixture check (docs/analytics/activation-queries-check.sql) proves the
// query against hand-written `events` rows. This script proves the layer the
// fixture cannot reach: the bodies the shipped app actually POSTs, mapped the
// way a PostHog export has to be mapped, joined by `install_key`.
//
// Chain under test, left to right, nothing merged and no provider configured:
//
//   shipped startup path `analytics.recordFirstRun()`   (as src/index.js calls it)
//     + shipped Slack message handler, injected model and Slack client
//     -> shipped analytics client, real HTTP POST to <host>/capture/
//     -> stub capture endpoint on 127.0.0.1 (one raw NDJSON line per POST)
//     -> SQLite table shaped like a PostHog export
//     -> mapping view `events`
//     -> docs/analytics/activation-queries.sql, unchanged
//
// Every app "process" is a separate child process, so a restart is a real
// restart over the same marker file and the marker's dedupe rule is exercised
// across a process boundary rather than in one address space.
//
// TRAFFIC LABEL: single-run synthetic traffic. Every message, reply, latency and
// identifier below is generated here. Nothing is production data and no value is
// inserted into the store by hand: the A1 numbers come only from POST bodies the
// stub endpoint received.
//
// Run: cd slack-ai-app && npm run proof:activation
//
// Controls are required: a salt-less run and a widened-window run must both
// change the printed A1 values, or this script exits non-zero.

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
const ACTIVATION_QUERIES = resolve(appRoot, '../docs/analytics/activation-queries.sql');
const ACTIVATION_CHECK = resolve(appRoot, '../docs/analytics/activation-queries-check.sql');

const API_KEY = 'phc_single_run_synthetic';
const SALT = 'single-run-synthetic-salt';
const PROJECT_COLUMN_VALUE = '777777';
const TEST_CHANNEL = 'CPROOFTEST';
const TEST_USER = 'UPROOFTEST';

// Must never reach the capture endpoint.
const MESSAGE_TEXT = 'synthetic activation question 4b1f';
const REPLY_TEXT = 'synthetic activation answer 6e2a';

// Install days are fixed so the clock is deterministic: an install on
// 2026-12-01 that replies on 2026-12-01 activates inside 1 day; an install on
// 2026-12-02 that replies on 2026-12-04 is 2 elapsed days, so it activates only
// inside the 7-day window.
const INSTALLS = [
  {
    id: 'install-1',
    team: 'T0A1',
    channel: 'C0A1',
    user: 'U0A1',
    installClock: '2026-12-01T09:00:00.000Z',
    reply: null
  },
  {
    id: 'install-2',
    team: 'T0A2',
    channel: 'C0A2',
    user: 'U0A2',
    installClock: '2026-12-01T09:10:00.000Z',
    restarts: 1,
    reply: { clock: '2026-12-01T10:00:00.000Z', kind: 'message:ok' }
  },
  {
    id: 'install-3',
    team: 'T0A3',
    channel: 'C0A3',
    user: 'U0A3',
    installClock: '2026-12-02T08:00:00.000Z',
    reply: { clock: '2026-12-02T09:00:00.000Z', kind: 'message:fallback' },
    testTraffic: { clock: '2026-12-02T09:30:00.000Z' }
  },
  {
    id: 'install-4',
    team: 'T0A4',
    channel: 'C0A4',
    user: 'U0A4',
    installClock: '2026-12-02T08:30:00.000Z',
    reply: { clock: '2026-12-04T10:00:00.000Z', kind: 'message:ok' }
  }
];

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

    if (install.reply) {
      await runChild(`${install.id}:reply`, {
        markerDir,
        clock: install.reply.clock,
        action: install.reply.kind,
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

function buildStore(label, bodies, { dbSuffix = '' } = {}) {
  const dbPath = join(OUT_DIR, `${label}${dbSuffix}.db`);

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
  //  * `timestamp` maps to `ts`; the day is substr(ts, 1, 10) on the ISO text.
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

const activationSql = readFileSync(ACTIVATION_QUERIES, 'utf8').trim().replace(/;$/, '');

function runA1(db, statement = activationSql) {
  return db.prepare(statement).all().map((row) => ({ ...row }));
}

// ---- formatting helpers ----------------------------------------------------

function pct(value) {
  return value === null || value === undefined ? 'NULL' : Number(value).toFixed(1);
}

function line(row) {
  return `A1 ${row.install_day} ${row.window_kind} installs=${row.installs} activated=${row.activated} pct=${pct(row.activation_pct)} publishable=${pct(row.publishable_pct)} sample=${row.sample} unkeyed=${row.first_runs_without_install_key}`;
}

function findRow(rows, day, kind) {
  return rows.find((row) => row.install_day === day && row.window_kind === kind);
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

  // Fixture baseline, so this output shows both boundaries side by side.
  const fixtureDbPath = join(OUT_DIR, 'fixture-baseline.db');
  rmSync(fixtureDbPath, { force: true });
  const fixtureRun = spawnSync('sqlite3', [fixtureDbPath], {
    input: readFileSync(ACTIVATION_CHECK, 'utf8'),
    encoding: 'utf8'
  });
  const fixtureTotal =
    fixtureRun.status === 0
      ? (fixtureRun.stdout ?? '')
          .split('\n')
          .filter((row) => row.startsWith('TOTAL|'))
          .pop()
      : null;

  // ---- stage 1: salted ----------------------------------------------------

  const saltedStore = buildStore('salted', salted.bodies);
  const saltedRows = runA1(saltedStore.db);
  const saltedEvents = countEvents(salted.bodies);

  // ---- stage 2: no salt ---------------------------------------------------

  const unsaltedStore = buildStore('no-salt', unsalted.bodies);
  const unsaltedRows = runA1(unsaltedStore.db);
  const unsaltedEvents = countEvents(unsalted.bodies);

  // ---- control B: widen the 1-day window in a copy of the query ----------

  const widened = activationSql.replace(
    "SELECT '1-day' AS window_kind, 1 AS max_days",
    "SELECT '1-day' AS window_kind, 2 AS max_days"
  );

  if (widened === activationSql) {
    throw new Error('control setup failed: the 1-day window line was not found in activation-queries.sql');
  }

  const widenedRows = runA1(saltedStore.db, widened);

  // ---- evidence ------------------------------------------------------------

  const firstRunBody = salted.bodies.find((body) => JSON.parse(body).event === 'first_run');
  const replyBody = salted.bodies.find((body) => {
    const row = JSON.parse(body);
    return row.event === 'reply_posted' && row.properties?.first_reply_day;
  });

  const nullColumns = saltedStore.db
    .prepare(
      `SELECT event_name,
              COUNT(*) AS rows,
              SUM(team_id IS NULL) AS team_id_null,
              SUM(user_key IS NULL) AS user_key_null,
              SUM(source IS NULL) AS source_null,
              SUM(day IS NULL) AS day_null,
              SUM(install_key IS NULL) AS install_key_null,
              SUM(first_reply_day IS NULL) AS first_reply_day_null,
              SUM(outcome IS NULL) AS outcome_null,
              SUM(slack_ok IS NULL) AS slack_ok_null
       FROM events GROUP BY event_name ORDER BY event_name`
    )
    .all();

  const identity = saltedStore.db
    .prepare(
      `SELECT
         (SELECT COUNT(*) FROM events
            WHERE event_name = 'first_run' AND install_key IS NOT NULL
              AND distinct_id = install_key) AS first_run_id_is_install_key,
         (SELECT COUNT(*) FROM events WHERE event_name = 'first_run') AS first_run_rows,
         (SELECT COUNT(*) FROM events
            WHERE event_name = 'reply_posted' AND instr(distinct_id, ':') > 0
              AND substr(distinct_id, 1, instr(distinct_id, ':') - 1) = team_id) AS reply_id_prefixed_by_team,
         (SELECT COUNT(*) FROM events WHERE event_name = 'reply_posted') AS reply_rows`
    )
    .get();

  // The join itself, row by row, from the same view the query reads. Printed so
  // a reviewer can recompute every A1 row by hand.
  const joinRows = saltedStore.db
    .prepare(
      `WITH installs AS (
         SELECT install_key,
                MIN(COALESCE(NULLIF(day, ''), substr(ts, 1, 10))) AS install_day
         FROM events
         WHERE event_name = 'first_run' AND install_key IS NOT NULL
         GROUP BY install_key
       ),
       replies AS (
         SELECT install_key, MIN(first_reply_day) AS first_reply_day
         FROM events
         WHERE event_name = 'reply_posted'
           AND install_key IS NOT NULL
           AND first_reply_day IS NOT NULL
           AND first_reply_day <> ''
           AND outcome = 'ok'
         GROUP BY install_key
       )
       SELECT i.install_day,
              substr(i.install_key, 1, 8) AS install_key_prefix,
              r.first_reply_day,
              CASE WHEN r.first_reply_day IS NULL THEN NULL
                   ELSE CAST(julianday(r.first_reply_day) - julianday(i.install_day) AS INTEGER)
              END AS elapsed_days
       FROM installs i
       LEFT JOIN replies r ON r.install_key = i.install_key
       ORDER BY i.install_day, i.install_key`
    )
    .all();

  const exportTeamIds = saltedStore.db
    .prepare('SELECT DISTINCT team_id FROM posthog_export')
    .all()
    .map((row) => row.team_id);
  const viewTeamIds = saltedStore.db
    .prepare('SELECT DISTINCT team_id FROM events WHERE team_id IS NOT NULL')
    .all()
    .map((row) => row.team_id);

  const saltedNdjson = readFileSync(salted.ndjsonPath, 'utf8');

  // ---- checks --------------------------------------------------------------

  const checks = [];
  const check = (name, ok, detail) => checks.push({ name, ok, detail });

  const d0 = '2026-12-01';
  const d1 = '2026-12-02';

  const saltedD0One = findRow(saltedRows, d0, '1-day');
  const saltedD06 = findRow(saltedRows, d0, '7-day');
  const saltedD1One = findRow(saltedRows, d1, '1-day');
  const saltedD17 = findRow(saltedRows, d1, '7-day');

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
    saltedEvents.first_run === 4,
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
    saltedEvents.reply_posted === 3,
    `${saltedEvents.reply_posted} reply_posted rows (ok, fallback, and the 2-day-later ok)`
  );
  check(
    'no_secret_text',
    !saltedNdjson.includes(MESSAGE_TEXT) &&
      !saltedNdjson.includes(REPLY_TEXT) &&
      !saltedNdjson.includes('U0A1') &&
      !saltedNdjson.includes('C0A1'),
    'no message text, reply text, raw user id or channel id on the wire'
  );
  check(
    'first_run_identity_nulls',
    nullColumns.find((row) => row.event_name === 'first_run')?.team_id_null === 4 &&
      nullColumns.find((row) => row.event_name === 'first_run')?.user_key_null === 4 &&
      nullColumns.find((row) => row.event_name === 'first_run')?.source_null === 4 &&
      nullColumns.find((row) => row.event_name === 'first_run')?.day_null === 0 &&
      nullColumns.find((row) => row.event_name === 'first_run')?.install_key_null === 0,
    'first_run: team_id, user_key and source are NULL on every row; day and install_key are present'
  );
  check(
    'distinct_id_not_a_user_key',
    Number(identity.first_run_id_is_install_key) === Number(identity.first_run_rows) &&
      Number(identity.reply_id_prefixed_by_team) === Number(identity.reply_rows),
    `first_run distinct_id equals install_key (${identity.first_run_id_is_install_key}/${identity.first_run_rows}); reply_posted distinct_id is team-prefixed (${identity.reply_id_prefixed_by_team}/${identity.reply_rows})`
  );
  const joinIntegrity = saltedStore.db
    .prepare(
      `SELECT
         (SELECT COUNT(*) FROM events WHERE event_name = 'reply_posted') AS reply_rows,
         (SELECT COUNT(*) FROM events r
            WHERE r.event_name = 'reply_posted'
              AND r.install_key IS NOT NULL
              AND EXISTS (SELECT 1 FROM events f
                            WHERE f.event_name = 'first_run'
                              AND f.install_key = r.install_key)) AS joined,
         (SELECT COUNT(DISTINCT install_key) FROM events WHERE event_name = 'first_run') AS install_keys,
         (SELECT COUNT(*) FROM events WHERE event_name = 'first_run') AS first_run_rows`
    )
    .get();

  check(
    'join_integrity',
    Number(joinIntegrity.joined) === Number(joinIntegrity.reply_rows) &&
      Number(joinIntegrity.install_keys) === Number(joinIntegrity.first_run_rows),
    `${joinIntegrity.joined}/${joinIntegrity.reply_rows} reply_posted rows join a first_run install_key; ${joinIntegrity.install_keys} distinct keys for ${joinIntegrity.first_run_rows} installs`
  );
  check(
    'export_team_id_ignored',
    exportTeamIds.join(',') === PROJECT_COLUMN_VALUE,
    `export column ${exportTeamIds.join(',')} is never the view team_id (${viewTeamIds.join(', ')})`
  );
  check(
    'a1_install_day_zero',
    saltedD0One?.installs === 2 && saltedD0One?.activated === 1,
    `${d0} 1-day installs=${saltedD0One?.installs} activated=${saltedD0One?.activated}`
  );
  check(
    'a1_same_day_reply',
    Number(saltedD0One?.activation_pct) === 50,
    `${d0} 1-day pct=${pct(saltedD0One?.activation_pct)}`
  );
  check(
    'a1_two_day_reply_outside_one_day',
    saltedD1One?.installs === 2 && saltedD1One?.activated === 0,
    `${d1} 1-day installs=${saltedD1One?.installs} activated=${saltedD1One?.activated}`
  );
  check(
    'a1_two_day_reply_inside_seven_days',
    saltedD17?.installs === 2 && saltedD17?.activated === 1,
    `${d1} 7-day installs=${saltedD17?.installs} activated=${saltedD17?.activated}`
  );
  check(
    'a1_publication_rules',
    saltedRows.length > 0 &&
      saltedRows.every((row) => row.sample === 'small sample' && row.publishable_pct === null),
    `${saltedRows.length} rows, all small sample with a NULL publishable_pct`
  );
  check(
    'a1_unkeyed_zero_with_salt',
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
  const unsaltedInstalls = oneDayOnly(unsaltedRows).reduce((sum, row) => sum + Number(row.installs), 0);
  const unsaltedNa = unsaltedRows.every(
    (row) => row.sample === 'n/a' && row.activation_pct === null && row.publishable_pct === null
  );

  check(
    'control_salt_removed',
    unsaltedInstalls === 0 && unsaltedUnkeyed === INSTALLS.length && unsaltedNa,
    `salt removed: installs ${saltedInstalls} -> ${unsaltedInstalls}, unkeyed 0 -> ${unsaltedUnkeyed}, every row n/a with NULL percentages`
  );

  // Control B: widened window.
  const widenedD1One = findRow(widenedRows, d1, '1-day');
  const widenedD0One = findRow(widenedRows, d0, '1-day');

  check(
    'control_window_widened',
    saltedD1One?.activated === 0 &&
      widenedD1One?.activated === 1 &&
      widenedD0One?.activated === 1,
    `1-day max_days 1 -> 2: ${d1} activated 0 -> 1, pct ${pct(saltedD1One?.activation_pct)} -> ${pct(widenedD1One?.activation_pct)}`
  );

  // ---- report --------------------------------------------------------------

  const out = [];
  const say = (text = '') => out.push(text);

  say('# Activation join proof: shipped startup + handler -> stub capture -> NDJSON -> SQLite -> view events -> activation-queries.sql');
  say('# Label: single-run synthetic traffic. No provider, no merge, no production data.');
  say('# Run: cd slack-ai-app && npm run proof:activation');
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
      : 'FIXTURE skipped (sqlite3 CLI not available)'
  );
  say('');
  say('## App processes: what each one did on the real wire');
  for (const stage of [salted, unsalted]) {
    say(`STAGE ${stage.label} bodies=${stage.captured} first_run=${countEvents(stage.bodies).first_run} reply_posted=${countEvents(stage.bodies).reply_posted}`);
    for (const step of stage.steps) {
      say(
        `  STEP ${step.label} clock=${step.clock} recordFirstRun=${step.startupRecorded} captured=${step.captured}`
      );
    }
  }
  say('');
  say('## Bodies exactly as the stub received them');
  if (firstRunBody) say(`BODY first_run ${firstRunBody}`);
  if (replyBody) say(`BODY reply_posted ${replyBody}`);
  say('');
  say('## The join, row by row (same view the query reads)');
  for (const row of joinRows) {
    say(
      `JOIN ${row.install_day} ${row.install_key_prefix} first_reply_day=${row.first_reply_day ?? '(none)'} elapsed_days=${row.elapsed_days ?? 'NULL'}`
    );
  }
  say('');
  say('## A1 from docs/analytics/activation-queries.sql, unchanged');
  for (const row of saltedRows) say(line(row));
  say('');
  say('## Columns the wire left NULL, per event');
  for (const row of nullColumns) {
    say(
      `NULLCOLS ${row.event_name} rows=${row.rows} team_id=${row.team_id_null} user_key=${row.user_key_null} source=${row.source_null} day=${row.day_null} install_key=${row.install_key_null} first_reply_day=${row.first_reply_day_null} outcome=${row.outcome_null} slack_ok=${row.slack_ok_null}`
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
  say('## Control B: 1-day window widened to 2 days in a query copy');
  for (const row of widenedRows) say(`MUTATED ${row.install_day} ${row.window_kind} installs=${row.installs} activated=${row.activated} pct=${pct(row.activation_pct)} publishable=${pct(row.publishable_pct)} sample=${row.sample} unkeyed=${row.first_runs_without_install_key}`);
  say(
    `CONTROL window_widened ${saltedD1One?.activated !== widenedD1One?.activated ? 'changed' : 'unchanged'} :: ${d1} 1-day activated ${saltedD1One?.activated} -> ${widenedD1One?.activated} (pct ${pct(saltedD1One?.activation_pct)} -> ${pct(widenedD1One?.activation_pct)})`
  );
  say('');
  say('## Checks');
  for (const result of checks) {
    say(`CHECK ${result.name} ${result.ok ? 'pass' : 'FAIL'} :: ${result.detail}`);
  }

  const failed = checks.filter((result) => !result.ok);

  say('');
  say(failed.length === 0 ? 'RESULT ok' : `RESULT failed (${failed.length} checks)`);

  const report = `${out.join('\n')}\n`;

  process.stdout.write(report);
  writeFileSync(join(OUT_DIR, 'last-run.txt'), report);

  saltedStore.db.close();
  unsaltedStore.db.close();

  if (failed.length > 0) process.exitCode = 1;
}

function countEvents(bodies) {
  const counts = { first_run: 0, reply_posted: 0 };

  for (const body of bodies) {
    const row = JSON.parse(body);

    if (row.event in counts) counts[row.event] += 1;
  }

  return counts;
}

// Dispatch runs last, after every module-level constant is initialised: the
// child role starts its own app process before the parent's state exists.
if (process.env.PROOF_ROLE === 'install') {
  await runInstallProcess();
} else {
  await main();
}
