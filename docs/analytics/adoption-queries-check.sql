-- Self-check for adoption-queries.sql.
--
-- Run with the sqlite3 CLI where it exists:
--   sqlite3 /var/tmp/adoption-kpi.db < docs/analytics/adoption-queries-check.sql
-- and where it does not, through Python's sqlite3 module:
--   python3 -c "import sqlite3,functools as F;c=sqlite3.connect(':memory:');L=F.reduce(lambda a,l:(a[:-1]+[a[-1]+l,'']) if sqlite3.complete_statement(a[-1]+l) else a[:-1]+[a[-1]+l],open('docs/analytics/adoption-queries-check.sql'),['']);[print('\n'.join('|'.join(map(str,r)) for r in q.fetchall())) if (q:=c.execute(s)).description else None for s in L if s.strip()]"  # no sqlite3 CLI needed: Python 3.8+ stdlib, checked on 3.12
-- The last row prints the assertion totals as
-- `TOTAL|<assertions>|<passed>|<failed>|PASS`.
--
-- The file builds a synthetic store in the shape of the events table the
-- reference statements read, covering 2026-12-01 to 2026-12-09, then runs the
-- A-D1, A-W1, A-N1 and A-P1 statements from adoption-queries.sql unchanged over
-- it, plus one mutated copy per metric. Every expected value is asserted, each
-- assertion prints PASS or FAIL, and the last row prints the totals.
--
-- Fixture cases:
--
--   T01  five messages on 2026-12-01 from three people (u1 three times, u2, u3),
--        so a broken DISTINCT on team_id or on user_key changes a printed value
--   T02  one message on 2026-12-02, then nothing for six days, then one message
--        on 2026-12-09: the gap must not drop it from a 7-day window that still
--        covers 2026-12-02, and it must not count as new again on 2026-12-09
--   T03  one message on 2026-12-01 and never again, so its 7-day window closes
--        after 2026-12-07
--   T04  one message at 2026-12-05T23:59:50Z and one at 2026-12-06T00:00:05Z:
--        the UTC day boundary puts them on two days
--
-- Non-counted rows: a `reply_posted` on 2026-12-03 (the zero-traffic day), a
-- `message_received` from the test team TTEST, and a `message_received` with no
-- team_id on 2026-12-07. None may create an A-D1, A-N1 or A-P1 row, and none
-- may change a count.
--
--   TV   one `message_received` on 2026-12-01 with `source = 'verification'`,
--        team_id T_VERIFY_ANALYTICS and no user_key: the shape of the row
--        `npm run verify:analytics` sends. Counted, it turns one operator
--        ingestion check into a phantom active team (2026-12-01 teams 2 -> 3,
--        messages per team 3.00 -> 2.33, A-W1 teams 2 -> 3 and average
--        2.00 -> 3.00, A-N1 new teams 2 -> 3, A-P1 teams_without_key 0 -> 1),
--        so the R1-R8 assertions below pin every one of those counts.
--
-- Expected values:
--
--   A-D1  12-01 2 teams 6 messages 3.00 | 12-02 1 1 1.00 | 12-05 1 1 1.00
--         12-06 1 1 1.00 | 12-09 1 1 1.00.  Five rows, none for 12-03, 12-04,
--         12-07 or 12-08.
--   A-W1  12-01 2/2 2.00 | 12-02 3/3 1.50 | 12-03 3/3 1.00 | 12-04 3/3 0.75
--         12-05 4/4 0.80 | 12-06 4/5 0.83 | 12-07 4/5 0.71 | 12-08 2/3 0.43
--         12-09 2/3 0.43 (teams/team_days/average).  Nine calendar rows.
--   A-N1  12-01 2/2 100.0 | 12-02 1/1 100.0 | 12-05 1/1 100.0 | 12-06 0/1 0.0
--         12-09 0/1 0.0, with first_observed_day 2026-12-01.
--   A-P1  12-01 2 keyed of 2 teams, 4 people, 2.00 | 12-02, 12-05, 12-06,
--         12-09 one keyed team, 1 person, 1.00.
--
-- Controls, one per metric, each a copy of the statement with one edit:
--
--   C1 A-D1 dedupe broken: COUNT(team_id) instead of COUNT(DISTINCT team_id)
--      leaves 12-01 at 6 teams, not 2.
--   C2 A-D1 day boundary moved to UTC-5: the 00:00:05Z message moves to 12-05,
--      so 12-06 prints no row and 12-05 holds 2 messages.
--   C3 A-W1 window widened to 8 days: T03 returns, so 12-08 prints 4 teams.
--   C4 A-N1 first-seen taken from the trailing 7 days instead of the full
--      history: T02 reads as new again, so 12-09 prints 1 new team.
--   C5 A-P1 dedupe broken: COUNT(user_key) instead of COUNT(DISTINCT user_key)
--      raises 12-01 to 6 people and 3.00 people per team.
--
-- The statements are copied verbatim from adoption-queries.sql; if one changes,
-- change both. A mismatch shows up as a wrong printed value, not as a crash.

