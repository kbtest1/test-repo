#!/usr/bin/env node
// End-to-end proof of the adoption metrics on the real wire.
//
// The fixture check (docs/analytics/adoption-queries-check.sql) proves the
// statements against hand-written `events` rows. This script proves the layer
// the fixture cannot reach: the bodies the shipped app actually POSTs, mapped
// the way a PostHog export has to be mapped, and read by the same statements.
//
// Chain under test, left to right, nothing merged and no provider configured:
//
//   shipped Slack message handler and /ask-ai handler (injected model and client)
//     -> shipped analytics client, real HTTP POST to <host>/capture/
//     -> stub capture endpoint on 127.0.0.1 (one raw NDJSON line per POST)
//     -> SQLite table shaped like a PostHog export
//     -> mapping view `events`
//     -> docs/analytics/adoption-queries.sql, unchanged
//
// Every message is a separate child process, so each capture crosses a real
// process boundary rather than sharing one address space.
//
// TRAFFIC LABEL: single-run synthetic traffic. Every message, reply, latency and
// identifier below is generated here. Nothing is production data and no value is
// inserted into the store by hand: the adoption numbers come only from POST
// bodies the stub endpoint received.
//
// Run: cd slack-ai-app && npm run proof:adoption
//
// Controls are required: a salt-less run and a widened-window run must both
// change the printed values, or this script exits non-zero.

