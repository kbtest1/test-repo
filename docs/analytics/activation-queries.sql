-- Reference query for A1, the activation metric in activation-definition.md.
--
-- This is a reference query over a table named `events`, not the production
-- store. It reads these columns and no others: event_name, install_key, day,
-- first_reply_day, outcome, source, ts. `ts` is ISO-8601 UTC text, so
-- `substr(ts, 1, 10)` is the UTC calendar day.
--
-- Counting unit: one install per distinct `install_key` on `first_run`, and one
-- first reply per install from `first_reply_day` on `reply_posted`.
--
-- Install day: the `day` property of `first_run`, with `substr(ts, 1, 10)` as
-- the fallback when `day` is absent. `first_run` fires at startup, before any
-- Slack event, so it carries no team_id, no user_key, and no channel. It also
-- carries no `source`, so this query never filters `first_run` on source.
--
-- Reply day: `first_reply_day`, which `markFirstReply` records once per install,
-- only for counted traffic with `outcome = ok`, and which holds the day the reply
-- attempt *started*. The `ts` of `reply_posted` is the send time, so it is never
-- read. A reply that started before UTC midnight and posted after it therefore
-- stays on its start day.
--
-- Elapsed days: the calendar-day distance between the install day and the first
-- reply day. A reply dated before the install day, which clock skew can produce,
-- is not activation. Both values are `YYYY-MM-DD` text, so `julianday` converts
-- them without a timezone.
--
-- Windows: `1-day` is the default and counts an elapsed distance of 0 or 1.
-- `7-day` is the variant and counts 0 to 7 inclusive.
--
-- Salt prerequisite: `install_key` exists only when ANALYTICS_USER_SALT is set.
-- An install row without it is not in the denominator; the query counts those
-- rows in `first_runs_without_install_key`, so a missing salt shows as `n/a`
-- with a visible gap instead of as zero installs.
--
-- Small samples: `installs < 30` is labelled `small sample` and `publishable_pct`
-- is NULL; `installs = 0` is labelled `n/a` and every percentage is NULL. The
-- arithmetic value stays in `activation_pct` for inspection only.
--
-- Dialect: SQLite uses `julianday` as written. On Postgres, replace
-- `CAST(julianday(a) - julianday(b) AS INTEGER)` with `(a::date - b::date)` and
-- `ROUND` with `round`, which behaves the same for numeric input.
--
-- Verify it with activation-queries-check.sql.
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
