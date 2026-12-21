-- Self-check for activation-queries.sql.
--
-- Run: sqlite3 /var/tmp/activation-kpi.db < docs/analytics/activation-queries-check.sql
--
-- The file builds a synthetic store in the shape of the events table the
-- reference query reads, covering 2026-12-01 to 2026-12-11, then runs the A1
-- statement from activation-queries.sql unchanged over it. Every expected value
-- is asserted, each assertion prints PASS or FAIL, and the last row prints the
-- totals.
--
-- Fixture cases, one per install unless stated:
--
--   2026-12-01  K01  install with no reply at all
--   2026-12-02  K02  install and a reply on the same UTC day (0 days)
--   2026-12-03  K03  install and only a fallback reply, so no first_reply_day
--   2026-12-04  K04  install and a reply 2 days later (outside 1, inside 7)
--   2026-12-05  K05  install and a reply exactly 7 days later (7-day boundary)
--   2026-12-05  K06  install and a reply 8 days later (outside 7)
--   2026-12-07  K07  install and a same-day reply; the app starts again on
--                    2026-12-08, emits no second first_run, and posts traffic
--   2026-12-09  two installs in a store with no salt: install_key is NULL on
--                    both first_run and reply_posted, so nothing joins
--   2026-12-10  30 installs, all activated: the small-sample rule turns off
--   2026-12-11  29 installs, all activated: still a small sample
--
-- Traffic-only days: 2026-12-06 holds a later reply from K02 with no
-- first_reply_day, and 2026-12-08 holds the restart traffic from K07. Neither
-- may create a cohort row, because a cohort day comes from first_run only.
--
-- Expected A1 values (installs/activated, percent, sample):
--
--   12-01  1/0    0.0   small sample     both windows
--   12-02  1/1  100.0   small sample     both windows
--   12-03  1/0    0.0   small sample     both windows
--   12-04  1/0    0.0   1-day;  1/1 100.0  7-day
--   12-05  2/0    0.0   1-day;  2/1  50.0  7-day
--   12-07  1/1  100.0   small sample     both windows
--   12-09  0/0    n/a   unkeyed installs = 2
--   12-10 30/30 100.0   ok, publishable
--   12-11 29/29 100.0   small sample, not publishable
--
-- The store has two first_run rows on 2026-12-09 and 68 first_run rows in all.
-- The A1 statement is copied verbatim from activation-queries.sql; if one
-- changes, change both. A mismatch here shows up as a wrong activation value,
-- not as a crash.

DROP TABLE IF EXISTS events;

CREATE TABLE events (
    event_name TEXT,
    request_id TEXT,
    team_id TEXT,
    user_key TEXT,
    install_key TEXT,
    day TEXT,
    first_reply_day TEXT,
    source TEXT,
    outcome TEXT,
    failed_step TEXT,
    error_class TEXT,
    latency_ms INTEGER,
    duration_ms INTEGER,
    slack_ok TEXT,
    thread_reply TEXT,
    channel_type TEXT,
    model TEXT,
    message_length_bucket TEXT,
    response_length_bucket TEXT,
    context_message_count INTEGER,
    ts TEXT
);