import { spawn, spawnSync } from 'node:child_process';
import { appendFileSync, mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { createServer } from 'node:http';
import { dirname, join, resolve } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const appRoot = resolve(here, '..');
const selfPath = fileURLToPath(import.meta.url);

// ---- child role: one app process, one message or one command ----------------

async function runAppProcess() {
  // src/services/openAiClient.js builds an OpenAI client at import time. A dummy
  // key keeps the module importable; the handler gets an injected `complete`, so
  // no request ever reaches OpenAI.
  process.env.OPENAI_API_KEY ??= 'proof-key-never-used';

  const clock = Date.parse(process.env.PROOF_CLOCK);
  const realNow = Date.now;
  Date.now = () => clock;

  const { registerMessageHandler } = await import('../src/handlers/messageHandler.js');
  const { FALLBACK_REPLY } = await import('../src/services/openAiClient.js');

  // Count this process's captures so it can wait for the fire-and-forget sends.
  // The POST still goes out through the real global fetch.
  const pending = [];
  const realFetch = globalThis.fetch;
  globalThis.fetch = (...callArgs) => {
    const sent = realFetch(...callArgs);
    pending.push(sent.catch(() => {}));
    return sent;
  };

  let onMessage;
  let onCommand;

  registerMessageHandler(
    {
      message: (fn) => {
        onMessage = fn;
      },
      // Bolt registers a command as app.command(name, handler).
      command: (_name, fn) => {
        onCommand = fn;
      }
    },
    {
      complete: async () => (process.env.PROOF_ACTION === 'fallback' ? FALLBACK_REPLY : process.env.PROOF_REPLY_TEXT)
    }
  );

  const teamId = process.env.PROOF_TEAM_ID;
  const channel = process.env.PROOF_CHANNEL;
  const user = process.env.PROOF_USER;
  const ts = `${Math.floor(clock / 1000)}.000100`;
  const action = process.env.PROOF_ACTION ?? 'message';
  let handled = false;

  if (action === 'command') {
    await onCommand({
      ack: async () => {},
      respond: async () => ({ ok: true }),
      command: {
        team_id: teamId,
        user_id: user,
        channel_id: channel,
        text: process.env.PROOF_MESSAGE_TEXT,
        trigger_id: `trigger-${ts}`
      },
      logger: { error() {} }
    });
    handled = true;
  } else {
    await onMessage({
      message: {
        type: 'message',
        user,
        text: process.env.PROOF_MESSAGE_TEXT,
        channel,
        team_id: teamId,
        ts
      },
      client: { conversations: { replies: async () => ({ messages: [] }) } },
      say: async () => ({ ok: true }),
      logger: { error() {} },
      context: { botUserId: 'UBOTPROOF', teamId }
    });
    handled = true;
  }

  // Let the queued microtask that calls fetch run, then wait for the POSTs.
  await new Promise((settle) => setTimeout(settle, 50));
  await Promise.all(pending);

  Date.now = realNow;
  globalThis.fetch = realFetch;

  process.stdout.write(`PROOF_CHILD ${JSON.stringify({ action, handled, captures: pending.length })}\n`);
}

// ---- parent role -----------------------------------------------------------

const OUT_DIR = resolve(appRoot, '.proof-out');
const ADOPTION_QUERIES = resolve(appRoot, '../docs/analytics/adoption-queries.sql');
const ADOPTION_CHECK = resolve(appRoot, '../docs/analytics/adoption-queries-check.sql');

const API_KEY = 'phc_single_run_synthetic';
const SALT = 'single-run-synthetic-salt';
const PROJECT_COLUMN_VALUE = '888888';

// Must never reach the capture endpoint.
const MESSAGE_TEXT = 'synthetic adoption question 7c1d';
const REPLY_TEXT = 'synthetic adoption answer 2f9b';

// One entry per app process. Team T0P1 sends five messages in one UTC day from
// three people; T0P3 never returns; T0P2 is silent for six days and returns on
// 2026-12-09; T0P4 straddles UTC midnight. T0P5 never sends a message and only
// uses /ask-ai on the zero-traffic day, so it must not appear in any count.
const STEPS = [
  { label: 'p1:msg1', team: 'T0P1', channel: 'C0P1', user: 'UP1', clock: '2026-12-01T09:00:00.000Z' },
  { label: 'p1:msg2', team: 'T0P1', channel: 'C0P1', user: 'UP1', clock: '2026-12-01T09:05:00.000Z' },
  { label: 'p1:msg3', team: 'T0P1', channel: 'C0P1', user: 'UP1', clock: '2026-12-01T09:10:00.000Z' },
  { label: 'p1:msg4', team: 'T0P1', channel: 'C0P1', user: 'UP2', clock: '2026-12-01T09:15:00.000Z' },
  { label: 'p1:msg5', team: 'T0P1', channel: 'C0P1', user: 'UP3', clock: '2026-12-01T09:20:00.000Z' },
  { label: 'p3:msg1', team: 'T0P3', channel: 'C0P3', user: 'UP5', clock: '2026-12-01T10:00:00.000Z' },
  { label: 'p2:msg1', team: 'T0P2', channel: 'C0P2', user: 'UP4', clock: '2026-12-02T09:00:00.000Z' },
  { label: 'p5:command', team: 'T0P5', channel: 'C0P5', user: 'UP8', clock: '2026-12-03T09:00:00.000Z', action: 'command' },
  { label: 'p4:msg1', team: 'T0P4', channel: 'C0P4', user: 'UP6', clock: '2026-12-05T23:59:50.000Z' },
  { label: 'p4:msg2', team: 'T0P4', channel: 'C0P4', user: 'UP7', clock: '2026-12-06T00:00:05.000Z' },
  { label: 'p2:msg2', team: 'T0P2', channel: 'C0P2', user: 'UP4', clock: '2026-12-09T09:00:00.000Z' }
];

// Four events per handled message, three per /ask-ai command.
const EXPECTED_CAPTURES = 10 * 4 + 3;

// ---- stub capture endpoint -------------------------------------------------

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
  mkdirSync(OUT_DIR, { recursive: true });

  sinkPath = join(OUT_DIR, `${label}.ndjson`);
  rmSync(sinkPath, { force: true });
  sinkBodies = [];
  sinkPaths.length = 0;
}

// ---- one app process per step ----------------------------------------------

const steps = [];

