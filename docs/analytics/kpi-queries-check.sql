-- Self-check for kpi-queries.sql.
--
-- Run: sqlite3 /tmp/kpi.db < docs/analytics/kpi-queries-check.sql
--
-- The file creates one synthetic UTC day, 2026-11-26, and runs the five
-- reference queries from kpi-queries.sql over it, unchanged. Every row must
-- print PASS. The fixture holds 21 raw rows over 6 attempts, 10 of which carry
-- a handled event, so deduplication by request_id changes the answer: M1 is 6,
-- not 10.
--
-- Expected values: M1 = 6, M2 = 2/6 = 33.3%, M3 p50 = 200 ms and p95 = 300 ms
-- with n = 3 in both the daily and the 7-day window, M4 = 2/6 = 33.3%,
-- M5 = 1/4 = 25.0%.
--
-- M3 has six assertion branches, one per window and percentile, and SQLite
-- rejects the wrapped `WITH q AS (<statement>)` form at that count with
-- "VIEWs and/or subqueries nested too deep". Its two blocks therefore
-- materialise the statement's rows in a temp table and assert against that.
--
-- The file then adds three attempts that cross UTC midnight: a message received
-- at 2026-11-29T23:59:50Z and answered at 2026-11-30T00:00:02Z, a message
-- received at 2026-11-29T23:59:55Z and failed at 2026-11-30T00:00:05Z, and a
-- /ask-ai command invoked at 2026-11-29T23:59:50Z and failed at
-- 2026-11-30T00:00:05Z. Every statement must count all three on their start day,
-- 2026-11-29, and add no row for 2026-11-30. Those rows are deleted at the end,
-- so the values listed above stay as they are.

DROP TABLE IF EXISTS events;