-- The real first_run payload carries day and install_key, and no request_id,
-- team_id, user_key, source, or channel. reply_posted carries the install key,
-- the first reply day only on the first counted ok reply, and its own ts.
INSERT INTO events (event_name, request_id, team_id, user_key, install_key, day, first_reply_day, source, outcome, slack_ok, ts) VALUES
-- K01: install, no reply.
('first_run', NULL, NULL, NULL, '00000000000000000000000000000001', '2026-12-01', NULL, NULL, NULL, NULL, '2026-12-01T09:00:00Z'),
-- K02: reply on the install day.
('first_run', NULL, NULL, NULL, '00000000000000000000000000000002', '2026-12-02', NULL, NULL, NULL, NULL, '2026-12-02T09:00:00Z'),
('reply_posted', '10000000-0000-4000-8000-000000000002', 'T100', 'u2', '00000000000000000000000000000002', NULL, '2026-12-02', 'message', 'ok', 'true', '2026-12-02T09:04:00Z'),
-- K02 again on 2026-12-06: a later reply, no first_reply_day.
('reply_posted', '10000000-0000-4000-8000-000000000012', 'T100', 'u2', '00000000000000000000000000000002', NULL, NULL, 'message', 'ok', 'true', '2026-12-06T11:00:00Z'),
-- K03: the only reply is a fallback, and the app writes no first_reply_day.
('first_run', NULL, NULL, NULL, '00000000000000000000000000000003', '2026-12-03', NULL, NULL, NULL, NULL, '2026-12-03T09:00:00Z'),
('reply_posted', '10000000-0000-4000-8000-000000000003', 'T100', 'u3', '00000000000000000000000000000003', NULL, NULL, 'message', 'fallback', 'true', '2026-12-03T09:06:00Z'),
-- K04: first reply 2 days after install.
('first_run', NULL, NULL, NULL, '00000000000000000000000000000004', '2026-12-04', NULL, NULL, NULL, NULL, '2026-12-04T09:00:00Z'),
('reply_posted', '10000000-0000-4000-8000-000000000004', 'T100', 'u4', '00000000000000000000000000000004', NULL, '2026-12-06', 'message', 'ok', 'true', '2026-12-06T09:05:00Z'),
-- K05: first reply exactly 7 days after install, the 7-day boundary.
('first_run', NULL, NULL, NULL, '00000000000000000000000000000005', '2026-12-05', NULL, NULL, NULL, NULL, '2026-12-05T09:00:00Z'),
('reply_posted', '10000000-0000-4000-8000-000000000005', 'T100', 'u5', '00000000000000000000000000000005', NULL, '2026-12-12', 'message', 'ok', 'true', '2026-12-12T09:05:00Z'),
-- K06: first reply 8 days after install, outside the 7-day window.
('first_run', NULL, NULL, NULL, '00000000000000000000000000000006', '2026-12-05', NULL, NULL, NULL, NULL, '2026-12-05T10:00:00Z'),
('reply_posted', '10000000-0000-4000-8000-000000000006', 'T100', 'u6', '00000000000000000000000000000006', NULL, '2026-12-13', 'message', 'ok', 'true', '2026-12-13T09:05:00Z'),
-- K07: install and reply on 2026-12-07, then a restart on 2026-12-08 that
-- emits no first_run. The /ask-ai journey counts too, so the restart reply is a
-- slash_command reply.
('first_run', NULL, NULL, NULL, '00000000000000000000000000000007', '2026-12-07', NULL, NULL, NULL, NULL, '2026-12-07T08:00:00Z'),
('reply_posted', '10000000-0000-4000-8000-000000000007', 'T700', 'u7', '00000000000000000000000000000007', NULL, '2026-12-07', 'message', 'ok', 'true', '2026-12-07T08:03:00Z'),
('reply_posted', '10000000-0000-4000-8000-000000000017', 'T700', 'u7', '00000000000000000000000000000007', NULL, NULL, 'slash_command', 'ok', 'true', '2026-12-08T10:00:00Z'),
-- No salt: both installs and both replies carry no install_key.
('first_run', NULL, NULL, NULL, NULL, '2026-12-09', NULL, NULL, NULL, NULL, '2026-12-09T09:00:00Z'),
('first_run', NULL, NULL, NULL, NULL, '2026-12-09', NULL, NULL, NULL, NULL, '2026-12-09T09:30:00Z'),
('reply_posted', '10000000-0000-4000-8000-000000000009', 'T900', 'u9', NULL, NULL, '2026-12-09', 'message', 'ok', 'true', '2026-12-09T09:05:00Z'),
('reply_posted', '10000000-0000-4000-8000-000000000019', 'T900', 'u9', NULL, NULL, '2026-12-09', 'message', 'ok', 'true', '2026-12-09T09:35:00Z');

-- 30 activated installs on 2026-12-10: the small-sample label must turn off at
-- 30, so the row is publishable.
WITH RECURSIVE n(x) AS (
    SELECT 1
    UNION ALL
    SELECT x + 1 FROM n WHERE x < 30
)
INSERT INTO events (event_name, request_id, team_id, user_key, install_key, day, first_reply_day, source, outcome, slack_ok, ts)
SELECT 'first_run', NULL, NULL, NULL, printf('%032x', 100 + x), '2026-12-10', NULL, NULL, NULL, NULL,
       '2026-12-10T09:00:00Z'
FROM n;

