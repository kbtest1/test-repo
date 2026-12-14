-- Self-check for retention-queries.sql.
--
-- Run with the sqlite3 CLI where it exists:
--   sqlite3 /var/tmp/retention-kpi.db < docs/analytics/retention-queries-check.sql
-- and where it does not, through Python's sqlite3 module:
--   python3 slack-ai-app/scripts/run-sqlite-check.py \
--       docs/analytics/retention-queries-check.sql /var/tmp/retention-kpi.db
-- The runner prints every result row with `|` as the separator and a NULL as an
-- empty field, which is what the CLI prints. The last row prints the assertion
-- totals as `TOTAL|<assertions>|<passed>|<failed>|PASS`.
--
-- The file builds a synthetic store in the shape of the events table the
-- reference query reads, covering 2026-12-01 to 2026-12-09, then runs the R1
-- and R7 statement from retention-queries.sql unchanged over it, plus one
-- widened copy that is the window control. Every expected value is asserted,
-- each assertion prints PASS or FAIL with the value it observed, and the last
-- row prints the totals.
--
-- Fixture cases, one per install unless stated:
--
--   2026-12-01  K01  install, one ok reply on the install day, nothing later
--   2026-12-01  K02  install, reply on day 1 (a D1 return) and again on day 4
--   2026-12-01  K03  install with no reply at all
--   2026-12-01  K04  install, reply on day 7 (a D7 return, not a D1 return)
--   2026-12-02  K05  install, only a fallback reply on day 1, so no return
--   2026-12-02  K06  install, reply on day 2 (outside both windows, inside the
--                   widened window)
--   2026-12-02  K07  install, reply on the install day and again on day 7
--   2026-12-01  K10  install with two replies on day 1 and one on day 2, so the
--                   DISTINCT counts are load-bearing: without them the widened
--                   window would count this install twice
--   2026-12-01  K11  install, one reply on day 6 (just inside a widened D7)
--   2026-12-01  K12  install, one reply on day 8 (just outside D7)
--   2026-12-03  30 installs, each with a reply on day 1: the small-sample rule
--                   turns off at 30, so both rows are publishable
--   2026-12-04  29 installs, each with a reply on day 1: still a small sample
--   2026-12-05  two installs in a store with no salt: install_key is NULL on
--                   both first_run and reply_posted, so nothing joins
--   2026-12-07  K08  first_run with no `day`, so the install day comes from ts,
--                   and a reply on day 1
--   2026-12-09  K09  install whose only reply is dated before the install day,
--                   which clock skew can produce; a negative offset is not a
--                   return
--
-- Traffic-only days: 2026-12-06 holds K02's second reply and 2026-12-08 holds
-- the replies of K04, K08 and K09. Neither may create a cohort row, because a
-- cohort day comes from first_run only.
--
-- Expected values (install day, window, installs/retained, percent, sample):
--
--   12-01  1-day  7/2   28.6  small sample
--   12-01  7-day  7/1   14.3  small sample
--   12-02  1-day  3/0    0.0  small sample
--   12-02  7-day  3/1   33.3  small sample
--   12-03  1-day 30/30 100.0  ok, publishable
--   12-03  7-day 30/0    0.0  ok, publishable
--   12-04  1-day 29/29 100.0  small sample, not publishable
--   12-04  7-day 29/0    0.0  small sample
--   12-05  0/0    n/a   unkeyed installs = 2
--   12-07  1-day  1/1  100.0  small sample
--   12-07  7-day  1/0    0.0  small sample
--   12-09  1-day  1/0    0.0  small sample
--   12-09  7-day  1/0    0.0  small sample
--
-- Window control: with the `1-day` window widened to days 1 to 2, 2026-12-02
-- moves from 0 retained to 1 (K06), while 2026-12-01 stays at 2, because a
-- return on the install day is still excluded and K10's two replies on day 1
-- count as one install. If the widened copy changes no printed value, the
-- window is not doing the work; if it counts K10 twice, the DISTINCT is gone.
--
-- The 7-day boundary is pinned from both sides: K11 replies on day 6 and K12 on
-- day 8, so a `6..7` or `7..8` window changes the 2026-12-01 7-day retained
-- count from 1 to 2 and fails the row assertion.
--
-- The R1 and R7 statements are copied verbatim from retention-queries.sql; if
-- one changes, change both. A mismatch here shows up as a wrong retention
-- value, not as a crash.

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
-- the first reply day only on the first counted reply, and its own ts. The
-- return day is read from that ts, because no per-reply day property exists.
INSERT INTO events (event_name, request_id, team_id, user_key, install_key, day, first_reply_day, source, outcome, slack_ok, ts) VALUES
-- K01: reply on the install day only.
('first_run', NULL, NULL, NULL, '00000000000000000000000000000001', '2026-12-01', NULL, NULL, NULL, NULL, '2026-12-01T09:00:00Z'),
('reply_posted', '10000000-0000-4000-8000-000000000001', 'T100', 'u1', '00000000000000000000000000000001', NULL, '2026-12-01', 'message', 'ok', 'true', '2026-12-01T09:05:00Z'),
-- K02: reply on day 1, which is the return, and again on day 4.
('first_run', NULL, NULL, NULL, '00000000000000000000000000000002', '2026-12-01', NULL, NULL, NULL, NULL, '2026-12-01T09:10:00Z'),
('reply_posted', '10000000-0000-4000-8000-000000000002', 'T100', 'u2', '00000000000000000000000000000002', NULL, '2026-12-02', 'message', 'ok', 'true', '2026-12-02T10:00:00Z'),
('reply_posted', '10000000-0000-4000-8000-000000000012', 'T100', 'u2', '00000000000000000000000000000002', NULL, NULL, 'slash_command', 'ok', 'true', '2026-12-06T11:00:00Z'),
-- K03: install, no reply at all.
('first_run', NULL, NULL, NULL, '00000000000000000000000000000003', '2026-12-01', NULL, NULL, NULL, NULL, '2026-12-01T09:20:00Z'),
-- K04: reply on day 7, the 7-day boundary.
('first_run', NULL, NULL, NULL, '00000000000000000000000000000004', '2026-12-01', NULL, NULL, NULL, NULL, '2026-12-01T09:30:00Z'),
('reply_posted', '10000000-0000-4000-8000-000000000004', 'T100', 'u4', '00000000000000000000000000000004', NULL, '2026-12-08', 'message', 'ok', 'true', '2026-12-08T09:05:00Z'),
-- K05: the only reply is a fallback on day 1, so the install does not return.
('first_run', NULL, NULL, NULL, '00000000000000000000000000000005', '2026-12-02', NULL, NULL, NULL, NULL, '2026-12-02T09:00:00Z'),
('reply_posted', '10000000-0000-4000-8000-000000000005', 'T100', 'u5', '00000000000000000000000000000005', NULL, NULL, 'message', 'fallback', 'true', '2026-12-03T09:05:00Z'),
-- K06: reply on day 2, outside both windows and inside the widened one.
('first_run', NULL, NULL, NULL, '00000000000000000000000000000006', '2026-12-02', NULL, NULL, NULL, NULL, '2026-12-02T09:10:00Z'),
('reply_posted', '10000000-0000-4000-8000-000000000006', 'T100', 'u6', '00000000000000000000000000000006', NULL, '2026-12-04', 'message', 'ok', 'true', '2026-12-04T09:05:00Z'),
-- K07: reply on the install day and again on day 7.
('first_run', NULL, NULL, NULL, '00000000000000000000000000000007', '2026-12-02', NULL, NULL, NULL, NULL, '2026-12-02T09:20:00Z'),
('reply_posted', '10000000-0000-4000-8000-000000000007', 'T700', 'u7', '00000000000000000000000000000007', NULL, '2026-12-02', 'message', 'ok', 'true', '2026-12-02T09:25:00Z'),
('reply_posted', '10000000-0000-4000-8000-000000000017', 'T700', 'u7', '00000000000000000000000000000007', NULL, NULL, 'message', 'ok', 'true', '2026-12-09T10:00:00Z'),
-- No salt: both installs and both replies carry no install_key.
('first_run', NULL, NULL, NULL, NULL, '2026-12-05', NULL, NULL, NULL, NULL, '2026-12-05T09:00:00Z'),
('first_run', NULL, NULL, NULL, NULL, '2026-12-05', NULL, NULL, NULL, NULL, '2026-12-05T09:30:00Z'),
('reply_posted', '10000000-0000-4000-8000-000000000009', 'T900', 'u9', NULL, NULL, '2026-12-05', 'message', 'ok', 'true', '2026-12-05T09:05:00Z'),
('reply_posted', '10000000-0000-4000-8000-000000000019', 'T900', 'u9', NULL, NULL, '2026-12-05', 'message', 'ok', 'true', '2026-12-05T09:35:00Z'),
-- K08: first_run with no `day`, so the install day falls back to ts.
('first_run', NULL, NULL, NULL, '00000000000000000000000000000008', NULL, NULL, NULL, NULL, NULL, '2026-12-07T09:00:00Z'),
('reply_posted', '10000000-0000-4000-8000-000000000008', 'T800', 'u8', '00000000000000000000000000000008', NULL, '2026-12-08', 'message', 'ok', 'true', '2026-12-08T09:05:00Z'),
-- K09: the only reply is dated before the install day.
('first_run', NULL, NULL, NULL, '00000000000000000000000000000009', '2026-12-09', NULL, NULL, NULL, NULL, '2026-12-09T09:00:00Z'),
('reply_posted', '10000000-0000-4000-8000-000000000010', 'T110', 'u10', '00000000000000000000000000000009', NULL, '2026-12-08', 'message', 'ok', 'true', '2026-12-08T23:59:00Z'),
-- K10: two counted replies on day 1 and one on day 2. The two day-1 replies
-- collapse to one install-day pair, and the widened window must still count the
-- install once.
('first_run', NULL, NULL, NULL, '0000000000000000000000000000000a', '2026-12-01', NULL, NULL, NULL, NULL, '2026-12-01T09:40:00Z'),
('reply_posted', '10000000-0000-4000-8000-00000000000a', 'T111', 'u11', '0000000000000000000000000000000a', NULL, '2026-12-02', 'message', 'ok', 'true', '2026-12-02T09:00:00Z'),
('reply_posted', '10000000-0000-4000-8000-00000000001a', 'T111', 'u11', '0000000000000000000000000000000a', NULL, NULL, 'message', 'ok', 'true', '2026-12-02T09:30:00Z'),
('reply_posted', '10000000-0000-4000-8000-00000000002a', 'T111', 'u11', '0000000000000000000000000000000a', NULL, NULL, 'message', 'ok', 'true', '2026-12-03T09:00:00Z'),
-- K11: one reply on day 6, just inside a widened 7-day window.
('first_run', NULL, NULL, NULL, '0000000000000000000000000000000b', '2026-12-01', NULL, NULL, NULL, NULL, '2026-12-01T09:45:00Z'),
('reply_posted', '10000000-0000-4000-8000-00000000000b', 'T112', 'u12', '0000000000000000000000000000000b', NULL, '2026-12-07', 'message', 'ok', 'true', '2026-12-07T09:00:00Z'),
-- K12: one reply on day 8, just outside the 7-day window.
('first_run', NULL, NULL, NULL, '0000000000000000000000000000000c', '2026-12-01', NULL, NULL, NULL, NULL, '2026-12-01T09:50:00Z'),
('reply_posted', '10000000-0000-4000-8000-00000000000c', 'T113', 'u13', '0000000000000000000000000000000c', NULL, '2026-12-09', 'message', 'ok', 'true', '2026-12-09T09:00:00Z');