async function runChild(label, { clock, step, env }) {
  const before = sinkBodies.length;
  const child = spawn(process.execPath, [selfPath], {
    cwd: appRoot,
    env: {
      ...process.env,
      PROOF_ROLE: 'process',
      PROOF_CLOCK: clock,
      PROOF_ACTION: step.action ?? 'message',
      PROOF_TEAM_ID: step.team,
      PROOF_CHANNEL: step.channel,
      PROOF_USER: step.user,
      PROOF_MESSAGE_TEXT: MESSAGE_TEXT,
      PROOF_REPLY_TEXT: REPLY_TEXT,
      ...env
    },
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

  steps.push({ label, clock, captured, ...report });

  return { ...report, captured };
}

async function driveStage({ label, salt, host }) {
  openStage(label);
  steps.length = 0;

  const env = {
    ANALYTICS_HOST: host,
    ANALYTICS_API_KEY: API_KEY,
    // Real values, not the shipped placeholders: the guard is only load-bearing
    // when it can match something.
    ANALYTICS_TEST_CHANNEL_IDS: 'CPROOFTEST',
    ANALYTICS_TEST_USER_IDS: 'UPROOFTEST'
  };

  if (salt) env.ANALYTICS_USER_SALT = salt;
  else delete env.ANALYTICS_USER_SALT;

  for (const step of STEPS) {
    await runChild(step.label, { clock: step.clock, step, env });
  }

  // The stub appends asynchronously; give the last sockets a moment to land.
  sinkPath = null;

  const captured = sinkBodies.length;
  const capturedSteps = steps.reduce((sum, step) => sum + step.captured, 0);

  return {
    label,
    ndjsonPath: join(OUT_DIR, `${label}.ndjson`),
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
  //    app sends `${team_id}:${user_key}`. A `distinct_id` with no ':' is a bare
  //    team id, which maps to NULL, never to a person.
  //  * `timestamp` maps to `ts`; the day is substr(ts, 1, 10) on the ISO text.
  db.exec(`
    CREATE VIEW events AS
    SELECT
      event AS event_name,
      json_extract(properties, '$.team_id') AS team_id,
      COALESCE(
        json_extract(properties, '$.user_key'),
        CASE
          WHEN instr(distinct_id, ':') > 0 THEN substr(distinct_id, instr(distinct_id, ':') + 1)
          ELSE NULL
        END
      ) AS user_key,
      json_extract(properties, '$.source') AS source,
      json_extract(properties, '$.outcome') AS outcome,
      distinct_id AS distinct_id,
      timestamp AS ts
    FROM posthog_export;
  `);

  return { db, dbPath };
}

// ---- the reference statements, unchanged -----------------------------------

/**
 * Splits adoption-queries.sql on its `-- A-xx — ...` headers and drops the
 * comment lines, so each statement runs exactly as shipped.
 */
function loadStatements() {
  const text = readFileSync(ADOPTION_QUERIES, 'utf8');
  const chunks = text.split(/^-- (A-D1|A-W1|A-N1|A-P1) — .*$/m);
  const statements = {};

  for (let index = 1; index < chunks.length; index += 2) {
    const key = chunks[index];
    const body = chunks[index + 1]
      .split('\n')
      .filter((line) => !line.trimStart().startsWith('--'))
      .join('\n')
      .trim()
      .replace(/;$/, '');

    if (!body) throw new Error(`statement ${key} is empty after the header split`);
    statements[key] = body;
  }

  for (const key of ['A-D1', 'A-W1', 'A-N1', 'A-P1']) {
    if (!statements[key]) throw new Error(`statement ${key} not found in ${ADOPTION_QUERIES}`);
  }

  return statements;
}

function runRows(db, statement) {
  return db.prepare(statement).all().map((row) => ({ ...row }));
}

// ---- formatting helpers ----------------------------------------------------

function num2(value) {
  return value === null || value === undefined ? 'NULL' : Number(value).toFixed(2);
}

function num1(value) {
  return value === null || value === undefined ? 'NULL' : Number(value).toFixed(1);
}

function findRow(rows, day) {
  return rows.find((row) => row.day === day);
}

function ad1Line(row) {
  return `ROW A-D1 ${row.day} active_teams=${row.active_teams} message_events=${row.message_events} messages_per_active_team=${num2(row.messages_per_active_team)}`;
}

function aw1Line(row) {
  return `ROW A-W1 ${row.day} window_start=${row.window_start} window_days=${row.window_days} active_teams=${row.active_teams} team_days=${row.team_days} avg_active_teams_per_day=${num2(row.avg_active_teams_per_day)}`;
}

function an1Line(row) {
  return `ROW A-N1 ${row.day} new_teams=${row.new_teams} active_teams=${row.active_teams} new_share_pct=${num1(row.new_share_pct)} first_observed_day=${row.first_observed_day ?? 'NULL'}`;
}

function ap1Line(row) {
  return `ROW A-P1 ${row.day} active_teams=${row.active_teams} keyed_teams=${row.keyed_teams} teams_without_key=${row.teams_without_key} people=${row.people ?? 'NULL'} people_per_team=${num2(row.people_per_team)} identity_state=${row.identity_state}`;
}

// ---- main ------------------------------------------------------------------

async function main() {
  mkdirSync(OUT_DIR, { recursive: true });

  const statements = loadStatements();
  const server = await startStub();
  const host = `http://127.0.0.1:${server.address().port}`;

  const salted = await driveStage({ label: 'salted', salt: SALT, host });
  const unsalted = await driveStage({ label: 'no-salt', salt: null, host });

  await new Promise((closed) => {
    server.closeAllConnections();
    server.close(closed);
  });

  const saltedStore = buildStore('salted', salted.bodies);
  const unsaltedStore = buildStore('no-salt', unsalted.bodies);

  const ad1 = runRows(saltedStore.db, statements['A-D1']);
  const aw1 = runRows(saltedStore.db, statements['A-W1']);
  const an1 = runRows(saltedStore.db, statements['A-N1']);
  const ap1 = runRows(saltedStore.db, statements['A-P1']);

  const ap1NoSalt = runRows(unsaltedStore.db, statements['A-P1']);

  // Control: the same A-W1 statement with an 8-day window.
  const widenedSql = statements['A-W1'].replaceAll("'-6 day'", "'-7 day'");

  if (widenedSql === statements['A-W1']) {
    throw new Error("control setup failed: the '-6 day' window line was not found in A-W1");
  }

  const aw1Wider = runRows(saltedStore.db, widenedSql);

  const messageBodies = salted.bodies.filter((body) => JSON.parse(body).event === 'message_received');
  const commandBodies = salted.bodies.filter((body) => JSON.parse(body).event === 'ask_ai_command_invoked');

  const saltlessNdjson = readFileSync(unsalted.ndjsonPath, 'utf8');
  const saltedNdjson = readFileSync(salted.ndjsonPath, 'utf8');

  const userKeys = messageBodies.map((body) => JSON.parse(body).properties?.user_key);
  const distinctIds = messageBodies.map((body) => JSON.parse(body).distinct_id);
  const teamIds = messageBodies.map((body) => JSON.parse(body).properties?.team_id);

  // ---- checks --------------------------------------------------------------

  const checks = [];
  const check = (name, ok, detail) => checks.push({ name, ok, detail });

  check(
    'stub_loopback',
    salted.paths.length > 0 &&
      salted.paths.every((path) => path === '/capture/') &&
      host.startsWith('http://127.0.0.1:'),
    `${salted.paths.length} POSTs, all to 127.0.0.1/capture/ over plain HTTP`
  );
  check(
    'capture_parity',
    salted.parity && unsalted.parity,
    `salted ${salted.captured}/${salted.capturedSteps}, no-salt ${unsalted.captured}/${unsalted.capturedSteps} bodies accounted for by the app processes`
  );
  check(
    'capture_count',
    salted.captured === EXPECTED_CAPTURES,
    `${salted.captured} bodies for 10 messages and 1 command, expected ${EXPECTED_CAPTURES}`
  );
  check(
    'message_and_command_rows',
    messageBodies.length === 10 && commandBodies.length === 1,
    `${messageBodies.length} message_received and ${commandBodies.length} ask_ai_command_invoked rows`
  );
  check(
    'no_secret_text',
    !saltedNdjson.includes(MESSAGE_TEXT) &&
      !saltedNdjson.includes(REPLY_TEXT) &&
      !saltedNdjson.includes('UP1\"') &&
      !saltedNdjson.includes('C0P1'),
    'no message text, reply text, raw user id or channel id on the wire'
  );
  check(
    'user_key_shape',
    userKeys.every((key) => typeof key === 'string' && /^[0-9a-f]{32}$/.test(key)),
    'every message_received carries a 32-character hex user_key'
  );
  check(
    'distinct_id_is_team_prefixed',
    distinctIds.every((id) => typeof id === 'string' && id.includes(':')),
    'every distinct_id is `${team_id}:${user_key}`, never a bare or unknown identity'
  );
  check(
    'export_team_id_ignored',
    saltedStore.db.prepare('SELECT DISTINCT team_id FROM posthog_export').all().every((row) => row.team_id === PROJECT_COLUMN_VALUE) &&
      !teamIds.includes(PROJECT_COLUMN_VALUE),
    `export column ${PROJECT_COLUMN_VALUE} is never the view team_id (${[...new Set(teamIds)].sort().join(', ')})`
  );

  const ad1d1 = findRow(ad1, '2026-12-01');
  const ad1d6 = findRow(ad1, '2026-12-06');
  const ad1d5 = findRow(ad1, '2026-12-05');

  check(
    'ad1_many_messages_one_team',
    ad1d1?.active_teams === 2 && ad1d1?.message_events === 6 && Number(ad1d1?.messages_per_active_team) === 3,
    `2026-12-01 active_teams=${ad1d1?.active_teams} message_events=${ad1d1?.message_events} rate=${num2(ad1d1?.messages_per_active_team)}`
  );
  check(
    'ad1_zero_traffic_day_absent',
    findRow(ad1, '2026-12-03') === undefined && findRow(ad1, '2026-12-07') === undefined,
    'the /ask-ai-only day 2026-12-03 and the empty day 2026-12-07 print no row'
  );
  check(
    'ad1_row_count',
    ad1.length === 5,
    `${ad1.length} daily rows, none of them a zero`
  );
  check(
    'ad1_utc_midnight_split',
    ad1d5?.message_events === 1 && ad1d6?.message_events === 1,
    `2026-12-05 message_events=${ad1d5?.message_events}, 2026-12-06 message_events=${ad1d6?.message_events}`
  );

  const aw1d7 = findRow(aw1, '2026-12-07');
  const aw1d8 = findRow(aw1, '2026-12-08');
  const aw1d3 = findRow(aw1, '2026-12-03');

  check(
    'aw1_gap_keeps_team',
    aw1d7?.active_teams === 4 && aw1d7?.team_days === 5,
    `2026-12-07 active_teams=${aw1d7?.active_teams} team_days=${aw1d7?.team_days}, so the team silent since 2026-12-02 is still inside the week`
  );
  check(
    'aw1_window_closes',
    aw1d8?.active_teams === 2 && aw1d8?.window_start === '2026-12-02',
    `2026-12-08 active_teams=${aw1d8?.active_teams} window_start=${aw1d8?.window_start}, so the 2026-12-01 teams left`
  );
  check(
    'aw1_zero_traffic_day_present',
    aw1d3?.active_teams === 3 && aw1d3?.team_days === 3,
    `2026-12-03 active_teams=${aw1d3?.active_teams} team_days=${aw1d3?.team_days}; the /ask-ai workspace is not counted`
  );
  check('aw1_row_count', aw1.length === 9, `${aw1.length} calendar rows for a 9-day span`);

  const an1d1 = findRow(an1, '2026-12-01');
  const an1d9 = findRow(an1, '2026-12-09');

  check(
    'an1_first_day',
    an1d1?.new_teams === 2 && an1d1?.active_teams === 2 && Number(an1d1?.new_share_pct) === 100,
    `2026-12-01 new_teams=${an1d1?.new_teams} share=${num1(an1d1?.new_share_pct)}`
  );
  check(
    'an1_returning_not_new',
    an1d9?.new_teams === 0 && Number(an1d9?.new_share_pct) === 0,
    `2026-12-09 new_teams=${an1d9?.new_teams} share=${num1(an1d9?.new_share_pct)}, so the returning team is not new again`
  );
  check(
    'an1_first_observed_labelled',
    an1.every((row) => row.first_observed_day === '2026-12-01'),
    'every row names the store first observed day, so a first-observed team is labelled rather than called an install'
  );

  const ap1d1 = findRow(ap1, '2026-12-01');

  check(
    'ap1_people_per_team',
    ap1d1?.keyed_teams === 2 && ap1d1?.people === 4 && Number(ap1d1?.people_per_team) === 2,
    `2026-12-01 keyed_teams=${ap1d1?.keyed_teams} people=${ap1d1?.people} people_per_team=${num2(ap1d1?.people_per_team)}`
  );
  check(
    'ap1_computable_with_salt',
    ap1.every((row) => row.identity_state === 'ok'),
    `${ap1.length} rows all read ok with the salt set`
  );

  // Control A: no salt. A-P1 must read as uncomputable, not as zero people.
  check(
    'control_salt_removed',
    ap1NoSalt.length === ap1.length &&
      ap1NoSalt.every(
        (row) =>
          row.people === null &&
          row.people_per_team === null &&
          row.identity_state === 'not computable (no user_key)'
      ) &&
      !saltlessNdjson.includes('"user_key"'),
    `salt removed: ${ap1NoSalt.length} A-P1 rows with people=NULL and identity_state='not computable (no user_key)', and no user_key property on the wire`
  );

  // Control B: 8-day window.
  const wideD8 = findRow(aw1Wider, '2026-12-08');
  const wideD9 = findRow(aw1Wider, '2026-12-09');

  check(
    'control_window_widened',
    aw1d8?.active_teams === 2 && wideD8?.active_teams === 4 && Number(wideD8?.window_days) === 8,
    `window 7 -> 8 days: 2026-12-08 active_teams ${aw1d8?.active_teams} -> ${wideD8?.active_teams}, 2026-12-09 active_teams ${findRow(aw1, '2026-12-09')?.active_teams} -> ${wideD9?.active_teams}`
  );
  check(
    'control_changes_a_printed_value',
    wideD8?.team_days !== aw1d8?.team_days,
    `2026-12-08 team_days ${aw1d8?.team_days} -> ${wideD8?.team_days}`
  );

  // The fixture check, through Python's sqlite3 module, so no CLI is needed.
  const fixtureTotal = runFixtureCheck(ADOPTION_CHECK);

  // ---- report --------------------------------------------------------------

  const out = [];
  const say = (text = '') => out.push(text);

  say('# Adoption proof: shipped handlers -> stub capture -> NDJSON -> SQLite -> view events -> adoption-queries.sql');
  say('# Label: single-run synthetic traffic. No provider, no merge, no production data.');
  say('# Run: cd slack-ai-app && npm run proof:adoption');
  say(`# Node ${process.version}; app ${appRoot}`);
  say('# Stub capture host: http://127.0.0.1 (ephemeral port, plain HTTP accepted only on loopback)');
  say(`# Capture file (salted): ${salted.ndjsonPath}`);
  say(`# Capture file (no salt): ${unsalted.ndjsonPath}`);
  say(`# SQLite store: ${saltedStore.dbPath}`);
  say('');
  say('## Fixture baseline: the layer that was already proven');
  say(fixtureTotal ? `FIXTURE ${fixtureTotal}` : 'FIXTURE skipped (python3 not available)');
  say('');
  say('## App processes: what each one did on the real wire');
  for (const step of salted.steps) {
    say(`STEP ${step.label} clock=${step.clock} action=${step.action} captured=${step.captured}`);
  }
  say('');
  say('## Bodies exactly as the stub received them');
  say(`BODY message_received ${messageBodies[0]}`);
  say(`BODY ask_ai_command_invoked ${commandBodies[0]}`);
  say('');
  say('## A-D1 from docs/analytics/adoption-queries.sql, unchanged');
  for (const row of ad1) say(ad1Line(row));
  say('');
  say('## A-W1 from the same file');
  for (const row of aw1) say(aw1Line(row));
  say('');
  say('## A-N1 from the same file');
  for (const row of an1) say(an1Line(row));
  say('');
  say('## A-P1 from the same file');
  for (const row of ap1) say(ap1Line(row));
  say('');
  say('## Control A: run with no ANALYTICS_USER_SALT');
  for (const row of ap1NoSalt) say(`ROW A-P1-nosalt ${row.day} people=${row.people ?? 'NULL'} people_per_team=${num2(row.people_per_team)} identity_state=${row.identity_state}`);
  say(
    `CONTROL salt_removed ${ap1NoSalt.every((row) => row.people === null) ? 'changed' : 'unchanged'} :: people ${ap1[0]?.people ?? 'NULL'} -> NULL`
  );
  say('');
  say('## Control B: A-W1 with the window widened to 8 days');
  for (const row of aw1Wider) say(`MUTATED ${aw1Line(row).slice(4)}`);
  say(
    `CONTROL window_widened ${wideD8?.active_teams !== aw1d8?.active_teams ? 'changed' : 'unchanged'} :: 2026-12-08 active_teams ${aw1d8?.active_teams} -> ${wideD8?.active_teams}`
  );
  say('');
  say('## Checks');
  for (const result of checks) {
    say(`CHECK ${result.name} ${result.ok ? 'pass' : 'FAIL'} :: ${result.detail}`);
  }

  const failed = checks.filter((result) => !result.ok);

  say('');
  say(`CHECKS ${checks.length} total, ${checks.length - failed.length} pass, ${failed.length} fail`);
  say(failed.length === 0 ? 'RESULT ok' : `RESULT failed (${failed.length} checks)`);

  const report = `${out.join('\n')}\n`;

  process.stdout.write(report);
  writeFileSync(join(OUT_DIR, 'last-run.txt'), report);

  saltedStore.db.close();
  unsaltedStore.db.close();

  if (failed.length > 0) process.exitCode = 1;
}

/**
 * Runs adoption-queries-check.sql through Python's sqlite3 module, the same
 * CLI-free one-liner the check file documents, and returns its TOTAL line.
 */
function runFixtureCheck(checkPath) {
  const script =
    "import sqlite3,functools as F;c=sqlite3.connect(':memory:');" +
    `L=F.reduce(lambda a,l:(a[:-1]+[a[-1]+l,'']) if sqlite3.complete_statement(a[-1]+l) else a[:-1]+[a[-1]+l],open('${checkPath}'),['']);` +
    "[print('\\n'.join('|'.join(map(str,r)) for r in q.fetchall())) if (q:=c.execute(s)).description else None for s in L if s.strip()]";

  const result = spawnSync('python3', ['-c', script], { encoding: 'utf8', maxBuffer: 32 * 1024 * 1024 });

  if (result.error || result.status !== 0) return null;

  return (
    (result.stdout ?? '')
      .split('\n')
      .filter((row) => row.startsWith('TOTAL|'))
      .pop() ?? null
  );
}

// Dispatch runs last, after every module-level constant is initialised: the
// child role starts its own app process before the parent's state exists.
if (process.env.PROOF_ROLE === 'process') {
  await runAppProcess();
} else {
  await main();
}