DROP TABLE IF EXISTS events;

CREATE TABLE events (
    event_name TEXT,
    distinct_id TEXT,
    request_id TEXT,
    team_id TEXT,
    user_key TEXT,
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

INSERT INTO events (event_name, distinct_id, team_id, user_key, source, outcome, ts) VALUES
-- T01: five messages in one UTC day from three people.
('message_received', 'T01:u1', 'T01', 'u1', 'message', NULL, '2026-12-01T09:00:00Z'),
('message_received', 'T01:u1', 'T01', 'u1', 'message', NULL, '2026-12-01T09:05:00Z'),
('message_received', 'T01:u1', 'T01', 'u1', 'message', NULL, '2026-12-01T09:10:00Z'),
('message_received', 'T01:u2', 'T01', 'u2', 'message', NULL, '2026-12-01T09:15:00Z'),
('message_received', 'T01:u3', 'T01', 'u3', 'message', NULL, '2026-12-01T09:20:00Z'),
-- T03: one message, then a reply on the zero-traffic day that must not count.
('message_received', 'T03:u5', 'T03', 'u5', 'message', NULL, '2026-12-01T10:00:00Z'),
('reply_posted', 'T03:u5', 'T03', 'u5', 'message', 'ok', '2026-12-03T09:00:00Z'),
-- T02: six-day gap, then a return.
('message_received', 'T02:u4', 'T02', 'u4', 'message', NULL, '2026-12-02T09:00:00Z'),
('message_received', 'T02:u4', 'T02', 'u4', 'message', NULL, '2026-12-09T09:00:00Z'),
-- T04: two messages that straddle UTC midnight.
('message_received', 'T04:u6', 'T04', 'u6', 'message', NULL, '2026-12-05T23:59:50Z'),
('message_received', 'T04:u7', 'T04', 'u7', 'message', NULL, '2026-12-06T00:00:05Z'),
-- Excluded rows: configured test traffic, and a message with no team_id.
('message_received', 'TTEST', 'TTEST', 'test-user', 'message', NULL, '2026-12-06T12:00:00Z'),
('message_received', 'unknown-slack-identity', NULL, 'u9', 'message', NULL, '2026-12-07T09:00:00Z'),
-- TV: the operator's ingestion check, one `source = 'verification'` row with a
-- real-looking team_id and no user_key. No adoption statement may count it.
('message_received', 'T_VERIFY_ANALYTICS', 'T_VERIFY_ANALYTICS', NULL, 'verification', NULL, '2026-12-01T11:00:00Z');

-- A-D1, unchanged from adoption-queries.sql.
DROP TABLE IF EXISTS ad1_rows;

CREATE TEMP TABLE ad1_rows AS
WITH test_traffic AS (
    SELECT 'TTEST' AS team_id, 'test-user' AS user_key
),
eligible AS (
    SELECT substr(e.ts, 1, 10) AS day, e.team_id
    FROM events e
    WHERE e.event_name = 'message_received'
      AND e.source = 'message'
      AND e.team_id IS NOT NULL
      AND NOT EXISTS (
          SELECT 1 FROM test_traffic t
          WHERE t.team_id = e.team_id OR t.user_key = e.user_key
      )
),
daily AS (
    SELECT day, COUNT(DISTINCT team_id) AS active_teams, COUNT(*) AS message_events
    FROM eligible
    GROUP BY day
)
SELECT
    d.day,
    d.active_teams,
    d.message_events,
    CASE WHEN d.active_teams = 0 THEN NULL
         ELSE round(1.0 * d.message_events / d.active_teams, 2) END AS messages_per_active_team
FROM daily d
UNION ALL
SELECT '(no data)', 0, 0, NULL
WHERE NOT EXISTS (SELECT 1 FROM daily)
ORDER BY 1;

-- Control C1: the same statement with COUNT(team_id) instead of DISTINCT.
DROP TABLE IF EXISTS ad1_nodistinct_rows;

CREATE TEMP TABLE ad1_nodistinct_rows AS
WITH test_traffic AS (
    SELECT 'TTEST' AS team_id, 'test-user' AS user_key
),
eligible AS (
    SELECT substr(e.ts, 1, 10) AS day, e.team_id
    FROM events e
    WHERE e.event_name = 'message_received'
      AND e.source = 'message'
      AND e.team_id IS NOT NULL
      AND NOT EXISTS (
          SELECT 1 FROM test_traffic t
          WHERE t.team_id = e.team_id OR t.user_key = e.user_key
      )
),
daily AS (
    SELECT day, COUNT(team_id) AS active_teams, COUNT(*) AS message_events
    FROM eligible
    GROUP BY day
)
SELECT
    d.day,
    d.active_teams,
    d.message_events,
    CASE WHEN d.active_teams = 0 THEN NULL
         ELSE round(1.0 * d.message_events / d.active_teams, 2) END AS messages_per_active_team
FROM daily d;

-- Control C2: the same statement with the day taken at UTC-5, not UTC.
DROP TABLE IF EXISTS ad1_local_rows;

CREATE TEMP TABLE ad1_local_rows AS
WITH test_traffic AS (
    SELECT 'TTEST' AS team_id, 'test-user' AS user_key
),
eligible AS (
    SELECT substr(datetime(e.ts, '-5 hours'), 1, 10) AS day, e.team_id
    FROM events e
    WHERE e.event_name = 'message_received'
      AND e.source = 'message'
      AND e.team_id IS NOT NULL
      AND NOT EXISTS (
          SELECT 1 FROM test_traffic t
          WHERE t.team_id = e.team_id OR t.user_key = e.user_key
      )
),
daily AS (
    SELECT day, COUNT(DISTINCT team_id) AS active_teams, COUNT(*) AS message_events
    FROM eligible
    GROUP BY day
)
SELECT
    d.day,
    d.active_teams,
    d.message_events,
    CASE WHEN d.active_teams = 0 THEN NULL
         ELSE round(1.0 * d.message_events / d.active_teams, 2) END AS messages_per_active_team
FROM daily d;

-- A-W1, unchanged from adoption-queries.sql.
DROP TABLE IF EXISTS aw1_rows;

CREATE TEMP TABLE aw1_rows AS
WITH RECURSIVE
test_traffic AS (
    SELECT 'TTEST' AS team_id, 'test-user' AS user_key
),
team_days AS (
    SELECT DISTINCT substr(e.ts, 1, 10) AS day, e.team_id
    FROM events e
    WHERE e.event_name = 'message_received'
      AND e.source = 'message'
      AND e.team_id IS NOT NULL
      AND NOT EXISTS (
          SELECT 1 FROM test_traffic t
          WHERE t.team_id = e.team_id OR t.user_key = e.user_key
      )
),
span AS (
    SELECT MIN(day) AS first_day, MAX(day) AS last_day
    FROM team_days
),
calendar(day) AS (
    SELECT first_day FROM span WHERE first_day IS NOT NULL
    UNION ALL
    SELECT date(c.day, '+1 day') FROM calendar c, span s WHERE c.day < s.last_day
),
windows AS (
    SELECT
        c.day AS day,
        CASE WHEN date(c.day, '-6 day') < s.first_day THEN s.first_day
             ELSE date(c.day, '-6 day') END AS window_start
    FROM calendar c
    CROSS JOIN span s
),
sized AS (
    SELECT
        w.day,
        w.window_start,
        CAST(julianday(w.day) - julianday(w.window_start) AS INTEGER) + 1 AS window_days
    FROM windows w
),
joined AS (
    SELECT s.day, s.window_start, s.window_days, td.team_id, td.day AS team_day
    FROM sized s
    LEFT JOIN team_days td
           ON td.day <= s.day
          AND td.day >= s.window_start
)
SELECT
    j.day,
    j.window_start,
    MAX(j.window_days) AS window_days,
    COUNT(DISTINCT j.team_id) AS active_teams,
    COUNT(DISTINCT j.team_id || '|' || j.team_day) AS team_days,
    CASE WHEN MAX(j.window_days) IS NULL OR MAX(j.window_days) = 0 THEN NULL
         ELSE round(
             1.0 * COUNT(DISTINCT j.team_id || '|' || j.team_day) / MAX(j.window_days),
             2
         ) END AS avg_active_teams_per_day
FROM joined j
GROUP BY j.day, j.window_start
UNION ALL
SELECT '(no data)', NULL, 0, 0, 0, NULL
WHERE NOT EXISTS (SELECT 1 FROM sized)
ORDER BY 1;

-- Control C3: the same statement with the window widened to 8 days.
DROP TABLE IF EXISTS aw1_wider_rows;

CREATE TEMP TABLE aw1_wider_rows AS
WITH RECURSIVE
test_traffic AS (
    SELECT 'TTEST' AS team_id, 'test-user' AS user_key
),
team_days AS (
    SELECT DISTINCT substr(e.ts, 1, 10) AS day, e.team_id
    FROM events e
    WHERE e.event_name = 'message_received'
      AND e.source = 'message'
      AND e.team_id IS NOT NULL
      AND NOT EXISTS (
          SELECT 1 FROM test_traffic t
          WHERE t.team_id = e.team_id OR t.user_key = e.user_key
      )
),
span AS (
    SELECT MIN(day) AS first_day, MAX(day) AS last_day
    FROM team_days
),
calendar(day) AS (
    SELECT first_day FROM span WHERE first_day IS NOT NULL
    UNION ALL
    SELECT date(c.day, '+1 day') FROM calendar c, span s WHERE c.day < s.last_day
),
windows AS (
    SELECT
        c.day AS day,
        CASE WHEN date(c.day, '-7 day') < s.first_day THEN s.first_day
             ELSE date(c.day, '-7 day') END AS window_start
    FROM calendar c
    CROSS JOIN span s
),
sized AS (
    SELECT
        w.day,
        w.window_start,
        CAST(julianday(w.day) - julianday(w.window_start) AS INTEGER) + 1 AS window_days
    FROM windows w
),
joined AS (
    SELECT s.day, s.window_start, s.window_days, td.team_id, td.day AS team_day
    FROM sized s
    LEFT JOIN team_days td
           ON td.day <= s.day
          AND td.day >= s.window_start
)
SELECT
    j.day,
    j.window_start,
    MAX(j.window_days) AS window_days,
    COUNT(DISTINCT j.team_id) AS active_teams,
    COUNT(DISTINCT j.team_id || '|' || j.team_day) AS team_days,
    CASE WHEN MAX(j.window_days) IS NULL OR MAX(j.window_days) = 0 THEN NULL
         ELSE round(
             1.0 * COUNT(DISTINCT j.team_id || '|' || j.team_day) / MAX(j.window_days),
             2
         ) END AS avg_active_teams_per_day
FROM joined j
GROUP BY j.day, j.window_start;

-- A-N1, unchanged from adoption-queries.sql.
DROP TABLE IF EXISTS an1_rows;

CREATE TEMP TABLE an1_rows AS
WITH test_traffic AS (
    SELECT 'TTEST' AS team_id, 'test-user' AS user_key
),
eligible AS (
    SELECT substr(e.ts, 1, 10) AS day, e.team_id
    FROM events e
    WHERE e.event_name = 'message_received'
      AND e.source = 'message'
      AND e.team_id IS NOT NULL
      AND NOT EXISTS (
          SELECT 1 FROM test_traffic t
          WHERE t.team_id = e.team_id OR t.user_key = e.user_key
      )
),
first_seen AS (
    SELECT team_id, MIN(day) AS first_day
    FROM eligible
    GROUP BY team_id
),
daily AS (
    SELECT
        e.day,
        COUNT(DISTINCT e.team_id) AS active_teams,
        COUNT(DISTINCT CASE WHEN f.first_day = e.day THEN e.team_id END) AS new_teams
    FROM eligible e
    JOIN first_seen f ON f.team_id = e.team_id
    GROUP BY e.day
)
SELECT
    d.day,
    d.new_teams,
    d.active_teams,
    CASE WHEN d.active_teams = 0 THEN NULL
         ELSE round(100.0 * d.new_teams / d.active_teams, 1) END AS new_share_pct,
    (SELECT MIN(first_day) FROM first_seen) AS first_observed_day
FROM daily d
UNION ALL
SELECT '(no data)', 0, 0, NULL, NULL
WHERE NOT EXISTS (SELECT 1 FROM daily)
ORDER BY 1;

-- Control C4: the same statement with first-seen taken from the trailing 7
-- days of the store instead of the full history.
DROP TABLE IF EXISTS an1_windowed_rows;

CREATE TEMP TABLE an1_windowed_rows AS
WITH test_traffic AS (
    SELECT 'TTEST' AS team_id, 'test-user' AS user_key
),
eligible AS (
    SELECT substr(e.ts, 1, 10) AS day, e.team_id
    FROM events e
    WHERE e.event_name = 'message_received'
      AND e.source = 'message'
      AND e.team_id IS NOT NULL
      AND NOT EXISTS (
          SELECT 1 FROM test_traffic t
          WHERE t.team_id = e.team_id OR t.user_key = e.user_key
      )
),
first_seen AS (
    SELECT e.team_id, MIN(e.day) AS first_day
    FROM eligible e
    WHERE e.day >= date((SELECT MAX(w.day) FROM eligible w), '-6 day')
    GROUP BY e.team_id
),
daily AS (
    SELECT
        e.day,
        COUNT(DISTINCT e.team_id) AS active_teams,
        COUNT(DISTINCT CASE WHEN f.first_day = e.day THEN e.team_id END) AS new_teams
    FROM eligible e
    JOIN first_seen f ON f.team_id = e.team_id
    GROUP BY e.day
)
SELECT
    d.day,
    d.new_teams,
    d.active_teams,
    CASE WHEN d.active_teams = 0 THEN NULL
         ELSE round(100.0 * d.new_teams / d.active_teams, 1) END AS new_share_pct,
    (SELECT MIN(first_day) FROM first_seen) AS first_observed_day
FROM daily d;

-- A-P1, unchanged from adoption-queries.sql.
DROP TABLE IF EXISTS ap1_rows;

CREATE TEMP TABLE ap1_rows AS
WITH test_traffic AS (
    SELECT 'TTEST' AS team_id, 'test-user' AS user_key
),
eligible AS (
    SELECT substr(e.ts, 1, 10) AS day, e.team_id, e.user_key
    FROM events e
    WHERE e.event_name = 'message_received'
      AND e.source = 'message'
      AND e.team_id IS NOT NULL
      AND NOT EXISTS (
          SELECT 1 FROM test_traffic t
          WHERE t.team_id = e.team_id OR t.user_key = e.user_key
      )
),
team_days AS (
    SELECT day, team_id, COUNT(DISTINCT user_key) AS people
    FROM eligible
    GROUP BY day, team_id
),
grouped AS (
    SELECT
        day,
        COUNT(*) AS active_teams,
        SUM(CASE WHEN people > 0 THEN 1 ELSE 0 END) AS keyed_teams,
        SUM(people) AS keyed_people
    FROM team_days
    GROUP BY day
)
SELECT
    g.day,
    g.active_teams,
    g.keyed_teams,
    g.active_teams - g.keyed_teams AS teams_without_key,
    CASE WHEN g.keyed_teams = 0 THEN NULL ELSE g.keyed_people END AS people,
    CASE WHEN g.keyed_teams = 0 THEN NULL
         ELSE round(1.0 * g.keyed_people / g.keyed_teams, 2) END AS people_per_team,
    CASE WHEN g.keyed_teams = 0 THEN 'not computable (no user_key)'
         ELSE 'ok' END AS identity_state
FROM grouped g
UNION ALL
SELECT '(no data)', 0, 0, 0, NULL, NULL, 'no data'
WHERE NOT EXISTS (SELECT 1 FROM grouped)
ORDER BY 1;

-- Control C5: the same statement with COUNT(user_key) instead of DISTINCT.
DROP TABLE IF EXISTS ap1_nodistinct_rows;

CREATE TEMP TABLE ap1_nodistinct_rows AS
WITH test_traffic AS (
    SELECT 'TTEST' AS team_id, 'test-user' AS user_key
),
eligible AS (
    SELECT substr(e.ts, 1, 10) AS day, e.team_id, e.user_key
    FROM events e
    WHERE e.event_name = 'message_received'
      AND e.source = 'message'
      AND e.team_id IS NOT NULL
      AND NOT EXISTS (
          SELECT 1 FROM test_traffic t
          WHERE t.team_id = e.team_id OR t.user_key = e.user_key
      )
),
team_days AS (
    SELECT day, team_id, COUNT(user_key) AS people
    FROM eligible
    GROUP BY day, team_id
),
grouped AS (
    SELECT
        day,
        COUNT(*) AS active_teams,
        SUM(CASE WHEN people > 0 THEN 1 ELSE 0 END) AS keyed_teams,
        SUM(people) AS keyed_people
    FROM team_days
    GROUP BY day
)
SELECT
    g.day,
    g.active_teams,
    g.keyed_teams,
    g.active_teams - g.keyed_teams AS teams_without_key,
    CASE WHEN g.keyed_teams = 0 THEN NULL ELSE g.keyed_people END AS people,
    CASE WHEN g.keyed_teams = 0 THEN NULL
         ELSE round(1.0 * g.keyed_people / g.keyed_teams, 2) END AS people_per_team,
    CASE WHEN g.keyed_teams = 0 THEN 'not computable (no user_key)'
         ELSE 'ok' END AS identity_state
FROM grouped g;

-- A salt-less store: the same rows with no user_key at all. A-P1 must read as
-- uncomputable, never as zero people, so this block runs last.
UPDATE events SET user_key = NULL;

DROP TABLE IF EXISTS ap1_nokey_rows;

CREATE TEMP TABLE ap1_nokey_rows AS
WITH test_traffic AS (
    SELECT 'TTEST' AS team_id, 'test-user' AS user_key
),
eligible AS (
    SELECT substr(e.ts, 1, 10) AS day, e.team_id, e.user_key
    FROM events e
    WHERE e.event_name = 'message_received'
      AND e.source = 'message'
      AND e.team_id IS NOT NULL
      AND NOT EXISTS (
          SELECT 1 FROM test_traffic t
          WHERE t.team_id = e.team_id OR t.user_key = e.user_key
      )
),
team_days AS (
    SELECT day, team_id, COUNT(DISTINCT user_key) AS people
    FROM eligible
    GROUP BY day, team_id
),
grouped AS (
    SELECT
        day,
        COUNT(*) AS active_teams,
        SUM(CASE WHEN people > 0 THEN 1 ELSE 0 END) AS keyed_teams,
        SUM(people) AS keyed_people
    FROM team_days
    GROUP BY day
)
SELECT
    g.day,
    g.active_teams,
    g.keyed_teams,
    g.active_teams - g.keyed_teams AS teams_without_key,
    CASE WHEN g.keyed_teams = 0 THEN NULL ELSE g.keyed_people END AS people,
    CASE WHEN g.keyed_teams = 0 THEN NULL
         ELSE round(1.0 * g.keyed_people / g.keyed_teams, 2) END AS people_per_team,
    CASE WHEN g.keyed_teams = 0 THEN 'not computable (no user_key)'
         ELSE 'ok' END AS identity_state
FROM grouped g;

-- Assertions.
DROP TABLE IF EXISTS checks;

CREATE TEMP TABLE checks (
    metric TEXT,
    actual TEXT,
    expected TEXT
);

-- Fixture shape controls. The counts include the one `source = 'verification'`
-- row, which is present in the store but must not reach any adoption count.
INSERT INTO checks
SELECT 'control eligible message rows', CAST(COUNT(*) AS TEXT), '11'
FROM events
WHERE event_name = 'message_received' AND team_id IS NOT NULL AND team_id <> 'TTEST';

INSERT INTO checks
SELECT 'control distinct teams', CAST(COUNT(DISTINCT team_id) AS TEXT), '5'
FROM events WHERE event_name = 'message_received' AND team_id IS NOT NULL AND team_id <> 'TTEST';

-- A-D1: one assertion per printed row, on the full value shape.
DROP TABLE IF EXISTS expected_ad1;

CREATE TEMP TABLE expected_ad1 (day TEXT, teams INTEGER, messages INTEGER, rate TEXT);

INSERT INTO expected_ad1 VALUES
('2026-12-01', 2, 6, '3.00'),
('2026-12-02', 1, 1, '1.00'),
('2026-12-05', 1, 1, '1.00'),
('2026-12-06', 1, 1, '1.00'),
('2026-12-09', 1, 1, '1.00');

INSERT INTO checks
SELECT
    'A-D1 row ' || e.day,
    COALESCE(
        a.day || '|' || a.active_teams || '|' || a.message_events || '|' ||
        CASE WHEN a.messages_per_active_team IS NULL THEN 'NULL'
             ELSE printf('%.2f', a.messages_per_active_team) END,
        '(no row)'
    ),
    e.day || '|' || e.teams || '|' || e.messages || '|' || e.rate
FROM expected_ad1 e
LEFT JOIN ad1_rows a ON a.day = e.day;

INSERT INTO checks
SELECT 'A-D1 row count', CAST(COUNT(*) AS TEXT), '5' FROM ad1_rows;

INSERT INTO checks
SELECT 'A-D1 no row on the zero-traffic day 2026-12-03', CAST(COUNT(*) AS TEXT), '0'
FROM ad1_rows WHERE day = '2026-12-03';

INSERT INTO checks
SELECT 'A-D1 no row on the no-team day 2026-12-07', CAST(COUNT(*) AS TEXT), '0'
FROM ad1_rows WHERE day = '2026-12-07';

INSERT INTO checks
SELECT 'A-D1 no printed zero-team row', CAST(COUNT(*) AS TEXT), '0'
FROM ad1_rows WHERE active_teams = 0;

-- Control C1: a broken dedupe changes 2026-12-01 from 2 teams to 6.
INSERT INTO checks
SELECT
    'C1 A-D1 dedupe broken: 2026-12-01 teams 2 -> 6',
    COALESCE((SELECT CAST(active_teams AS TEXT) FROM ad1_nodistinct_rows WHERE day = '2026-12-01'), '(no row)')
        || '|' || COALESCE((SELECT printf('%.2f', messages_per_active_team) FROM ad1_nodistinct_rows WHERE day = '2026-12-01'), 'NULL'),
    '6|1.00';

INSERT INTO checks
SELECT
    'C1 A-D1 dedupe broken changes a printed row',
    CASE WHEN (SELECT active_teams FROM ad1_rows WHERE day = '2026-12-01')
            <> (SELECT active_teams FROM ad1_nodistinct_rows WHERE day = '2026-12-01')
         THEN 'changed' ELSE 'unchanged' END,
    'changed';

-- Control C2: a UTC-5 day boundary moves the 00:00:05Z message to 2026-12-05.
INSERT INTO checks
SELECT
    'C2 A-D1 local day drops 2026-12-06 and doubles 2026-12-05',
    (SELECT COUNT(*) FROM ad1_local_rows WHERE day = '2026-12-06') || '|' ||
    COALESCE((SELECT CAST(message_events AS TEXT) FROM ad1_local_rows WHERE day = '2026-12-05'), '(none)'),
    '0|2';

INSERT INTO checks
SELECT
    'C2 A-D1 local day changes a printed value',
    CASE WHEN (SELECT message_events FROM ad1_rows WHERE day = '2026-12-05')
            <> (SELECT message_events FROM ad1_local_rows WHERE day = '2026-12-05')
         THEN 'changed' ELSE 'unchanged' END,
    'changed';

-- A-W1: one assertion per calendar day.
DROP TABLE IF EXISTS expected_aw1;

CREATE TEMP TABLE expected_aw1 (
    day TEXT, window_start TEXT, window_days INTEGER, teams INTEGER, team_days INTEGER, avg TEXT
);

INSERT INTO expected_aw1 VALUES
('2026-12-01', '2026-12-01', 1, 2, 2, '2.00'),
('2026-12-02', '2026-12-01', 2, 3, 3, '1.50'),
('2026-12-03', '2026-12-01', 3, 3, 3, '1.00'),
('2026-12-04', '2026-12-01', 4, 3, 3, '0.75'),
('2026-12-05', '2026-12-01', 5, 4, 4, '0.80'),
('2026-12-06', '2026-12-01', 6, 4, 5, '0.83'),
('2026-12-07', '2026-12-01', 7, 4, 5, '0.71'),
('2026-12-08', '2026-12-02', 7, 2, 3, '0.43'),
('2026-12-09', '2026-12-03', 7, 2, 3, '0.43');

INSERT INTO checks
SELECT
    'A-W1 row ' || e.day,
    COALESCE(
        a.day || '|' || a.window_start || '|' || a.window_days || '|' ||
        a.active_teams || '|' || a.team_days || '|' ||
        CASE WHEN a.avg_active_teams_per_day IS NULL THEN 'NULL'
             ELSE printf('%.2f', a.avg_active_teams_per_day) END,
        '(no row)'
    ),
    e.day || '|' || e.window_start || '|' || e.window_days || '|' ||
    e.teams || '|' || e.team_days || '|' || e.avg
FROM expected_aw1 e
LEFT JOIN aw1_rows a ON a.day = e.day;

INSERT INTO checks
SELECT 'A-W1 row count', CAST(COUNT(*) AS TEXT), '9' FROM aw1_rows;

INSERT INTO checks
SELECT 'A-W1 the zero-traffic day 2026-12-03 prints a non-zero window', CAST(COUNT(*) AS TEXT), '1'
FROM aw1_rows WHERE day = '2026-12-03' AND active_teams > 0;

-- Control C3: an 8-day window brings T03 back on 2026-12-08.
INSERT INTO checks
SELECT
    'C3 A-W1 window 7 -> 8 days: 2026-12-08 teams 2 -> 4',
    (SELECT CAST(active_teams AS TEXT) FROM aw1_rows WHERE day = '2026-12-08') || '|' ||
    (SELECT CAST(active_teams AS TEXT) FROM aw1_wider_rows WHERE day = '2026-12-08') || '|' ||
    (SELECT CAST(window_days AS TEXT) FROM aw1_wider_rows WHERE day = '2026-12-08'),
    '2|4|8';

-- A-N1: one assertion per printed day.
DROP TABLE IF EXISTS expected_an1;

CREATE TEMP TABLE expected_an1 (
    day TEXT, new_teams INTEGER, active_teams INTEGER, share TEXT, first_day TEXT
);

INSERT INTO expected_an1 VALUES
('2026-12-01', 2, 2, '100.0', '2026-12-01'),
('2026-12-02', 1, 1, '100.0', '2026-12-01'),
('2026-12-05', 1, 1, '100.0', '2026-12-01'),
('2026-12-06', 0, 1, '0.0',   '2026-12-01'),
('2026-12-09', 0, 1, '0.0',   '2026-12-01');

INSERT INTO checks
SELECT
    'A-N1 row ' || e.day,
    COALESCE(
        a.day || '|' || a.new_teams || '|' || a.active_teams || '|' ||
        CASE WHEN a.new_share_pct IS NULL THEN 'NULL'
             ELSE printf('%.1f', a.new_share_pct) END || '|' ||
        COALESCE(a.first_observed_day, 'NULL'),
        '(no row)'
    ),
    e.day || '|' || e.new_teams || '|' || e.active_teams || '|' || e.share || '|' || e.first_day
FROM expected_an1 e
LEFT JOIN an1_rows a ON a.day = e.day;

INSERT INTO checks
SELECT 'A-N1 row count', CAST(COUNT(*) AS TEXT), '5' FROM an1_rows;

INSERT INTO checks
SELECT 'A-N1 the returning team is not new again on 2026-12-09', CAST(COUNT(*) AS TEXT), '1'
FROM an1_rows WHERE day = '2026-12-09' AND new_teams = 0;

INSERT INTO checks
SELECT 'A-N1 no row on the zero-traffic day 2026-12-03', CAST(COUNT(*) AS TEXT), '0'
FROM an1_rows WHERE day = '2026-12-03';

-- Control C4: a window-scoped first-seen counts T02 as new again on 2026-12-09.
INSERT INTO checks
SELECT
    'C4 A-N1 first-seen from 7 days only: 2026-12-09 new teams 0 -> 1',
    (SELECT CAST(new_teams AS TEXT) FROM an1_rows WHERE day = '2026-12-09') || '|' ||
    (SELECT CAST(new_teams AS TEXT) FROM an1_windowed_rows WHERE day = '2026-12-09') || '|' ||
    COALESCE((SELECT printf('%.1f', new_share_pct) FROM an1_windowed_rows WHERE day = '2026-12-09'), 'NULL'),
    '0|1|100.0';

-- A-P1: one assertion per printed day.
DROP TABLE IF EXISTS expected_ap1;

CREATE TEMP TABLE expected_ap1 (
    day TEXT, active INTEGER, keyed INTEGER, without_key INTEGER, people TEXT, per_team TEXT
);

INSERT INTO expected_ap1 VALUES
('2026-12-01', 2, 2, 0, '4', '2.00'),
('2026-12-02', 1, 1, 0, '1', '1.00'),
('2026-12-05', 1, 1, 0, '1', '1.00'),
('2026-12-06', 1, 1, 0, '1', '1.00'),
('2026-12-09', 1, 1, 0, '1', '1.00');

INSERT INTO checks
SELECT
    'A-P1 row ' || e.day,
    COALESCE(
        a.day || '|' || a.active_teams || '|' || a.keyed_teams || '|' || a.teams_without_key || '|' ||
        COALESCE(CAST(a.people AS TEXT), 'NULL') || '|' ||
        CASE WHEN a.people_per_team IS NULL THEN 'NULL'
             ELSE printf('%.2f', a.people_per_team) END || '|' || a.identity_state,
        '(no row)'
    ),
    e.day || '|' || e.active || '|' || e.keyed || '|' || e.without_key || '|' ||
    e.people || '|' || e.per_team || '|ok'
FROM expected_ap1 e
LEFT JOIN ap1_rows a ON a.day = e.day;

INSERT INTO checks
SELECT 'A-P1 row count', CAST(COUNT(*) AS TEXT), '5' FROM ap1_rows;

-- Control C5: a broken dedupe raises 2026-12-01 from 2.00 to 3.00 per team.
INSERT INTO checks
SELECT
    'C5 A-P1 dedupe broken: 2026-12-01 people 4 -> 6, per team 2.00 -> 3.00',
    (SELECT CAST(people AS TEXT) FROM ap1_nodistinct_rows WHERE day = '2026-12-01') || '|' ||
    (SELECT printf('%.2f', people_per_team) FROM ap1_nodistinct_rows WHERE day = '2026-12-01'),
    '6|3.00';

-- The salt-less store: people and the rate are NULL, never zero.
INSERT INTO checks
SELECT
    'A-P1 no user_key: people and rate are NULL, not 0',
    CAST((SELECT COUNT(*) FROM ap1_nokey_rows WHERE people IS NULL AND people_per_team IS NULL) AS TEXT)
        || '|' || CAST((SELECT COUNT(*) FROM ap1_nokey_rows) AS TEXT)
        || '|' || (SELECT COUNT(*) FROM ap1_nokey_rows WHERE people = 0),
    '5|5|0';

INSERT INTO checks
SELECT
    'A-P1 no user_key: identity_state says not computable',
    COALESCE((SELECT GROUP_CONCAT(DISTINCT identity_state) FROM ap1_nokey_rows), '(none)'),
    'not computable (no user_key)';

INSERT INTO checks
SELECT
    'A-P1 no user_key: teams are still counted',
    CAST((SELECT SUM(active_teams) FROM ap1_nokey_rows) AS TEXT) || '|' ||
    CAST((SELECT SUM(teams_without_key) FROM ap1_nokey_rows) AS TEXT),
    '6|6';

-- Phantom team: `npm run verify:analytics` sends one `message_received` with
-- `source = 'verification'` and a real-looking team_id, so a statement that
-- filters only on `event_name` reads one operator run as a new active team.
-- Row TV is that row; every count below must hold its value without it.
INSERT INTO checks
SELECT
    'R1 A-D1 2026-12-01 active_teams ignores a source=verification row',
    CAST((SELECT active_teams FROM ad1_rows WHERE day = '2026-12-01') AS TEXT),
    '2';

INSERT INTO checks
SELECT
    'R2 A-D1 2026-12-01 messages_per_active_team ignores a source=verification row',
    COALESCE((SELECT printf('%.2f', messages_per_active_team) FROM ad1_rows WHERE day = '2026-12-01'), 'NULL'),
    '3.00';

INSERT INTO checks
SELECT
    'R3 A-W1 2026-12-01 active_teams ignores a source=verification row',
    CAST((SELECT active_teams FROM aw1_rows WHERE day = '2026-12-01') AS TEXT),
    '2';

INSERT INTO checks
SELECT
    'R4 A-W1 2026-12-01 avg_active_teams_per_day ignores a source=verification row',
    COALESCE((SELECT printf('%.2f', avg_active_teams_per_day) FROM aw1_rows WHERE day = '2026-12-01'), 'NULL'),
    '2.00';

INSERT INTO checks
SELECT
    'R5 A-N1 2026-12-01 new_teams ignores a source=verification row',
    CAST((SELECT new_teams FROM an1_rows WHERE day = '2026-12-01') AS TEXT),
    '2';

INSERT INTO checks
SELECT
    'R6 A-N1 2026-12-01 active_teams ignores a source=verification row',
    CAST((SELECT active_teams FROM an1_rows WHERE day = '2026-12-01') AS TEXT),
    '2';

INSERT INTO checks
SELECT
    'R7 A-P1 2026-12-01 active_teams ignores a source=verification row',
    CAST((SELECT active_teams FROM ap1_rows WHERE day = '2026-12-01') AS TEXT),
    '2';

INSERT INTO checks
SELECT
    'R8 A-P1 2026-12-01 teams_without_key ignores a source=verification row',
    CAST((SELECT teams_without_key FROM ap1_rows WHERE day = '2026-12-01') AS TEXT),
    '0';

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