WITH RECURSIVE n(x) AS (
    SELECT 1
    UNION ALL
    SELECT x + 1 FROM n WHERE x < 30
)
INSERT INTO events (event_name, request_id, team_id, user_key, install_key, day, first_reply_day, source, outcome, slack_ok, ts)
SELECT 'reply_posted', printf('20000000-0000-4000-8000-0000000000%02d', x), 'T101', 'u101',
       printf('%032x', 100 + x), NULL, '2026-12-10', 'message', 'ok', 'true',
       '2026-12-10T09:05:00Z'
FROM n;

-- 29 activated installs on 2026-12-11: one short of 30, so still small.
WITH RECURSIVE n(x) AS (
    SELECT 1
    UNION ALL
    SELECT x + 1 FROM n WHERE x < 29
)
INSERT INTO events (event_name, request_id, team_id, user_key, install_key, day, first_reply_day, source, outcome, slack_ok, ts)
SELECT 'first_run', NULL, NULL, NULL, printf('%032x', 200 + x), '2026-12-11', NULL, NULL, NULL, NULL,
       '2026-12-11T09:00:00Z'
FROM n;

WITH RECURSIVE n(x) AS (
    SELECT 1
    UNION ALL
    SELECT x + 1 FROM n WHERE x < 29
)
INSERT INTO events (event_name, request_id, team_id, user_key, install_key, day, first_reply_day, source, outcome, slack_ok, ts)
SELECT 'reply_posted', printf('30000000-0000-4000-8000-0000000000%02d', x), 'T102', 'u102',
       printf('%032x', 200 + x), NULL, '2026-12-11', 'message', 'ok', 'true',
       '2026-12-11T09:05:00Z'
FROM n;

-- The A1 statement, unchanged from activation-queries.sql, materialised so the
-- assertions can read it. The trailing ORDER BY is kept.
DROP TABLE IF EXISTS a1_rows;

CREATE TEMP TABLE a1_rows AS
WITH installs AS (
    SELECT
        install_key,
        MIN(COALESCE(NULLIF(day, ''), substr(ts, 1, 10))) AS install_day
    FROM events
    WHERE event_name = 'first_run'
      AND install_key IS NOT NULL
    GROUP BY install_key
),
unkeyed AS (
    SELECT
        COALESCE(NULLIF(day, ''), substr(ts, 1, 10)) AS install_day,
        COUNT(*) AS first_runs_without_install_key
    FROM events
    WHERE event_name = 'first_run'
      AND install_key IS NULL
    GROUP BY 1
),
first_replies AS (
    SELECT
        install_key,
        MIN(first_reply_day) AS first_reply_day
    FROM events
    WHERE event_name = 'reply_posted'
      AND install_key IS NOT NULL
      AND first_reply_day IS NOT NULL
      AND first_reply_day <> ''
      AND outcome = 'ok'
    GROUP BY install_key
),
joined AS (
    SELECT
        i.install_key,
        i.install_day,
        r.first_reply_day,
        CAST(julianday(r.first_reply_day) - julianday(i.install_day) AS INTEGER) AS elapsed_days
    FROM installs i
    LEFT JOIN first_replies r ON r.install_key = i.install_key
),
days AS (
    SELECT install_day FROM installs
    UNION
    SELECT install_day FROM unkeyed
),
windows AS (
    SELECT '1-day' AS window_kind, 1 AS max_days
    UNION ALL
    SELECT '7-day' AS window_kind, 7 AS max_days
),
scored AS (
    SELECT
        d.install_day,
        w.window_kind,
        COUNT(j.install_key) AS installs,
        SUM(CASE WHEN j.elapsed_days BETWEEN 0 AND w.max_days THEN 1 ELSE 0 END) AS activated
    FROM days d
    CROSS JOIN windows w
    LEFT JOIN joined j ON j.install_day = d.install_day
    GROUP BY d.install_day, w.window_kind
),
labelled AS (
    SELECT
        s.install_day,
        s.window_kind,
        s.installs,
        s.activated,
        COALESCE(u.first_runs_without_install_key, 0) AS first_runs_without_install_key,
        CASE WHEN s.installs = 0 THEN NULL
             ELSE round(100.0 * s.activated / s.installs, 1) END AS activation_pct,
        CASE WHEN s.installs = 0 THEN 'n/a'
             WHEN s.installs < 30 THEN 'small sample'
             ELSE 'ok' END AS sample
    FROM scored s
    LEFT JOIN unkeyed u ON u.install_day = s.install_day
)
SELECT
    install_day,
    window_kind,
    installs,
    activated,
    activation_pct,
    CASE WHEN sample = 'ok' THEN activation_pct ELSE NULL END AS publishable_pct,
    sample,
    first_runs_without_install_key