-- 30 installs on 2026-12-03 with a reply on 2026-12-04: the small-sample label
-- must turn off at 30, so those rows are publishable.
WITH RECURSIVE n(x) AS (
    SELECT 1
    UNION ALL
    SELECT x + 1 FROM n WHERE x < 30
)
INSERT INTO events (event_name, request_id, team_id, user_key, install_key, day, first_reply_day, source, outcome, slack_ok, ts)
SELECT 'first_run', NULL, NULL, NULL, printf('%032x', 100 + x), '2026-12-03', NULL, NULL, NULL, NULL,
       '2026-12-03T09:00:00Z'
FROM n;

WITH RECURSIVE n(x) AS (
    SELECT 1
    UNION ALL
    SELECT x + 1 FROM n WHERE x < 30
)
INSERT INTO events (event_name, request_id, team_id, user_key, install_key, day, first_reply_day, source, outcome, slack_ok, ts)
SELECT 'reply_posted', printf('20000000-0000-4000-8000-0000000000%02d', x), 'T101', 'u101',
       printf('%032x', 100 + x), NULL, '2026-12-04', 'message', 'ok', 'true',
       '2026-12-04T09:05:00Z'
FROM n;

-- 29 installs on 2026-12-04 with a reply on 2026-12-05: one short of 30.
WITH RECURSIVE n(x) AS (
    SELECT 1
    UNION ALL
    SELECT x + 1 FROM n WHERE x < 29
)
INSERT INTO events (event_name, request_id, team_id, user_key, install_key, day, first_reply_day, source, outcome, slack_ok, ts)
SELECT 'first_run', NULL, NULL, NULL, printf('%032x', 200 + x), '2026-12-04', NULL, NULL, NULL, NULL,
       '2026-12-04T10:00:00Z'