CREATE TABLE events (
    event_name TEXT,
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

-- One synthetic day. Six attempts on team T01: A1 and A2 answer and post, A3
-- answers but Slack rejects the post, A4 returns the fallback sentence, A5
-- fails in the model call, and A6 fails in the thread read.
INSERT INTO events (event_name, request_id, team_id, user_key, source, outcome, failed_step, error_class, latency_ms, duration_ms, slack_ok, thread_reply, channel_type, model, message_length_bucket, response_length_bucket, context_message_count, ts) VALUES
('message_received', '10000000-0000-4000-8000-000000000001', 'T01', 'k1', 'message', NULL, NULL, NULL, NULL, NULL, NULL, 'false', 'channel', NULL, 'short', NULL, NULL, '2026-11-26T09:00:00Z'),
('thread_context_loaded', '10000000-0000-4000-8000-000000000001', 'T01', 'k1', 'message', NULL, NULL, NULL, NULL, NULL, NULL, 'false', 'channel', NULL, NULL, NULL, 2, '2026-11-26T09:00:01Z'),
('model_completion_finished', '10000000-0000-4000-8000-000000000001', 'T01', 'k1', 'message', 'ok', NULL, NULL, 150, 150, NULL, 'false', 'channel', 'gpt-4o-mini', NULL, 'short', NULL, '2026-11-26T09:00:02Z'),
('reply_posted', '10000000-0000-4000-8000-000000000001', 'T01', 'k1', 'message', 'ok', NULL, NULL, 160, NULL, 'true', 'false', 'channel', NULL, NULL, NULL, NULL, '2026-11-26T09:00:03Z'),
('message_received', '10000000-0000-4000-8000-000000000002', 'T01', 'k2', 'message', NULL, NULL, NULL, NULL, NULL, NULL, 'true', 'dm', NULL, 'medium', NULL, NULL, '2026-11-26T09:05:00Z'),
('thread_context_loaded', '10000000-0000-4000-8000-000000000002', 'T01', 'k2', 'message', NULL, NULL, NULL, NULL, NULL, NULL, 'true', 'dm', NULL, NULL, NULL, 3, '2026-11-26T09:05:01Z'),
('model_completion_finished', '10000000-0000-4000-8000-000000000002', 'T01', 'k2', 'message', 'ok', NULL, NULL, 200, 200, NULL, 'true', 'dm', 'gpt-4o-mini', NULL, 'medium', NULL, '2026-11-26T09:05:02Z'),
('reply_posted', '10000000-0000-4000-8000-000000000002', 'T01', 'k2', 'message', 'ok', NULL, NULL, 210, NULL, 'true', 'true', 'dm', NULL, NULL, NULL, NULL, '2026-11-26T09:05:03Z'),
('message_received', '10000000-0000-4000-8000-000000000003', 'T01', 'k1', 'message', NULL, NULL, NULL, NULL, NULL, NULL, 'false', 'group', NULL, 'short', NULL, NULL, '2026-11-26T09:10:00Z'),
('thread_context_loaded', '10000000-0000-4000-8000-000000000003', 'T01', 'k1', 'message', NULL, NULL, NULL, NULL, NULL, NULL, 'false', 'group', NULL, NULL, NULL, 4, '2026-11-26T09:10:01Z'),
('model_completion_finished', '10000000-0000-4000-8000-000000000003', 'T01', 'k1', 'message', 'ok', NULL, NULL, 300, 300, NULL, 'false', 'group', 'gpt-4o-mini', NULL, 'short', NULL, '2026-11-26T09:10:02Z'),
('reply_posted', '10000000-0000-4000-8000-000000000003', 'T01', 'k1', 'message', 'ok', NULL, NULL, 320, NULL, 'false', 'false', 'group', NULL, NULL, NULL, NULL, '2026-11-26T09:10:03Z'),
('message_received', '10000000-0000-4000-8000-000000000004', 'T01', 'k3', 'message', NULL, NULL, NULL, NULL, NULL, NULL, 'true', 'channel', NULL, 'long', NULL, NULL, '2026-11-26T09:15:00Z'),
('thread_context_loaded', '10000000-0000-4000-8000-000000000004', 'T01', 'k3', 'message', NULL, NULL, NULL, NULL, NULL, NULL, 'true', 'channel', NULL, NULL, NULL, 2, '2026-11-26T09:15:01Z'),
('model_completion_finished', '10000000-0000-4000-8000-000000000004', 'T01', 'k3', 'message', 'fallback', NULL, NULL, 250, 250, NULL, 'true', 'channel', 'gpt-4o-mini', NULL, 'short', NULL, '2026-11-26T09:15:02Z'),
('reply_posted', '10000000-0000-4000-8000-000000000004', 'T01', 'k3', 'message', 'fallback', NULL, NULL, 260, NULL, 'true', 'true', 'channel', NULL, NULL, NULL, NULL, '2026-11-26T09:15:03Z'),
('message_received', '10000000-0000-4000-8000-000000000005', 'T01', 'k2', 'message', NULL, NULL, NULL, NULL, NULL, NULL, 'false', 'dm', NULL, 'short', NULL, NULL, '2026-11-26T09:20:00Z'),
('thread_context_loaded', '10000000-0000-4000-8000-000000000005', 'T01', 'k2', 'message', NULL, NULL, NULL, NULL, NULL, NULL, 'false', 'dm', NULL, NULL, NULL, 2, '2026-11-26T09:20:01Z'),
('handler_failed', '10000000-0000-4000-8000-000000000005', 'T01', 'k2', 'message', NULL, 'model_completion_finished', 'timeout', 30000, 30000, 'false', 'false', 'dm', NULL, NULL, NULL, NULL, '2026-11-26T09:20:02Z'),
('message_received', '10000000-0000-4000-8000-000000000006', 'T01', 'k3', 'message', NULL, NULL, NULL, NULL, NULL, NULL, 'true', 'group', NULL, 'medium', NULL, NULL, '2026-11-26T09:25:00Z'),
('handler_failed', '10000000-0000-4000-8000-000000000006', 'T01', 'k3', 'message', NULL, 'thread_context_loaded', 'network_error', 900, 900, 'false', 'true', 'group', NULL, NULL, NULL, NULL, '2026-11-26T09:25:01Z');

-- Negative control: raw rows, handled rows, and distinct attempts differ, so a
-- query that forgets to deduplicate on request_id cannot match M1 below.
SELECT 'control raw rows' AS metric, COUNT(*) AS value,
       CASE WHEN COUNT(*) = 21 THEN 'PASS' ELSE 'FAIL' END AS result
FROM events;

SELECT 'control handled rows' AS metric, COUNT(*) AS value,
       CASE WHEN COUNT(*) = 10 THEN 'PASS' ELSE 'FAIL' END AS result
FROM events
WHERE source = 'message'
  AND event_name IN ('model_completion_finished', 'reply_posted', 'handler_failed');

SELECT 'control distinct attempts' AS metric, COUNT(DISTINCT request_id) AS value,
       CASE WHEN COUNT(DISTINCT request_id) = 6 THEN 'PASS' ELSE 'FAIL' END AS result
FROM events
WHERE source = 'message'
  AND event_name IN ('model_completion_finished', 'reply_posted', 'handler_failed');

-- M1 — Messages handled per day. Expected 6, not the 10 handled rows.
SELECT 'M1' AS metric, COALESCE(MAX(q.messages_handled), -1) AS value,
       CASE WHEN COALESCE(MAX(q.messages_handled), -1) = 6 THEN 'PASS' ELSE 'FAIL' END AS result
FROM (
    WITH test_traffic AS (
        SELECT 'TTEST' AS team_id, 'test-user' AS user_key
    ),
    eligible AS (
        SELECT substr(e.ts, 1, 10) AS day, e.*
        FROM events e
        WHERE NOT EXISTS (
            SELECT 1 FROM test_traffic t
            WHERE t.team_id = e.team_id OR t.user_key = e.user_key
        )
    ),
    started AS (
        SELECT request_id, MIN(substr(ts, 1, 10)) AS start_day
        FROM eligible
        WHERE event_name IN ('message_received', 'ask_ai_command_invoked')
        GROUP BY request_id
    ),
    handled AS (
        SELECT
            e.request_id,
            COALESCE(MIN(s.start_day), MIN(e.day)) AS day,
            MAX(e.channel_type) AS channel_type,
            MAX(e.thread_reply) AS thread_reply
        FROM eligible e
        LEFT JOIN started s ON s.request_id = e.request_id
        WHERE e.source = 'message'
          AND e.event_name IN ('model_completion_finished', 'reply_posted', 'handler_failed')
        GROUP BY e.request_id
    )
    SELECT h.day, 'total' AS split, 'all' AS cohort_value, COUNT(*) AS messages_handled
    FROM handled h
    GROUP BY h.day
    UNION ALL
    SELECT h.day, 'by_channel_type', COALESCE(h.channel_type, 'unknown'), COUNT(*)
    FROM handled h
    GROUP BY h.day, COALESCE(h.channel_type, 'unknown')
    UNION ALL
    SELECT h.day, 'by_thread_reply', COALESCE(h.thread_reply, 'unknown'), COUNT(*)
    FROM handled h
    GROUP BY h.day, COALESCE(h.thread_reply, 'unknown')
    UNION ALL
    SELECT '(no data)', 'total', 'all', 0
    WHERE NOT EXISTS (SELECT 1 FROM handled)
    ORDER BY 1, 2, 3
) q
WHERE q.split = 'total';

-- M2 — Reply success rate. Expected 2 of 6 attempts: 33.3%.
SELECT 'M2' AS metric, COALESCE(MAX(q.rolling_rate_pct), -1) AS value,
       CASE WHEN COALESCE(MAX(q.rolling_rate_pct), -1) = 33.3 THEN 'PASS' ELSE 'FAIL' END AS result
FROM (
    WITH test_traffic AS (
        SELECT 'TTEST' AS team_id, 'test-user' AS user_key
    ),
    eligible AS (
        SELECT substr(e.ts, 1, 10) AS day, e.*
        FROM events e
        WHERE NOT EXISTS (
            SELECT 1 FROM test_traffic t
            WHERE t.team_id = e.team_id OR t.user_key = e.user_key
        )
    ),
    started AS (
        SELECT request_id, MIN(substr(ts, 1, 10)) AS start_day
        FROM eligible
        WHERE event_name IN ('message_received', 'ask_ai_command_invoked')
        GROUP BY request_id
    ),
    attempts AS (
        SELECT
            e.request_id,
            COALESCE(MIN(s.start_day), MIN(e.day)) AS day,
            MAX(e.team_id) AS team_id,
            MAX(e.channel_type) AS channel_type,
            MAX(e.thread_reply) AS thread_reply,
            MAX(e.model) AS model,
            MAX(CASE
                    WHEN e.event_name = 'reply_posted'
                     AND e.outcome = 'ok'
                     AND LOWER(CAST(e.slack_ok AS TEXT)) = 'true'
                    THEN 1
                    ELSE 0
                END) AS is_success
        FROM eligible e
        LEFT JOIN started s ON s.request_id = e.request_id
        WHERE e.source = 'message'
          AND e.event_name IN ('model_completion_finished', 'reply_posted', 'handler_failed')
        GROUP BY e.request_id
    ),
    cohorts AS (
        SELECT a.day, 'total' AS split, 'all' AS cohort_value,
               COUNT(*) AS attempts, SUM(a.is_success) AS successes
        FROM attempts a
        GROUP BY a.day
        UNION ALL
        SELECT a.day, 'by_team', COALESCE(a.team_id, 'unknown'), COUNT(*), SUM(a.is_success)
        FROM attempts a
        GROUP BY a.day, COALESCE(a.team_id, 'unknown')
        UNION ALL
        SELECT a.day, 'by_channel_type', COALESCE(a.channel_type, 'unknown'), COUNT(*), SUM(a.is_success)
        FROM attempts a
        GROUP BY a.day, COALESCE(a.channel_type, 'unknown')
        UNION ALL
        SELECT a.day, 'by_thread_reply', COALESCE(a.thread_reply, 'unknown'), COUNT(*), SUM(a.is_success)
        FROM attempts a
        GROUP BY a.day, COALESCE(a.thread_reply, 'unknown')
        UNION ALL
        SELECT a.day, 'by_model', COALESCE(a.model, 'unknown'), COUNT(*), SUM(a.is_success)
        FROM attempts a
        GROUP BY a.day, COALESCE(a.model, 'unknown')
    ),
    scored AS (
        SELECT
            c.day,
            c.split,
            c.cohort_value,
            c.attempts,
            c.successes,
            SUM(c.attempts) OVER (
                PARTITION BY c.split, c.cohort_value ORDER BY c.day
                ROWS BETWEEN 6 PRECEDING AND CURRENT ROW
            ) AS rolling_attempts,
            SUM(c.successes) OVER (
                PARTITION BY c.split, c.cohort_value ORDER BY c.day
                ROWS BETWEEN 6 PRECEDING AND CURRENT ROW
            ) AS rolling_successes
        FROM cohorts c
    )
    SELECT
        s.day,
        s.split,
        s.cohort_value,
        s.attempts,
        s.successes,
        CASE WHEN s.attempts = 0 THEN NULL
             ELSE round(100.0 * s.successes / s.attempts, 1) END AS daily_rate_pct,
        s.rolling_attempts,
        s.rolling_successes,
        CASE WHEN s.rolling_attempts = 0 THEN NULL
             ELSE round(100.0 * s.rolling_successes / s.rolling_attempts, 1) END AS rolling_rate_pct
    FROM scored s
    UNION ALL
    SELECT '(no data)', 'total', 'all', 0, 0, NULL, 0, 0, NULL
    WHERE NOT EXISTS (SELECT 1 FROM scored)
    ORDER BY 1, 2, 3
) q
WHERE q.split = 'total';

-- M3 — Model latency. The fixture holds one day of calls, so both windows
-- report the same three calls: daily p50 = 200 ms, p95 = 300 ms, n = 3, and
-- the 7-day window the same.
DROP TABLE IF EXISTS m3_rows;
CREATE TEMP TABLE m3_rows AS
    WITH test_traffic AS (
        SELECT 'TTEST' AS team_id, 'test-user' AS user_key
    ),
    eligible AS (
        SELECT substr(e.ts, 1, 10) AS day, e.*
        FROM events e
        WHERE NOT EXISTS (
            SELECT 1 FROM test_traffic t
            WHERE t.team_id = e.team_id OR t.user_key = e.user_key
        )
    ),
    started AS (
        SELECT request_id, MIN(substr(ts, 1, 10)) AS start_day
        FROM eligible
        WHERE event_name IN ('message_received', 'ask_ai_command_invoked')
        GROUP BY request_id
    ),
    calls AS (
        SELECT
            c.request_id,
            COALESCE(MIN(s.start_day), MIN(c.day)) AS day,
            MAX(c.source) AS source,
            MAX(c.model) AS model,
            MAX(CAST(c.latency_ms AS INTEGER)) AS latency_ms,
            MAX(CAST(ctx.context_message_count AS INTEGER)) AS context_message_count
        FROM eligible c
        LEFT JOIN eligible ctx
               ON ctx.request_id = c.request_id
              AND ctx.event_name = 'thread_context_loaded'
        LEFT JOIN started s ON s.request_id = c.request_id
        WHERE c.event_name = 'model_completion_finished'
          AND c.outcome = 'ok'
          AND c.source IN ('message', 'slash_command')
        GROUP BY c.request_id
    ),
    bucketed AS (
        SELECT
            c.request_id,
            c.day,
            c.source,
            COALESCE(c.model, 'unknown') AS model,
            c.latency_ms,
            CASE
                WHEN c.source = 'slash_command' THEN '0'
                WHEN c.context_message_count IS NULL THEN 'unknown'
                WHEN c.context_message_count <= 5 THEN '1-5'
                WHEN c.context_message_count <= 20 THEN '6-20'
                ELSE '21+'
            END AS context_bucket
        FROM calls c
    ),
    days AS (
        SELECT DISTINCT b.day FROM bucketed b
    ),
    ranked_days AS (
        SELECT d.day, (SELECT COUNT(*) FROM days x WHERE x.day <= d.day) AS rn
        FROM days d
    ),
    anchors AS (
        SELECT a.day AS anchor_day, w.rn AS window_rn
        FROM ranked_days a
        JOIN ranked_days w ON w.rn <= a.rn AND w.rn > a.rn - 7
    ),
    samples AS (
        SELECT
            b.day AS label_day,
            'daily' AS window_kind,
            b.source,
            b.model,
            b.context_bucket,
            b.latency_ms
        FROM bucketed b
        UNION ALL
        SELECT
            an.anchor_day,
            '7-day',
            b.source,
            b.model,
            b.context_bucket,
            b.latency_ms
        FROM anchors an
        JOIN ranked_days d ON d.rn = an.window_rn
        JOIN bucketed b ON b.day = d.day
    ),
    scored AS (
        SELECT
            s.label_day,
            s.window_kind,
            s.source,
            s.model,
            s.context_bucket,
            s.latency_ms,
            ROW_NUMBER() OVER (
                PARTITION BY s.label_day, s.window_kind, s.source, s.model, s.context_bucket
                ORDER BY s.latency_ms
            ) AS rn,
            COUNT(*) OVER (
                PARTITION BY s.label_day, s.window_kind, s.source, s.model, s.context_bucket
            ) AS n
        FROM samples s
    )
    SELECT
        s.label_day AS day,
        s.window_kind,
        s.source,
        s.model,
        s.context_bucket,
        s.n AS calls,
        MAX(CASE WHEN s.rn = (s.n + 1) / 2 THEN s.latency_ms END) AS p50_ms,
        MAX(CASE WHEN s.rn = (19 * s.n + 19) / 20 THEN s.latency_ms END) AS p95_ms
    FROM scored s
    GROUP BY s.label_day, s.window_kind, s.source, s.model, s.context_bucket, s.n
    UNION ALL
    SELECT '(no data)', 'none', 'all', 'all', 'all', 0, NULL, NULL
    WHERE NOT EXISTS (SELECT 1 FROM scored)
    -- daily before 7-day: window_kind DESC, since 'daily' sorts after '7-day'.
    ORDER BY 1, 2 DESC, 3, 4, 5;
SELECT 'M3 daily p50' AS metric, COALESCE(MAX(p50_ms), -1) AS value,
       CASE WHEN COALESCE(MAX(p50_ms), -1) = 200 THEN 'PASS' ELSE 'FAIL' END AS result
FROM m3_rows WHERE window_kind = 'daily'
UNION ALL
SELECT 'M3 daily p95', COALESCE(MAX(p95_ms), -1),
       CASE WHEN COALESCE(MAX(p95_ms), -1) = 300 THEN 'PASS' ELSE 'FAIL' END
FROM m3_rows WHERE window_kind = 'daily'
UNION ALL
SELECT 'M3 daily n', COALESCE(MAX(calls), -1),
       CASE WHEN COALESCE(MAX(calls), -1) = 3 THEN 'PASS' ELSE 'FAIL' END
FROM m3_rows WHERE window_kind = 'daily'
UNION ALL
SELECT 'M3 7-day p50', COALESCE(MAX(p50_ms), -1),
       CASE WHEN COALESCE(MAX(p50_ms), -1) = 200 THEN 'PASS' ELSE 'FAIL' END
FROM m3_rows WHERE window_kind = '7-day'
UNION ALL
SELECT 'M3 7-day p95', COALESCE(MAX(p95_ms), -1),
       CASE WHEN COALESCE(MAX(p95_ms), -1) = 300 THEN 'PASS' ELSE 'FAIL' END
FROM m3_rows WHERE window_kind = '7-day'
UNION ALL
SELECT 'M3 7-day n', COALESCE(MAX(calls), -1),
       CASE WHEN COALESCE(MAX(calls), -1) = 3 THEN 'PASS' ELSE 'FAIL' END
FROM m3_rows WHERE window_kind = '7-day';

-- M4 — Error rate. Expected 2 of 6 message attempts: 33.3%.
SELECT 'M4' AS metric, COALESCE(MAX(q.error_rate_pct), -1) AS value,
       CASE WHEN COALESCE(MAX(q.error_rate_pct), -1) = 33.3 THEN 'PASS' ELSE 'FAIL' END AS result
FROM (
    WITH test_traffic AS (
        SELECT 'TTEST' AS team_id, 'test-user' AS user_key
    ),
    eligible AS (
        SELECT substr(e.ts, 1, 10) AS day, e.*
        FROM events e
        WHERE NOT EXISTS (
            SELECT 1 FROM test_traffic t
            WHERE t.team_id = e.team_id OR t.user_key = e.user_key
        )
    ),
    started AS (
        SELECT request_id, MIN(substr(ts, 1, 10)) AS start_day
        FROM eligible
        WHERE event_name IN ('message_received', 'ask_ai_command_invoked')
        GROUP BY request_id
    ),
    message_attempts AS (
        SELECT e.request_id, COALESCE(MIN(s.start_day), MIN(e.day)) AS day
        FROM eligible e
        LEFT JOIN started s ON s.request_id = e.request_id
        WHERE e.source = 'message'
          AND e.event_name IN ('model_completion_finished', 'reply_posted', 'handler_failed')
        GROUP BY e.request_id
    ),
    slash_attempts AS (
        SELECT e.request_id, MIN(e.day) AS day
        FROM eligible e
        WHERE e.event_name = 'ask_ai_command_invoked'
        GROUP BY e.request_id
    ),
    failures AS (
        SELECT
            e.request_id,
            COALESCE(MIN(s.start_day), MIN(e.day)) AS day,
            MAX(e.source) AS source,
            MAX(e.error_class) AS error_class,
            MAX(e.failed_step) AS failed_step,
            MAX(e.channel_type) AS channel_type
        FROM eligible e
        LEFT JOIN started s ON s.request_id = e.request_id
        WHERE e.event_name = 'handler_failed'
        GROUP BY e.request_id
    ),
    denominators AS (
        SELECT a.day, 'message' AS source, COUNT(*) AS attempts
        FROM message_attempts a
        GROUP BY a.day
        UNION ALL
        SELECT a.day, 'slash_command', COUNT(*)
        FROM slash_attempts a
        GROUP BY a.day
    ),
    grouped AS (
        SELECT f.day, 'by_source' AS split, COALESCE(f.source, 'unknown') AS cohort_value,
               COUNT(*) AS errors
        FROM failures f
        GROUP BY f.day, COALESCE(f.source, 'unknown')
        UNION ALL
        SELECT f.day, 'by_error_class', COALESCE(f.error_class, 'unknown'), COUNT(*)
        FROM failures f
        WHERE f.source = 'message'
        GROUP BY f.day, COALESCE(f.error_class, 'unknown')
        UNION ALL
        SELECT f.day, 'by_failed_step', COALESCE(f.failed_step, 'unknown'), COUNT(*)
        FROM failures f
        WHERE f.source = 'message'
        GROUP BY f.day, COALESCE(f.failed_step, 'unknown')
        UNION ALL
        SELECT f.day, 'by_channel_type', COALESCE(f.channel_type, 'unknown'), COUNT(*)
        FROM failures f
        WHERE f.source = 'message'
        GROUP BY f.day, COALESCE(f.channel_type, 'unknown')
    )
    SELECT
        g.day,
        g.split,
        g.cohort_value,
        g.errors,
        d.attempts,
        CASE WHEN d.attempts IS NULL OR d.attempts = 0 THEN NULL
             ELSE round(100.0 * g.errors / d.attempts, 1) END AS error_rate_pct
    FROM grouped g
    LEFT JOIN denominators d
           ON d.day = g.day
          AND d.source = CASE WHEN g.split = 'by_source' THEN g.cohort_value ELSE 'message' END
    UNION ALL
    SELECT '(no data)', 'by_source', 'message', 0, 0, NULL
    WHERE NOT EXISTS (SELECT 1 FROM grouped)
    ORDER BY 1, 2, 3
) q
WHERE q.split = 'by_source' AND q.cohort_value = 'message';

-- M5 — Completion fallback rate. Expected 1 of 4 completions: 25.0%.
SELECT 'M5' AS metric, COALESCE(MAX(q.rolling_rate_pct), -1) AS value,
       CASE WHEN COALESCE(MAX(q.rolling_rate_pct), -1) = 25.0 THEN 'PASS' ELSE 'FAIL' END AS result
FROM (
    WITH test_traffic AS (
        SELECT 'TTEST' AS team_id, 'test-user' AS user_key
    ),
    eligible AS (
        SELECT substr(e.ts, 1, 10) AS day, e.*
        FROM events e
        WHERE NOT EXISTS (
            SELECT 1 FROM test_traffic t
            WHERE t.team_id = e.team_id OR t.user_key = e.user_key
        )
    ),
    started AS (
        SELECT request_id, MIN(substr(ts, 1, 10)) AS start_day
        FROM eligible
        WHERE event_name IN ('message_received', 'ask_ai_command_invoked')
        GROUP BY request_id
    ),
    calls AS (
        SELECT
            c.request_id,
            COALESCE(MIN(s.start_day), MIN(c.day)) AS day,
            MAX(c.source) AS source,
            MAX(c.model) AS model,
            MAX(CASE WHEN c.outcome = 'fallback' THEN 1 ELSE 0 END) AS is_fallback,
            MAX(CAST(ctx.context_message_count AS INTEGER)) AS context_message_count
        FROM eligible c
        LEFT JOIN eligible ctx
               ON ctx.request_id = c.request_id
              AND ctx.event_name = 'thread_context_loaded'
        LEFT JOIN started s ON s.request_id = c.request_id
        WHERE c.event_name = 'model_completion_finished'
        GROUP BY c.request_id
    ),
    bucketed AS (
        SELECT
            c.day,
            COALESCE(c.source, 'unknown') AS source,
            COALESCE(c.model, 'unknown') AS model,
            c.is_fallback,
            CASE
                WHEN c.source = 'slash_command' THEN '0'
                WHEN c.context_message_count IS NULL THEN 'unknown'
                WHEN c.context_message_count <= 5 THEN '1-5'
                WHEN c.context_message_count <= 20 THEN '6-20'
                ELSE '21+'
            END AS context_bucket
        FROM calls c
    ),
    cohorts AS (
        SELECT b.day, 'total' AS split, 'all' AS cohort_value, COUNT(*) AS calls, SUM(b.is_fallback) AS fallbacks
        FROM bucketed b
        GROUP BY b.day
        UNION ALL
        SELECT b.day, 'by_model', b.model, COUNT(*), SUM(b.is_fallback)
        FROM bucketed b
        GROUP BY b.day, b.model
        UNION ALL
        SELECT b.day, 'by_source', b.source, COUNT(*), SUM(b.is_fallback)
        FROM bucketed b
        GROUP BY b.day, b.source
        UNION ALL
        SELECT b.day, 'by_context_bucket', b.context_bucket, COUNT(*), SUM(b.is_fallback)
        FROM bucketed b
        GROUP BY b.day, b.context_bucket
    ),
    scored AS (
        SELECT
            c.day,
            c.split,
            c.cohort_value,
            c.calls,
            c.fallbacks,
            SUM(c.calls) OVER (
                PARTITION BY c.split, c.cohort_value ORDER BY c.day
                ROWS BETWEEN 6 PRECEDING AND CURRENT ROW
            ) AS rolling_calls,
            SUM(c.fallbacks) OVER (
                PARTITION BY c.split, c.cohort_value ORDER BY c.day
                ROWS BETWEEN 6 PRECEDING AND CURRENT ROW
            ) AS rolling_fallbacks
        FROM cohorts c
    )
    SELECT
        s.day,
        s.split,
        s.cohort_value,
        s.calls,
        s.fallbacks,
        CASE WHEN s.calls = 0 THEN NULL
             ELSE round(100.0 * s.fallbacks / s.calls, 1) END AS daily_rate_pct,
        s.rolling_calls,
        s.rolling_fallbacks,
        CASE WHEN s.rolling_calls = 0 THEN NULL
             ELSE round(100.0 * s.rolling_fallbacks / s.rolling_calls, 1) END AS rolling_rate_pct
    FROM scored s
    UNION ALL
    SELECT '(no data)', 'total', 'all', 0, 0, NULL, 0, 0, NULL
    WHERE NOT EXISTS (SELECT 1 FROM scored)
    ORDER BY 1, 2, 3
) q
WHERE q.split = 'total';

-- Exclusions: a row from the test channel and the test user must change nothing.
INSERT INTO events (event_name, request_id, team_id, user_key, source, outcome, failed_step, error_class, latency_ms, duration_ms, slack_ok, thread_reply, channel_type, model, message_length_bucket, response_length_bucket, context_message_count, ts) VALUES
    ('model_completion_finished', '10000000-0000-4000-8000-0000000000ff', 'TTEST', 'test-user', 'message', 'ok',
     NULL, NULL, 120, 120, 'true', 'false', 'channel', 'gpt-4o-mini', NULL, 'short', NULL,
     '2026-11-26T09:30:00Z');

SELECT 'exclusions' AS metric, COALESCE(MAX(q.messages_handled), -1) AS value,
       CASE WHEN COALESCE(MAX(q.messages_handled), -1) = 6 THEN 'PASS' ELSE 'FAIL' END AS result
FROM (
    WITH test_traffic AS (
        SELECT 'TTEST' AS team_id, 'test-user' AS user_key
    ),
    eligible AS (
        SELECT substr(e.ts, 1, 10) AS day, e.*
        FROM events e
        WHERE NOT EXISTS (
            SELECT 1 FROM test_traffic t
            WHERE t.team_id = e.team_id OR t.user_key = e.user_key
        )
    ),
    started AS (
        SELECT request_id, MIN(substr(ts, 1, 10)) AS start_day
        FROM eligible
        WHERE event_name IN ('message_received', 'ask_ai_command_invoked')
        GROUP BY request_id
    ),
    handled AS (
        SELECT
            e.request_id,
            COALESCE(MIN(s.start_day), MIN(e.day)) AS day,
            MAX(e.channel_type) AS channel_type,
            MAX(e.thread_reply) AS thread_reply
        FROM eligible e
        LEFT JOIN started s ON s.request_id = e.request_id
        WHERE e.source = 'message'
          AND e.event_name IN ('model_completion_finished', 'reply_posted', 'handler_failed')
        GROUP BY e.request_id
    )
    SELECT h.day, 'total' AS split, 'all' AS cohort_value, COUNT(*) AS messages_handled
    FROM handled h
    GROUP BY h.day
    UNION ALL
    SELECT h.day, 'by_channel_type', COALESCE(h.channel_type, 'unknown'), COUNT(*)
    FROM handled h
    GROUP BY h.day, COALESCE(h.channel_type, 'unknown')
    UNION ALL
    SELECT h.day, 'by_thread_reply', COALESCE(h.thread_reply, 'unknown'), COUNT(*)
    FROM handled h
    GROUP BY h.day, COALESCE(h.thread_reply, 'unknown')
    UNION ALL
    SELECT '(no data)', 'total', 'all', 0
    WHERE NOT EXISTS (SELECT 1 FROM handled)
    ORDER BY 1, 2, 3
) q
WHERE q.split = 'total';

DELETE FROM events WHERE request_id = '10000000-0000-4000-8000-0000000000ff';

-- Crossing attempts: three attempts start just before UTC midnight on the
-- 2026-11-29 and finish just after it on 2026-11-30. The first completes and
-- posts after midnight, the second fails while posting after midnight, and the
-- third is a /ask-ai command that fails while posting after midnight. Every
-- statement below must count all three on their start day, 2026-11-29, and
-- count no row at all on 2026-11-30.
INSERT INTO events (event_name, request_id, team_id, user_key, source, outcome, failed_step, error_class, latency_ms, duration_ms, slack_ok, thread_reply, channel_type, model, message_length_bucket, response_length_bucket, context_message_count, ts) VALUES
('message_received', '10000000-0000-4000-8000-000000000007', 'T01', 'k1', 'message', NULL, NULL, NULL, NULL, NULL, NULL, 'false', 'channel', NULL, 'short', NULL, NULL, '2026-11-29T23:59:50Z'),
('thread_context_loaded', '10000000-0000-4000-8000-000000000007', 'T01', 'k1', 'message', NULL, NULL, NULL, NULL, NULL, NULL, 'false', 'channel', NULL, NULL, NULL, 2, '2026-11-29T23:59:51Z'),
('model_completion_finished', '10000000-0000-4000-8000-000000000007', 'T01', 'k1', 'message', 'ok', NULL, NULL, 180, 180, NULL, 'false', 'channel', 'gpt-4o-mini', NULL, 'short', NULL, '2026-11-30T00:00:02Z'),
('reply_posted', '10000000-0000-4000-8000-000000000007', 'T01', 'k1', 'message', 'ok', NULL, NULL, 190, NULL, 'true', 'false', 'channel', NULL, NULL, NULL, NULL, '2026-11-30T00:00:05Z'),
('message_received', '10000000-0000-4000-8000-000000000008', 'T01', 'k2', 'message', NULL, NULL, NULL, NULL, NULL, NULL, 'true', 'dm', NULL, 'medium', NULL, NULL, '2026-11-29T23:59:55Z'),
('thread_context_loaded', '10000000-0000-4000-8000-000000000008', 'T01', 'k2', 'message', NULL, NULL, NULL, NULL, NULL, NULL, 'true', 'dm', NULL, NULL, NULL, 3, '2026-11-29T23:59:56Z'),
('model_completion_finished', '10000000-0000-4000-8000-000000000008', 'T01', 'k2', 'message', 'ok', NULL, NULL, 120, 120, NULL, 'true', 'dm', 'gpt-4o-mini', NULL, 'short', NULL, '2026-11-29T23:59:57Z'),
('handler_failed', '10000000-0000-4000-8000-000000000008', 'T01', 'k2', 'message', NULL, 'reply_posted', 'slack_error', 13000, 13000, 'false', 'true', 'dm', NULL, NULL, NULL, NULL, '2026-11-30T00:00:08Z'),
('ask_ai_command_invoked', '10000000-0000-4000-8000-000000000009', 'T01', 'k3', 'slash_command', NULL, NULL, NULL, NULL, NULL, NULL, 'false', 'channel', NULL, NULL, NULL, NULL, '2026-11-29T23:59:50Z'),
('model_completion_finished', '10000000-0000-4000-8000-000000000009', 'T01', 'k3', 'slash_command', 'ok', NULL, NULL, 140, 140, NULL, 'false', 'channel', 'gpt-4o-mini', NULL, 'short', NULL, '2026-11-29T23:59:52Z'),
('handler_failed', '10000000-0000-4000-8000-000000000009', 'T01', 'k3', 'slash_command', NULL, 'reply_posted', 'slack_error', 15000, 15000, 'false', 'false', 'channel', NULL, NULL, NULL, NULL, '2026-11-30T00:00:05Z');

-- M1: both attempts count on 2026-11-29, and 2026-11-30 has no row.
WITH q AS (
    WITH test_traffic AS (
        SELECT 'TTEST' AS team_id, 'test-user' AS user_key
    ),
    eligible AS (
        SELECT substr(e.ts, 1, 10) AS day, e.*
        FROM events e
        WHERE NOT EXISTS (
            SELECT 1 FROM test_traffic t
            WHERE t.team_id = e.team_id OR t.user_key = e.user_key
        )
    ),
    started AS (
        SELECT request_id, MIN(substr(ts, 1, 10)) AS start_day
        FROM eligible
        WHERE event_name IN ('message_received', 'ask_ai_command_invoked')
        GROUP BY request_id
    ),
    handled AS (
        SELECT
            e.request_id,
            COALESCE(MIN(s.start_day), MIN(e.day)) AS day,
            MAX(e.channel_type) AS channel_type,
            MAX(e.thread_reply) AS thread_reply
        FROM eligible e
        LEFT JOIN started s ON s.request_id = e.request_id
        WHERE e.source = 'message'
          AND e.event_name IN ('model_completion_finished', 'reply_posted', 'handler_failed')
        GROUP BY e.request_id
    )
    SELECT h.day, 'total' AS split, 'all' AS cohort_value, COUNT(*) AS messages_handled
    FROM handled h
    GROUP BY h.day
    UNION ALL
    SELECT h.day, 'by_channel_type', COALESCE(h.channel_type, 'unknown'), COUNT(*)
    FROM handled h
    GROUP BY h.day, COALESCE(h.channel_type, 'unknown')
    UNION ALL
    SELECT h.day, 'by_thread_reply', COALESCE(h.thread_reply, 'unknown'), COUNT(*)
    FROM handled h
    GROUP BY h.day, COALESCE(h.thread_reply, 'unknown')
    UNION ALL
    SELECT '(no data)', 'total', 'all', 0
    WHERE NOT EXISTS (SELECT 1 FROM handled)
    ORDER BY 1, 2, 3
),
checks AS (
    SELECT 'crossing M1 start day' AS metric, 2 AS expected,
           (SELECT q.messages_handled FROM q WHERE q.day = '2026-11-29' AND q.split = 'total') AS value
    UNION ALL
    SELECT 'crossing M1 next day' AS metric, 0 AS expected,
           (SELECT COUNT(*) FROM q WHERE q.day = '2026-11-30') AS value
)
SELECT metric, COALESCE(value, -1) AS value,
       CASE WHEN COALESCE(value, -1) = expected THEN 'PASS' ELSE 'FAIL' END AS result
FROM checks;

-- M2: one of the two attempts posted a reply Slack accepted, so the start day
-- reads 1 of 2 = 50.0%, and 2026-11-30 has no row.
WITH q AS (
    WITH test_traffic AS (
        SELECT 'TTEST' AS team_id, 'test-user' AS user_key
    ),
    eligible AS (
        SELECT substr(e.ts, 1, 10) AS day, e.*
        FROM events e
        WHERE NOT EXISTS (
            SELECT 1 FROM test_traffic t
            WHERE t.team_id = e.team_id OR t.user_key = e.user_key
        )
    ),
    started AS (
        SELECT request_id, MIN(substr(ts, 1, 10)) AS start_day
        FROM eligible
        WHERE event_name IN ('message_received', 'ask_ai_command_invoked')
        GROUP BY request_id
    ),
    attempts AS (
        SELECT
            e.request_id,
            COALESCE(MIN(s.start_day), MIN(e.day)) AS day,
            MAX(e.team_id) AS team_id,
            MAX(e.channel_type) AS channel_type,
            MAX(e.thread_reply) AS thread_reply,
            MAX(e.model) AS model,
            MAX(CASE
                    WHEN e.event_name = 'reply_posted'
                     AND e.outcome = 'ok'
                     AND LOWER(CAST(e.slack_ok AS TEXT)) = 'true'
                    THEN 1
                    ELSE 0
                END) AS is_success
        FROM eligible e
        LEFT JOIN started s ON s.request_id = e.request_id
        WHERE e.source = 'message'
          AND e.event_name IN ('model_completion_finished', 'reply_posted', 'handler_failed')
        GROUP BY e.request_id
    ),
    cohorts AS (
        SELECT a.day, 'total' AS split, 'all' AS cohort_value,
               COUNT(*) AS attempts, SUM(a.is_success) AS successes
        FROM attempts a
        GROUP BY a.day
        UNION ALL
        SELECT a.day, 'by_team', COALESCE(a.team_id, 'unknown'), COUNT(*), SUM(a.is_success)
        FROM attempts a
        GROUP BY a.day, COALESCE(a.team_id, 'unknown')
        UNION ALL
        SELECT a.day, 'by_channel_type', COALESCE(a.channel_type, 'unknown'), COUNT(*), SUM(a.is_success)
        FROM attempts a
        GROUP BY a.day, COALESCE(a.channel_type, 'unknown')
        UNION ALL
        SELECT a.day, 'by_thread_reply', COALESCE(a.thread_reply, 'unknown'), COUNT(*), SUM(a.is_success)
        FROM attempts a
        GROUP BY a.day, COALESCE(a.thread_reply, 'unknown')
        UNION ALL
        SELECT a.day, 'by_model', COALESCE(a.model, 'unknown'), COUNT(*), SUM(a.is_success)
        FROM attempts a
        GROUP BY a.day, COALESCE(a.model, 'unknown')
    ),
    scored AS (
        SELECT
            c.day,
            c.split,
            c.cohort_value,
            c.attempts,
            c.successes,
            SUM(c.attempts) OVER (
                PARTITION BY c.split, c.cohort_value ORDER BY c.day
                ROWS BETWEEN 6 PRECEDING AND CURRENT ROW
            ) AS rolling_attempts,
            SUM(c.successes) OVER (
                PARTITION BY c.split, c.cohort_value ORDER BY c.day
                ROWS BETWEEN 6 PRECEDING AND CURRENT ROW
            ) AS rolling_successes
        FROM cohorts c
    )
    SELECT
        s.day,
        s.split,
        s.cohort_value,
        s.attempts,
        s.successes,
        CASE WHEN s.attempts = 0 THEN NULL
             ELSE round(100.0 * s.successes / s.attempts, 1) END AS daily_rate_pct,
        s.rolling_attempts,
        s.rolling_successes,
        CASE WHEN s.rolling_attempts = 0 THEN NULL
             ELSE round(100.0 * s.rolling_successes / s.rolling_attempts, 1) END AS rolling_rate_pct
    FROM scored s
    UNION ALL
    SELECT '(no data)', 'total', 'all', 0, 0, NULL, 0, 0, NULL
    WHERE NOT EXISTS (SELECT 1 FROM scored)
    ORDER BY 1, 2, 3
),
checks AS (
    SELECT 'crossing M2 start day rate' AS metric, 50 AS expected,
           (SELECT q.daily_rate_pct FROM q WHERE q.day = '2026-11-29' AND q.split = 'total') AS value
    UNION ALL
    SELECT 'crossing M2 start day successes' AS metric, 1 AS expected,
           (SELECT q.successes FROM q WHERE q.day = '2026-11-29' AND q.split = 'total') AS value
    UNION ALL
    SELECT 'crossing M2 next day' AS metric, 0 AS expected,
           (SELECT COUNT(*) FROM q WHERE q.day = '2026-11-30') AS value
)
SELECT metric, COALESCE(value, -1) AS value,
       CASE WHEN COALESCE(value, -1) = expected THEN 'PASS' ELSE 'FAIL' END AS result
FROM checks;

-- M3: the daily row for 2026-11-29 holds the two crossing completions (n = 2,
-- p50 120 ms, p95 180 ms). The 7-day row for the same day also holds the three
-- completions of 2026-11-26 (n = 5, p50 180 ms, p95 300 ms). A crossing
-- completion left on 2026-11-30 would also produce a row for that day, in
-- either window.
DROP TABLE IF EXISTS m3_crossing_rows;
CREATE TEMP TABLE m3_crossing_rows AS
    WITH test_traffic AS (
        SELECT 'TTEST' AS team_id, 'test-user' AS user_key
    ),
    eligible AS (
        SELECT substr(e.ts, 1, 10) AS day, e.*
        FROM events e
        WHERE NOT EXISTS (
            SELECT 1 FROM test_traffic t
            WHERE t.team_id = e.team_id OR t.user_key = e.user_key
        )
    ),
    started AS (
        SELECT request_id, MIN(substr(ts, 1, 10)) AS start_day
        FROM eligible
        WHERE event_name IN ('message_received', 'ask_ai_command_invoked')
        GROUP BY request_id
    ),
    calls AS (
        SELECT
            c.request_id,
            COALESCE(MIN(s.start_day), MIN(c.day)) AS day,
            MAX(c.source) AS source,
            MAX(c.model) AS model,
            MAX(CAST(c.latency_ms AS INTEGER)) AS latency_ms,
            MAX(CAST(ctx.context_message_count AS INTEGER)) AS context_message_count
        FROM eligible c
        LEFT JOIN eligible ctx
               ON ctx.request_id = c.request_id
              AND ctx.event_name = 'thread_context_loaded'
        LEFT JOIN started s ON s.request_id = c.request_id
        WHERE c.event_name = 'model_completion_finished'
          AND c.outcome = 'ok'
          AND c.source IN ('message', 'slash_command')
        GROUP BY c.request_id
    ),
    bucketed AS (
        SELECT
            c.request_id,
            c.day,
            c.source,
            COALESCE(c.model, 'unknown') AS model,
            c.latency_ms,
            CASE
                WHEN c.source = 'slash_command' THEN '0'
                WHEN c.context_message_count IS NULL THEN 'unknown'
                WHEN c.context_message_count <= 5 THEN '1-5'
                WHEN c.context_message_count <= 20 THEN '6-20'
                ELSE '21+'
            END AS context_bucket
        FROM calls c
    ),
    days AS (
        SELECT DISTINCT b.day FROM bucketed b
    ),
    ranked_days AS (
        SELECT d.day, (SELECT COUNT(*) FROM days x WHERE x.day <= d.day) AS rn
        FROM days d
    ),
    anchors AS (
        SELECT a.day AS anchor_day, w.rn AS window_rn
        FROM ranked_days a
        JOIN ranked_days w ON w.rn <= a.rn AND w.rn > a.rn - 7
    ),
    samples AS (
        SELECT
            b.day AS label_day,
            'daily' AS window_kind,
            b.source,
            b.model,
            b.context_bucket,
            b.latency_ms
        FROM bucketed b
        UNION ALL
        SELECT
            an.anchor_day,
            '7-day',
            b.source,
            b.model,
            b.context_bucket,
            b.latency_ms
        FROM anchors an
        JOIN ranked_days d ON d.rn = an.window_rn
        JOIN bucketed b ON b.day = d.day
    ),
    scored AS (
        SELECT
            s.label_day,
            s.window_kind,
            s.source,
            s.model,
            s.context_bucket,
            s.latency_ms,
            ROW_NUMBER() OVER (
                PARTITION BY s.label_day, s.window_kind, s.source, s.model, s.context_bucket
                ORDER BY s.latency_ms
            ) AS rn,
            COUNT(*) OVER (
                PARTITION BY s.label_day, s.window_kind, s.source, s.model, s.context_bucket
            ) AS n
        FROM samples s
    )
    SELECT
        s.label_day AS day,
        s.window_kind,
        s.source,
        s.model,
        s.context_bucket,
        s.n AS calls,
        MAX(CASE WHEN s.rn = (s.n + 1) / 2 THEN s.latency_ms END) AS p50_ms,
        MAX(CASE WHEN s.rn = (19 * s.n + 19) / 20 THEN s.latency_ms END) AS p95_ms
    FROM scored s
    GROUP BY s.label_day, s.window_kind, s.source, s.model, s.context_bucket, s.n
    UNION ALL
    SELECT '(no data)', 'none', 'all', 'all', 'all', 0, NULL, NULL
    WHERE NOT EXISTS (SELECT 1 FROM scored)
    -- daily before 7-day: window_kind DESC, since 'daily' sorts after '7-day'.
    ORDER BY 1, 2 DESC, 3, 4, 5;
WITH checks AS (
    SELECT 'crossing M3 start day 7-day p50' AS metric, 180 AS expected,
           (SELECT p50_ms FROM m3_crossing_rows WHERE day = '2026-11-29' AND window_kind = '7-day' AND source = 'message' AND model = 'gpt-4o-mini') AS value
    UNION ALL
    SELECT 'crossing M3 start day 7-day p95' AS metric, 300 AS expected,
           (SELECT p95_ms FROM m3_crossing_rows WHERE day = '2026-11-29' AND window_kind = '7-day' AND source = 'message' AND model = 'gpt-4o-mini') AS value
    UNION ALL
    SELECT 'crossing M3 start day 7-day n' AS metric, 5 AS expected,
           (SELECT calls FROM m3_crossing_rows WHERE day = '2026-11-29' AND window_kind = '7-day' AND source = 'message' AND model = 'gpt-4o-mini') AS value
    UNION ALL
    SELECT 'crossing M3 start day daily p50' AS metric, 120 AS expected,
           (SELECT p50_ms FROM m3_crossing_rows WHERE day = '2026-11-29' AND window_kind = 'daily' AND source = 'message' AND model = 'gpt-4o-mini') AS value
    UNION ALL
    SELECT 'crossing M3 start day daily p95' AS metric, 180 AS expected,
           (SELECT p95_ms FROM m3_crossing_rows WHERE day = '2026-11-29' AND window_kind = 'daily' AND source = 'message' AND model = 'gpt-4o-mini') AS value
    UNION ALL
    SELECT 'crossing M3 start day daily n' AS metric, 2 AS expected,
           (SELECT calls FROM m3_crossing_rows WHERE day = '2026-11-29' AND window_kind = 'daily' AND source = 'message' AND model = 'gpt-4o-mini') AS value
    UNION ALL
    SELECT 'crossing M3 next day' AS metric, 0 AS expected,
           (SELECT COUNT(*) FROM m3_crossing_rows WHERE day = '2026-11-30') AS value
)
SELECT metric, COALESCE(value, -1) AS value,
       CASE WHEN COALESCE(value, -1) = expected THEN 'PASS' ELSE 'FAIL' END AS result
FROM checks;

-- M4: the message failure after midnight counts against the start day, 1 error
-- in 2 attempts, the /ask-ai failure keeps the day of its invocation, 1 error in
-- 1 attempt, and 2026-11-30 has no row.
WITH q AS (
    WITH test_traffic AS (
        SELECT 'TTEST' AS team_id, 'test-user' AS user_key
    ),
    eligible AS (
        SELECT substr(e.ts, 1, 10) AS day, e.*
        FROM events e
        WHERE NOT EXISTS (
            SELECT 1 FROM test_traffic t
            WHERE t.team_id = e.team_id OR t.user_key = e.user_key
        )
    ),
    started AS (
        SELECT request_id, MIN(substr(ts, 1, 10)) AS start_day
        FROM eligible
        WHERE event_name IN ('message_received', 'ask_ai_command_invoked')
        GROUP BY request_id
    ),
    message_attempts AS (
        SELECT e.request_id, COALESCE(MIN(s.start_day), MIN(e.day)) AS day
        FROM eligible e
        LEFT JOIN started s ON s.request_id = e.request_id
        WHERE e.source = 'message'
          AND e.event_name IN ('model_completion_finished', 'reply_posted', 'handler_failed')
        GROUP BY e.request_id
    ),
    slash_attempts AS (
        SELECT e.request_id, MIN(e.day) AS day
        FROM eligible e
        WHERE e.event_name = 'ask_ai_command_invoked'
        GROUP BY e.request_id
    ),
    failures AS (
        SELECT
            e.request_id,
            COALESCE(MIN(s.start_day), MIN(e.day)) AS day,
            MAX(e.source) AS source,
            MAX(e.error_class) AS error_class,
            MAX(e.failed_step) AS failed_step,
            MAX(e.channel_type) AS channel_type
        FROM eligible e
        LEFT JOIN started s ON s.request_id = e.request_id
        WHERE e.event_name = 'handler_failed'
        GROUP BY e.request_id
    ),
    denominators AS (
        SELECT a.day, 'message' AS source, COUNT(*) AS attempts
        FROM message_attempts a
        GROUP BY a.day
        UNION ALL
        SELECT a.day, 'slash_command', COUNT(*)
        FROM slash_attempts a
        GROUP BY a.day
    ),
    grouped AS (
        SELECT f.day, 'by_source' AS split, COALESCE(f.source, 'unknown') AS cohort_value,
               COUNT(*) AS errors
        FROM failures f
        GROUP BY f.day, COALESCE(f.source, 'unknown')
        UNION ALL
        SELECT f.day, 'by_error_class', COALESCE(f.error_class, 'unknown'), COUNT(*)
        FROM failures f
        WHERE f.source = 'message'
        GROUP BY f.day, COALESCE(f.error_class, 'unknown')
        UNION ALL
        SELECT f.day, 'by_failed_step', COALESCE(f.failed_step, 'unknown'), COUNT(*)
        FROM failures f
        WHERE f.source = 'message'
        GROUP BY f.day, COALESCE(f.failed_step, 'unknown')
        UNION ALL
        SELECT f.day, 'by_channel_type', COALESCE(f.channel_type, 'unknown'), COUNT(*)
        FROM failures f
        WHERE f.source = 'message'
        GROUP BY f.day, COALESCE(f.channel_type, 'unknown')
    )
    SELECT
        g.day,
        g.split,
        g.cohort_value,
        g.errors,
        d.attempts,
        CASE WHEN d.attempts IS NULL OR d.attempts = 0 THEN NULL
             ELSE round(100.0 * g.errors / d.attempts, 1) END AS error_rate_pct
    FROM grouped g
    LEFT JOIN denominators d
           ON d.day = g.day
          AND d.source = CASE WHEN g.split = 'by_source' THEN g.cohort_value ELSE 'message' END
    UNION ALL
    SELECT '(no data)', 'by_source', 'message', 0, 0, NULL
    WHERE NOT EXISTS (SELECT 1 FROM grouped)
    ORDER BY 1, 2, 3
),
checks AS (
    SELECT 'crossing M4 start day errors' AS metric, 1 AS expected,
           (SELECT q.errors FROM q WHERE q.day = '2026-11-29' AND q.split = 'by_source' AND q.cohort_value = 'message') AS value
    UNION ALL
    SELECT 'crossing M4 start day attempts' AS metric, 2 AS expected,
           (SELECT q.attempts FROM q WHERE q.day = '2026-11-29' AND q.split = 'by_source' AND q.cohort_value = 'message') AS value
    UNION ALL
    SELECT 'crossing M4 slash start day errors' AS metric, 1 AS expected,
           (SELECT q.errors FROM q WHERE q.day = '2026-11-29' AND q.split = 'by_source' AND q.cohort_value = 'slash_command') AS value
    UNION ALL
    SELECT 'crossing M4 slash start day attempts' AS metric, 1 AS expected,
           (SELECT q.attempts FROM q WHERE q.day = '2026-11-29' AND q.split = 'by_source' AND q.cohort_value = 'slash_command') AS value
    UNION ALL
    SELECT 'crossing M4 slash start day rate' AS metric, 100 AS expected,
           (SELECT q.error_rate_pct FROM q WHERE q.day = '2026-11-29' AND q.split = 'by_source' AND q.cohort_value = 'slash_command') AS value
    UNION ALL
    SELECT 'crossing M4 next day' AS metric, 0 AS expected,
           (SELECT COUNT(*) FROM q WHERE q.day = '2026-11-30') AS value
)
SELECT metric, COALESCE(value, -1) AS value,
       CASE WHEN COALESCE(value, -1) = expected THEN 'PASS' ELSE 'FAIL' END AS result
FROM checks;

-- M5: both message completions are on 2026-11-29 and neither is a fallback,
-- and 2026-11-30 has no row.
WITH q AS (
    WITH test_traffic AS (
        SELECT 'TTEST' AS team_id, 'test-user' AS user_key
    ),
    eligible AS (
        SELECT substr(e.ts, 1, 10) AS day, e.*
        FROM events e
        WHERE NOT EXISTS (
            SELECT 1 FROM test_traffic t
            WHERE t.team_id = e.team_id OR t.user_key = e.user_key
        )
    ),
    started AS (
        SELECT request_id, MIN(substr(ts, 1, 10)) AS start_day
        FROM eligible
        WHERE event_name IN ('message_received', 'ask_ai_command_invoked')
        GROUP BY request_id
    ),
    calls AS (
        SELECT
            c.request_id,
            COALESCE(MIN(s.start_day), MIN(c.day)) AS day,
            MAX(c.source) AS source,
            MAX(c.model) AS model,
            MAX(CASE WHEN c.outcome = 'fallback' THEN 1 ELSE 0 END) AS is_fallback,
            MAX(CAST(ctx.context_message_count AS INTEGER)) AS context_message_count
        FROM eligible c
        LEFT JOIN eligible ctx
               ON ctx.request_id = c.request_id
              AND ctx.event_name = 'thread_context_loaded'
        LEFT JOIN started s ON s.request_id = c.request_id
        WHERE c.event_name = 'model_completion_finished'
        GROUP BY c.request_id
    ),
    bucketed AS (
        SELECT
            c.day,
            COALESCE(c.source, 'unknown') AS source,
            COALESCE(c.model, 'unknown') AS model,
            c.is_fallback,
            CASE
                WHEN c.source = 'slash_command' THEN '0'
                WHEN c.context_message_count IS NULL THEN 'unknown'
                WHEN c.context_message_count <= 5 THEN '1-5'
                WHEN c.context_message_count <= 20 THEN '6-20'
                ELSE '21+'
            END AS context_bucket
        FROM calls c
    ),
    cohorts AS (
        SELECT b.day, 'total' AS split, 'all' AS cohort_value, COUNT(*) AS calls, SUM(b.is_fallback) AS fallbacks
        FROM bucketed b
        GROUP BY b.day
        UNION ALL
        SELECT b.day, 'by_model', b.model, COUNT(*), SUM(b.is_fallback)
        FROM bucketed b
        GROUP BY b.day, b.model
        UNION ALL
        SELECT b.day, 'by_source', b.source, COUNT(*), SUM(b.is_fallback)
        FROM bucketed b
        GROUP BY b.day, b.source
        UNION ALL
        SELECT b.day, 'by_context_bucket', b.context_bucket, COUNT(*), SUM(b.is_fallback)
        FROM bucketed b
        GROUP BY b.day, b.context_bucket
    ),
    scored AS (
        SELECT
            c.day,
            c.split,
            c.cohort_value,
            c.calls,
            c.fallbacks,
            SUM(c.calls) OVER (
                PARTITION BY c.split, c.cohort_value ORDER BY c.day
                ROWS BETWEEN 6 PRECEDING AND CURRENT ROW
            ) AS rolling_calls,
            SUM(c.fallbacks) OVER (
                PARTITION BY c.split, c.cohort_value ORDER BY c.day
                ROWS BETWEEN 6 PRECEDING AND CURRENT ROW
            ) AS rolling_fallbacks
        FROM cohorts c
    )
    SELECT
        s.day,
        s.split,
        s.cohort_value,
        s.calls,
        s.fallbacks,
        CASE WHEN s.calls = 0 THEN NULL
             ELSE round(100.0 * s.fallbacks / s.calls, 1) END AS daily_rate_pct,
        s.rolling_calls,
        s.rolling_fallbacks,
        CASE WHEN s.rolling_calls = 0 THEN NULL
             ELSE round(100.0 * s.rolling_fallbacks / s.rolling_calls, 1) END AS rolling_rate_pct
    FROM scored s
    UNION ALL
    SELECT '(no data)', 'total', 'all', 0, 0, NULL, 0, 0, NULL
    WHERE NOT EXISTS (SELECT 1 FROM scored)
    ORDER BY 1, 2, 3
),
checks AS (
    SELECT 'crossing M5 start day calls' AS metric, 2 AS expected,
           (SELECT q.calls FROM q WHERE q.day = '2026-11-29' AND q.split = 'by_source' AND q.cohort_value = 'message') AS value
    UNION ALL
    SELECT 'crossing M5 start day fallbacks' AS metric, 0 AS expected,
           (SELECT q.fallbacks FROM q WHERE q.day = '2026-11-29' AND q.split = 'by_source' AND q.cohort_value = 'message') AS value
    UNION ALL
    SELECT 'crossing M5 next day' AS metric, 0 AS expected,
           (SELECT COUNT(*) FROM q WHERE q.day = '2026-11-30') AS value
)
SELECT metric, COALESCE(value, -1) AS value,
       CASE WHEN COALESCE(value, -1) = expected THEN 'PASS' ELSE 'FAIL' END AS result
FROM checks;

DELETE FROM events WHERE request_id IN ('10000000-0000-4000-8000-000000000007', '10000000-0000-4000-8000-000000000008', '10000000-0000-4000-8000-000000000009');