FROM labelled
-- 1-day first: the default reads before its variant, not in string order.
ORDER BY install_day, CASE window_kind WHEN '1-day' THEN 1 ELSE 2 END;

-- The computed activation value for every fixture row. A NULL percentage is
-- printed as `n/a` (no installs) or `withheld` (small sample), because SQLite's
-- CLI prints NULL as an empty field.
SELECT
    install_day,
    window_kind,
    installs,
    activated,
    CASE WHEN activation_pct IS NULL THEN 'n/a' ELSE printf('%.1f', activation_pct) END AS activation_pct,
    CASE WHEN publishable_pct IS NULL THEN 'withheld' ELSE printf('%.1f', publishable_pct) END AS publishable_pct,
    sample,
    first_runs_without_install_key
FROM a1_rows;

-- One assertion per fixture row, on the full value shape, so a wrong percent, a
-- wrong sample label, or a published small-sample value all fail.
DROP TABLE IF EXISTS expected_rows;

CREATE TEMP TABLE expected_rows (
    install_day TEXT,
    window_kind TEXT,
    installs INTEGER,
    activated INTEGER,
    pct REAL,
    publish REAL,
    sample TEXT,
    unkeyed INTEGER
);

INSERT INTO expected_rows VALUES
('2026-12-01', '1-day',  1,  0,   0.0, NULL,  'small sample', 0),
('2026-12-01', '7-day',  1,  0,   0.0, NULL,  'small sample', 0),
('2026-12-02', '1-day',  1,  1, 100.0, NULL,  'small sample', 0),
('2026-12-02', '7-day',  1,  1, 100.0, NULL,  'small sample', 0),
('2026-12-03', '1-day',  1,  0,   0.0, NULL,  'small sample', 0),
('2026-12-03', '7-day',  1,  0,   0.0, NULL,  'small sample', 0),
('2026-12-04', '1-day',  1,  0,   0.0, NULL,  'small sample', 0),
('2026-12-04', '7-day',  1,  1, 100.0, NULL,  'small sample', 0),
('2026-12-05', '1-day',  2,  0,   0.0, NULL,  'small sample', 0),
('2026-12-05', '7-day',  2,  1,  50.0, NULL,  'small sample', 0),
('2026-12-07', '1-day',  1,  1, 100.0, NULL,  'small sample', 0),
('2026-12-07', '7-day',  1,  1, 100.0, NULL,  'small sample', 0),
('2026-12-09', '1-day',  0,  0,  NULL,  NULL,  'n/a',          2),
('2026-12-09', '7-day',  0,  0,  NULL,  NULL,  'n/a',          2),
('2026-12-10', '1-day', 30, 30, 100.0, 100.0, 'ok',           0),
('2026-12-10', '7-day', 30, 30, 100.0, 100.0, 'ok',           0),
('2026-12-11', '1-day', 29, 29, 100.0, NULL,  'small sample', 0),
('2026-12-11', '7-day', 29, 29, 100.0, NULL,  'small sample', 0);

DROP TABLE IF EXISTS checks;

CREATE TEMP TABLE checks (
    metric TEXT,
    actual TEXT,
    expected TEXT
);

-- Fixture shape controls: the store holds 68 first_run rows and 69 reply rows.
INSERT INTO checks
SELECT 'control first_run rows', CAST(COUNT(*) AS TEXT), '68'
FROM events WHERE event_name = 'first_run';

INSERT INTO checks
SELECT 'control reply rows', CAST(COUNT(*) AS TEXT), '69'
FROM events WHERE event_name = 'reply_posted';

INSERT INTO checks
SELECT 'control distinct install keys', CAST(COUNT(DISTINCT install_key) AS TEXT), '66'
FROM events WHERE install_key IS NOT NULL;

INSERT INTO checks
SELECT 'control first_run rows without install_key', CAST(COUNT(*) AS TEXT), '2'
FROM events WHERE event_name = 'first_run' AND install_key IS NULL;

