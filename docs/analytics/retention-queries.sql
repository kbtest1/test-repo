-- Reference query for R1 and R7, the retention metrics in
-- docs/analytics/retention-definition.md.
--
-- This is a reference query over a table named `events`, not the production
-- store. It reads these columns and no others: event_name, install_key, day,
-- outcome, ts. `ts` is ISO-8601 UTC text, so `substr(ts, 1, 10)` is the UTC
-- calendar day.
--
-- Counting unit: one install per distinct `install_key` on `first_run`, and one
-- return per install from any counted reply. Counts are DISTINCT, because an
-- install can post many replies on many days and each reply is one join row.
--
-- Install day: the `day` property of `first_run`, with `substr(ts, 1, 10)` as
-- the fallback when `day` is absent. `first_run` fires at startup, before any
-- Slack event, so it carries no team_id, no user_key, and no channel. It also
-- carries no `source`, so this query never filters `first_run` on source.
--
-- Return day: `substr(ts, 1, 10)` of the `reply_posted` row itself. The app
-- sends no per-reply day property: `first_reply_day` exists only on the one
-- reply that owns the install's first reply, so it cannot date a later return.
-- The capture timestamp is therefore the only day a return can be read from,
-- and it is the day the reply was *posted*, which can differ from the attempt
-- start day. activation-queries.sql reads `first_reply_day`, so the two
-- definitions can disagree on a reply that crosses UTC midnight; the
-- definition file states that limitation.
--
-- Counted reply: `reply_posted` with `outcome = 'ok'`. A fallback reply is not a
-- counted reply, and test traffic and Slack retries never reach the store
-- because `counts()` in handlers/messageHandler.js drops them before capture.
--
-- Windows: the offset in calendar days from the install day. `1-day` counts a
-- return exactly 1 day after install, `7-day` exactly 7 days after install. A
-- return on the install day itself (offset 0) is not D1, and a return on
-- offset 2 is not D1 and not D7. Both values are `YYYY-MM-DD` text, so
-- `julianday` converts them without a timezone. A reply dated before the
-- install day, which clock skew can produce, has a negative offset and is not a
-- return in either window.
--
-- Salt prerequisite: `install_key` exists only when ANALYTICS_USER_SALT is set.
-- An install row without it is not in the denominator; the query counts those
-- rows in `first_runs_without_install_key`, so a missing salt shows as `n/a`
-- with a visible gap instead of as zero installs.
--
-- Small samples: `installs < 30` is labelled `small sample` and `publishable_pct`
-- is NULL; `installs = 0` is labelled `n/a` and every percentage is NULL. The
-- arithmetic value stays in `retention_pct` for inspection only.
--
-- Finality: the query prints every install day the store holds and carries no
-- finality column. Drop the last install day for the `1-day` row (and the last
-- seven for `7-day`) until the window is complete, or the rate reads low only
-- because the next day has not finished.
--
-- Dialect: SQLite uses `julianday` as written, and `ts` is ISO-8601 text. On
-- Postgres the four text operations also need a text day, because a capture
-- instant is normally `timestamptz`: use
-- `to_char(ts AT TIME ZONE 'UTC', 'YYYY-MM-DD')` for each `substr(ts, 1, 10)`,
-- and replace `ts IS NOT NULL AND length(ts) >= 10` with `ts IS NOT NULL`.
-- Replace `CAST(julianday(a) - julianday(b) AS INTEGER)` with `(a::date - b::date)`
-- and `ROUND` with `round`, which behaves the same for numeric input. If `day`
-- and `first_reply_day` are `date` columns there, cast them with `::text` before
-- comparing them to the text day.
--
-- Verify it with retention-queries-check.sql.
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