FROM n;

WITH RECURSIVE n(x) AS (
    SELECT 1
    UNION ALL
    SELECT x + 1 FROM n WHERE x < 29
)
INSERT INTO events (event_name, request_id, team_id, user_key, install_key, day, first_reply_day, source, outcome, slack_ok, ts)
SELECT 'reply_posted', printf('30000000-0000-4000-8000-0000000000%02d', x), 'T102', 'u102',
       printf('%032x', 200 + x), NULL, '2026-12-05', 'message', 'ok', 'true',
       '2026-12-05T10:05:00Z'
FROM n;

-- The R1 and R7 statement, unchanged from retention-queries.sql, materialised
-- so the assertions can read it. The trailing ORDER BY is kept.
DROP TABLE IF EXISTS r1_rows;

CREATE TEMP TABLE r1_rows AS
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
returns AS (
    SELECT DISTINCT
        install_key,
        substr(ts, 1, 10) AS return_day
    FROM events
    WHERE event_name = 'reply_posted'
      AND install_key IS NOT NULL
      AND outcome = 'ok'
      AND ts IS NOT NULL
      AND length(ts) >= 10
),
joined AS (
    SELECT
        i.install_key,
        i.install_day,
        r.return_day,
        CAST(julianday(r.return_day) - julianday(i.install_day) AS INTEGER) AS day_offset
    FROM installs i
    LEFT JOIN returns r ON r.install_key = i.install_key
),
days AS (
    SELECT install_day FROM installs
    UNION
    SELECT install_day FROM unkeyed
),
windows AS (
    SELECT '1-day' AS window_kind, 1 AS min_days, 1 AS max_days
    UNION ALL
    SELECT '7-day' AS window_kind, 7 AS min_days, 7 AS max_days
),
scored AS (
    SELECT
        d.install_day,
        w.window_kind,
        COUNT(DISTINCT j.install_key) AS installs,
        COUNT(DISTINCT CASE
                          WHEN j.day_offset BETWEEN w.min_days AND w.max_days THEN j.install_key
                      END) AS retained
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
        s.retained,
        COALESCE(u.first_runs_without_install_key, 0) AS first_runs_without_install_key,
        CASE WHEN s.installs = 0 THEN NULL
             ELSE round(100.0 * s.retained / s.installs, 1) END AS retention_pct,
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
    retained,
    retention_pct,
    CASE WHEN sample = 'ok' THEN retention_pct ELSE NULL END AS publishable_pct,
    sample,
    first_runs_without_install_key
FROM labelled
-- 1-day first: the default reads before its variant, not in string order.
ORDER BY install_day, CASE window_kind WHEN '1-day' THEN 1 ELSE 2 END;

-- Window control: the same statement with the `1-day` window widened to days 1
-- to 2. Only the two window lines differ, so a reader can diff this block
-- against the one above.
DROP TABLE IF EXISTS r1_wide_rows;

CREATE TEMP TABLE r1_wide_rows AS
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
returns AS (
    SELECT DISTINCT
        install_key,
        substr(ts, 1, 10) AS return_day
    FROM events
    WHERE event_name = 'reply_posted'
      AND install_key IS NOT NULL
      AND outcome = 'ok'
      AND ts IS NOT NULL
      AND length(ts) >= 10
),
joined AS (
    SELECT
        i.install_key,
        i.install_day,
        r.return_day,
        CAST(julianday(r.return_day) - julianday(i.install_day) AS INTEGER) AS day_offset
    FROM installs i
    LEFT JOIN returns r ON r.install_key = i.install_key
),
days AS (
    SELECT install_day FROM installs
    UNION
    SELECT install_day FROM unkeyed
),
windows AS (
    SELECT '1-day' AS window_kind, 1 AS min_days, 2 AS max_days
    UNION ALL
    SELECT '7-day' AS window_kind, 7 AS min_days, 7 AS max_days
),
scored AS (
    SELECT
        d.install_day,
        w.window_kind,
        COUNT(DISTINCT j.install_key) AS installs,
        COUNT(DISTINCT CASE
                          WHEN j.day_offset BETWEEN w.min_days AND w.max_days THEN j.install_key
                      END) AS retained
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
        s.retained,
        COALESCE(u.first_runs_without_install_key, 0) AS first_runs_without_install_key,
        CASE WHEN s.installs = 0 THEN NULL
             ELSE round(100.0 * s.retained / s.installs, 1) END AS retention_pct,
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
    retained,
    retention_pct,
    CASE WHEN sample = 'ok' THEN retention_pct ELSE NULL END AS publishable_pct,
    sample,
    first_runs_without_install_key
FROM labelled
ORDER BY install_day, CASE window_kind WHEN '1-day' THEN 1 ELSE 2 END;

-- The computed retention value for every fixture row. A NULL percentage is
-- printed as `n/a` (no installs) or `withheld` (small sample), because SQLite's
-- CLI prints NULL as an empty field.
SELECT
    install_day,
    window_kind,
    installs,
    retained,
    CASE WHEN retention_pct IS NULL THEN 'n/a' ELSE printf('%.1f', retention_pct) END AS retention_pct,
    CASE WHEN publishable_pct IS NULL THEN 'withheld' ELSE printf('%.1f', publishable_pct) END AS publishable_pct,
    sample,
    first_runs_without_install_key
FROM r1_rows;

-- The same rows under the widened `1-day` window, so the control is visible
-- before the assertions read it.
SELECT
    install_day,
    window_kind,
    installs,
    retained,
    CASE WHEN retention_pct IS NULL THEN 'n/a' ELSE printf('%.1f', retention_pct) END AS retention_pct,
    CASE WHEN publishable_pct IS NULL THEN 'withheld' ELSE printf('%.1f', publishable_pct) END AS publishable_pct,
    sample,
    first_runs_without_install_key
FROM r1_wide_rows
WHERE window_kind = '1-day';

-- One assertion per fixture row, on the full value shape, so a wrong percent, a
-- wrong sample label, or a published small-sample value all fail.
DROP TABLE IF EXISTS expected_rows;

CREATE TEMP TABLE expected_rows (
    install_day TEXT,
    window_kind TEXT,
    installs INTEGER,
    retained INTEGER,
    pct REAL,
    publish REAL,
    sample TEXT,
    unkeyed INTEGER
);

INSERT INTO expected_rows VALUES
('2026-12-01', '1-day',  7,  2,  28.6, NULL,  'small sample', 0),
('2026-12-01', '7-day',  7,  1,  14.3, NULL,  'small sample', 0),
('2026-12-02', '1-day',  3,  0,   0.0, NULL,  'small sample', 0),
('2026-12-02', '7-day',  3,  1,  33.3, NULL,  'small sample', 0),
('2026-12-03', '1-day', 30, 30, 100.0, 100.0, 'ok',           0),
('2026-12-03', '7-day', 30,  0,   0.0,   0.0, 'ok',           0),
('2026-12-04', '1-day', 29, 29, 100.0, NULL,  'small sample', 0),
('2026-12-04', '7-day', 29,  0,   0.0, NULL,  'small sample', 0),
('2026-12-05', '1-day',  0,  0,  NULL,  NULL,  'n/a',          2),
('2026-12-05', '7-day',  0,  0,  NULL,  NULL,  'n/a',          2),
('2026-12-07', '1-day',  1,  1, 100.0, NULL,  'small sample', 0),
('2026-12-07', '7-day',  1,  0,   0.0, NULL,  'small sample', 0),
('2026-12-09', '1-day',  1,  0,   0.0, NULL,  'small sample', 0),
('2026-12-09', '7-day',  1,  0,   0.0, NULL,  'small sample', 0);

DROP TABLE IF EXISTS checks;

CREATE TEMP TABLE checks (
    metric TEXT,
    actual TEXT,
    expected TEXT
);

-- Fixture shape controls: the store holds 73 first_run rows and 76 reply rows.
INSERT INTO checks
SELECT 'control first_run rows', CAST(COUNT(*) AS TEXT), '73'
FROM events WHERE event_name = 'first_run';

INSERT INTO checks
SELECT 'control reply rows', CAST(COUNT(*) AS TEXT), '76'
FROM events WHERE event_name = 'reply_posted';

INSERT INTO checks
SELECT 'control distinct install keys', CAST(COUNT(DISTINCT install_key) AS TEXT), '71'
FROM events WHERE install_key IS NOT NULL;

INSERT INTO checks
SELECT 'control first_run rows without install_key', CAST(COUNT(*) AS TEXT), '2'
FROM events WHERE event_name = 'first_run' AND install_key IS NULL;

INSERT INTO checks
SELECT 'control reply rows without install_key', CAST(COUNT(*) AS TEXT), '2'
FROM events WHERE event_name = 'reply_posted' AND install_key IS NULL;

-- K10 posts two counted replies on day 1 and one on day 2. The two day-1 rows
-- must collapse to one return day, which is what makes the DISTINCT counts and
-- the `2 -> 2` widened control below load-bearing.
INSERT INTO checks
SELECT 'fixture K10 ok replies dated 2026-12-02', CAST(COUNT(*) AS TEXT), '2'
FROM events
WHERE event_name = 'reply_posted'
  AND outcome = 'ok'
  AND install_key = '0000000000000000000000000000000a'
  AND substr(ts, 1, 10) = '2026-12-02';

INSERT INTO checks
SELECT 'fixture K10 distinct return days on its 1-day offset',
       CAST(COUNT(*) AS TEXT), '1'
FROM (
    SELECT DISTINCT substr(ts, 1, 10) AS return_day
    FROM events
    WHERE event_name = 'reply_posted'
      AND outcome = 'ok'
      AND install_key = '0000000000000000000000000000000a'
      AND substr(ts, 1, 10) = '2026-12-02'
);

-- K11 replies on day 6 and K12 on day 8, so the 7-day boundary is pinned on
-- both sides: a `6..7` or `7..8` window changes the 2026-12-01 7-day row.
INSERT INTO checks
SELECT 'fixture off-boundary replies on day 6 and day 8',
       CAST(COUNT(*) AS TEXT), '2'
FROM events
WHERE event_name = 'reply_posted'
  AND outcome = 'ok'
  AND install_key IN ('0000000000000000000000000000000b', '0000000000000000000000000000000c');

-- Fixture case: K02's second reply lands on 2026-12-06, a day with no install.
INSERT INTO checks
SELECT 'fixture reply-only day 2026-12-06 rows',
       CAST(COUNT(*) AS TEXT), '1'
FROM events WHERE substr(ts, 1, 10) = '2026-12-06';

-- Fixture case: K09's only reply is dated one day before its install.
INSERT INTO checks
SELECT 'fixture offset of the only K09 reply',
       CAST(CAST(
           julianday((SELECT substr(ts, 1, 10) FROM events
                       WHERE event_name = 'reply_posted'
                         AND install_key = '00000000000000000000000000000009'))
           - julianday((SELECT day FROM events
                         WHERE event_name = 'first_run'
                           AND install_key = '00000000000000000000000000000009'))
       AS INTEGER) AS TEXT),
       '-1';

-- One row per expected cohort, compared as a full signature.
INSERT INTO checks
SELECT
    'R row ' || e.install_day || ' ' || e.window_kind AS metric,
    COALESCE(
        a.install_day || '|' || a.window_kind || '|' || a.installs || '|' || a.retained || '|' ||
        CASE WHEN a.retention_pct IS NULL THEN 'NULL'
             ELSE printf('%.1f', a.retention_pct) END || '|' ||
        CASE WHEN a.publishable_pct IS NULL THEN 'NULL'
             ELSE printf('%.1f', a.publishable_pct) END || '|' ||
        a.sample || '|' || a.first_runs_without_install_key,
        '(no row)'
    ) AS actual,
    e.install_day || '|' || e.window_kind || '|' || e.installs || '|' || e.retained || '|' ||
    CASE WHEN e.pct IS NULL THEN 'NULL' ELSE printf('%.1f', e.pct) END || '|' ||
    CASE WHEN e.publish IS NULL THEN 'NULL' ELSE printf('%.1f', e.publish) END || '|' ||
    e.sample || '|' || e.unkeyed AS expected
FROM expected_rows e
LEFT JOIN r1_rows a
       ON a.install_day = e.install_day AND a.window_kind = e.window_kind;

-- No cohort row may come from traffic alone.
INSERT INTO checks
SELECT 'R no cohort row for reply-only 2026-12-06', CAST(COUNT(*) AS TEXT), '0'
FROM r1_rows WHERE install_day = '2026-12-06';

INSERT INTO checks
SELECT 'R no cohort row for reply-only 2026-12-08', CAST(COUNT(*) AS TEXT), '0'
FROM r1_rows WHERE install_day = '2026-12-08';

INSERT INTO checks
SELECT 'R row count', CAST(COUNT(*) AS TEXT), '14'
FROM r1_rows;

INSERT INTO checks
SELECT 'R window kinds',
       COALESCE(GROUP_CONCAT(window_kind, ','), '(none)'), '1-day,7-day'
FROM (SELECT DISTINCT window_kind FROM r1_rows ORDER BY window_kind);

-- Invariants across every row.
INSERT INTO checks
SELECT 'R no percentage below 0 or above 100', CAST(COUNT(*) AS TEXT), '0'
FROM r1_rows WHERE retention_pct < 0 OR retention_pct > 100;

INSERT INTO checks
SELECT 'R retained never exceeds installs', CAST(COUNT(*) AS TEXT), '0'
FROM r1_rows WHERE retained > installs;

INSERT INTO checks
SELECT 'R every zero-install row is n/a with NULL percentages', CAST(COUNT(*) AS TEXT), '0'
FROM r1_rows
WHERE installs = 0
  AND NOT (sample = 'n/a' AND retention_pct IS NULL AND publishable_pct IS NULL);

INSERT INTO checks
SELECT 'R every small-sample row withholds its percentage', CAST(COUNT(*) AS TEXT), '0'
FROM r1_rows
WHERE sample = 'small sample'
  AND NOT (publishable_pct IS NULL AND retention_pct IS NOT NULL);

INSERT INTO checks
SELECT 'R only an ok sample publishes a percentage', CAST(COUNT(*) AS TEXT), '0'
FROM r1_rows WHERE sample <> 'ok' AND publishable_pct IS NOT NULL;

-- The window control: the widened copy must move a printed value, and it must
-- leave the install-day exclusion and the `7-day` window where they were.
INSERT INTO checks
SELECT 'control widened: 2026-12-02 1-day retained',
       (SELECT retained FROM r1_rows WHERE install_day = '2026-12-02' AND window_kind = '1-day')
       || ' -> ' ||
       (SELECT retained FROM r1_wide_rows WHERE install_day = '2026-12-02' AND window_kind = '1-day'),
       '0 -> 1';

INSERT INTO checks
SELECT 'control widened: 2026-12-02 1-day retention_pct',
       (SELECT printf('%.1f', retention_pct) FROM r1_rows WHERE install_day = '2026-12-02' AND window_kind = '1-day')
       || ' -> ' ||
       (SELECT printf('%.1f', retention_pct) FROM r1_wide_rows WHERE install_day = '2026-12-02' AND window_kind = '1-day'),
       '0.0 -> 33.3';

INSERT INTO checks
SELECT 'control widened: install-day return still excluded on 2026-12-01',
       (SELECT retained FROM r1_rows WHERE install_day = '2026-12-01' AND window_kind = '1-day')
       || ' -> ' ||
       (SELECT retained FROM r1_wide_rows WHERE install_day = '2026-12-01' AND window_kind = '1-day'),
       '2 -> 2';

INSERT INTO checks
SELECT 'control widened: 7-day rows that moved',
       CAST(COUNT(*) AS TEXT), '0'
FROM r1_rows a
JOIN r1_wide_rows w
  ON w.install_day = a.install_day AND w.window_kind = a.window_kind
WHERE a.window_kind = '7-day'
  AND (a.retained <> w.retained OR a.installs <> w.installs);

INSERT INTO checks
SELECT 'control widened: rows whose retained count changed',
       CAST(COUNT(*) AS TEXT), '1'
FROM r1_rows a
JOIN r1_wide_rows w
  ON w.install_day = a.install_day AND w.window_kind = a.window_kind
WHERE a.retained <> w.retained;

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
