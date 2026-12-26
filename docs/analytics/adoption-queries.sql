-- Reference statements for the four adoption metrics in adoption-definition.md.
--
-- These are reference queries over a table named `events`, not the production
-- store. Every statement runs unchanged on SQLite (>= 3.25) and on Postgres, and
-- reads the same columns as kpi-queries.sql: event_name, distinct_id, team_id,
-- user_key, source, outcome, ts, and the rest of that shape. No statement reads
-- `request_id`, `channel_type`, `model`, `slack_ok`, `error_class`, or
-- `latency_ms`, because those fields arrive only in #31 and adoption does not
-- need an attempt key: the counting unit is a team-day.
--
-- Adoption reads one event and only one event: `message_received`, which #27
-- emits with `team_id`, `user_key`, and `source = message`. It does not read
-- `first_run` or `install_key`, which do not exist in #27.
--
-- `ts` is ISO-8601 UTC text, so `substr(ts, 1, 10)` is the UTC calendar day and
-- string order is time order. No event carries a separate `day` property, so
-- there is no fallback to declare.
--
-- Dedupe: every count is COUNT(DISTINCT ...). A team counts once per day
-- however many messages it sends, and a person counts once per team per day.
-- A team that disappears for six days and returns counts on both days, and once
-- per day in between only if it sent a message that day.
--
-- Zero traffic is not zero activity. A-D1, A-N1 and A-P1 print one row per day
-- that carries a `message_received`; a day with no message prints no row. A-W1
-- prints every calendar day in the store's traffic span, because a trailing
-- window that ends on an idle day still holds the earlier traffic. Every
-- statement prints exactly one `(no data)` row with NULL rates when its window
-- holds no event at all. No statement prints a zero count where the truth is
-- "unknown".
--
-- Test traffic: the app drops ids in ANALYTICS_TEST_CHANNEL_IDS and
-- ANALYTICS_TEST_USER_IDS before it sends, so this guard only matters for a
-- store that holds rows from before the lists were set. Replace the two
-- literals with the configured lists.
--
-- Dialect notes, one line per statement where it differs. ClickHouse needs a
-- different statement, not a different spelling.
--
-- Verify the statements with adoption-queries-check.sql, and prove them on the
-- capture wire with `npm run proof:adoption`.

-- A-D1 — Daily active teams.
--
-- Counting unit: distinct `team_id` per UTC day with at least one
-- `message_received`. Window: daily. Day: `substr(ts, 1, 10)` of the event, so
-- two messages from one team that straddle UTC midnight count on two days.
-- Rates: `messages_per_active_team` = the day's `message_received` rows divided
-- by its active teams, NULL when the day has no team. Dialect: Postgres may use
-- ts::date; ClickHouse uses toDate(ts).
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

-- A-W1 — Trailing 7-day active teams.
--
-- Counting unit: distinct `team_id` over the 7 UTC calendar days that end on
-- the reported day, inclusive of both ends. Window: 7 days, and shorter on the
-- store's first six days, where `window_days` says how much of the week the
-- store covers. Day: both ends are UTC calendar days from `substr(ts, 1, 10)`;
-- the window is calendar arithmetic, so a gap inside the week does not stretch
-- it. Rates: `team_days` is the count of distinct (team, day) pairs in the
-- window and `avg_active_teams_per_day` is `team_days / window_days`.
-- Dialect: Postgres replaces `date(x, '+1 day')` with `(x::date + 1)::text` and
-- `date(x, '-6 day')` with `(x::date - 6)::text`, and `julianday` with a date
-- subtraction; ClickHouse needs a time-bucketed window over toDate(ts).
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

-- A-N1 — New teams.
--
-- Counting unit: a distinct `team_id` whose earliest `message_received` in the
-- store falls on the reported UTC day. Window: daily, over the full event
-- history, not over the reported day or window. Day: `substr(ts, 1, 10)` of
-- that earliest event and of the reported day. Rates: `new_share_pct` =
-- new teams over A-D1's active teams for the day.
-- `first_observed_day` is the store's earliest traffic day: a team first seen
-- there is "new since observation began", not proven newly installed.
-- Dialect: Postgres may use ts::date; ClickHouse uses toDate(ts).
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

-- A-P1 — People per active team.
--
-- Counting unit: distinct `user_key` per `team_id` per UTC day. Numerator:
-- `people`, the sum of those per-team counts across the day's keyed team-days.
-- Denominator: `keyed_teams`, the team-days with at least one `user_key`.
-- Rates: `people_per_team` = `people / keyed_teams`. Day: `substr(ts, 1, 10)`.
--
-- Salt prerequisite: `user_key` exists only when ANALYTICS_USER_SALT is set. A
-- store with no `user_key` at all must read as uncomputable, never as zero
-- people in one team, so `people` and `people_per_team` are NULL and
-- `identity_state` says why. `teams_without_key` makes a partial gap visible
-- rather than silently lowering the mean.
-- Dialect: Postgres may use ts::date; ClickHouse uses toDate(ts).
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