-- Fixture case 4: the 2026-12-08 start emits no first_run, so K07 has exactly
-- one, and the restart day holds traffic.
INSERT INTO checks
SELECT 'fixture restart: one first_run for K07', CAST(COUNT(*) AS TEXT), '1'
FROM events
WHERE event_name = 'first_run' AND install_key = '00000000000000000000000000000007';

INSERT INTO checks
SELECT 'fixture restart: 2026-12-08 holds traffic', CAST(COUNT(*) AS TEXT), '1'
FROM events
WHERE substr(ts, 1, 10) = '2026-12-08' AND install_key = '00000000000000000000000000000007';

-- One row per expected cohort, compared as a full signature.
INSERT INTO checks
SELECT
    'A1 row ' || e.install_day || ' ' || e.window_kind AS metric,
    COALESCE(
        a.install_day || '|' || a.window_kind || '|' || a.installs || '|' || a.activated || '|' ||
        CASE WHEN a.activation_pct IS NULL THEN 'NULL'
             ELSE printf('%.1f', a.activation_pct) END || '|' ||
        CASE WHEN a.publishable_pct IS NULL THEN 'NULL'
             ELSE printf('%.1f', a.publishable_pct) END || '|' ||
        a.sample || '|' || a.first_runs_without_install_key,
        '(no row)'
    ) AS actual,
    e.install_day || '|' || e.window_kind || '|' || e.installs || '|' || e.activated || '|' ||
    CASE WHEN e.pct IS NULL THEN 'NULL' ELSE printf('%.1f', e.pct) END || '|' ||
    CASE WHEN e.publish IS NULL THEN 'NULL' ELSE printf('%.1f', e.publish) END || '|' ||
    e.sample || '|' || e.unkeyed AS expected
FROM expected_rows e
LEFT JOIN a1_rows a
       ON a.install_day = e.install_day AND a.window_kind = e.window_kind;

-- No cohort row may come from traffic alone.
INSERT INTO checks
SELECT 'A1 no cohort row for traffic-only 2026-12-06', CAST(COUNT(*) AS TEXT), '0'
FROM a1_rows WHERE install_day = '2026-12-06';

INSERT INTO checks
SELECT 'A1 no cohort row for restart day 2026-12-08', CAST(COUNT(*) AS TEXT), '0'
FROM a1_rows WHERE install_day = '2026-12-08';

INSERT INTO checks
SELECT 'A1 row count', CAST(COUNT(*) AS TEXT), '18'
FROM a1_rows;

INSERT INTO checks
SELECT 'A1 window kinds',
       COALESCE(GROUP_CONCAT(window_kind, ','), '(none)'), '1-day,7-day'
FROM (SELECT DISTINCT window_kind FROM a1_rows ORDER BY window_kind);

-- Invariants across every row.
INSERT INTO checks
SELECT 'A1 no percentage below 0 or above 100', CAST(COUNT(*) AS TEXT), '0'
FROM a1_rows WHERE activation_pct < 0 OR activation_pct > 100;

INSERT INTO checks
SELECT 'A1 every zero-install row is n/a with NULL percentages', CAST(COUNT(*) AS TEXT), '0'
FROM a1_rows
WHERE installs = 0
  AND NOT (sample = 'n/a' AND activation_pct IS NULL AND publishable_pct IS NULL);

INSERT INTO checks
SELECT 'A1 every small-sample row withholds its percentage', CAST(COUNT(*) AS TEXT), '0'
FROM a1_rows
WHERE sample = 'small sample'
  AND NOT (publishable_pct IS NULL AND activation_pct IS NOT NULL);

INSERT INTO checks
SELECT 'A1 only an ok sample publishes a percentage', CAST(COUNT(*) AS TEXT), '0'
FROM a1_rows WHERE sample <> 'ok' AND publishable_pct IS NOT NULL;

-- Each assertion, then the totals.
SELECT metric, actual, expected,
       CASE WHEN actual = expected THEN 'PASS' ELSE 'FAIL' END AS result
FROM checks
ORDER BY rowid;

SELECT 'TOTAL' AS metric,
       COUNT(*) AS assertions,
       SUM(CASE WHEN actual = expected THEN 1 ELSE 0 END) AS passed,
       SUM(CASE WHEN actual = expected THEN 0 ELSE 1 END) AS failed,
       CASE WHEN SUM(CASE WHEN actual = expected THEN 0 ELSE 1 END) = 0
            THEN 'PASS' ELSE 'FAIL' END AS result
FROM checks;
