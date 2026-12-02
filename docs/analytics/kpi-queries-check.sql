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
-- with n = 3, M4 = 2/6 = 33.3%, M5 = 1/4 = 25.0%.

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
    handled AS (
        SELECT
            e.request_id,
            MAX(e.day) AS day,
            MAX(e.channel_type) AS channel_type,
            MAX(e.thread_reply) AS thread_reply
        FROM eligible e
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
    attempts AS (
        SELECT
            e.request_id,
            MAX(e.day) AS day,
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

-- M3 — Model latency. Expected p50 = 200 ms, p95 = 300 ms, n = 3.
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
    calls AS (
        SELECT
            c.request_id,
            MAX(c.day) AS day,
            MAX(c.source) AS source,
            MAX(c.model) AS model,
            MAX(CAST(c.latency_ms AS INTEGER)) AS latency_ms,
            MAX(CAST(ctx.context_message_count AS INTEGER)) AS context_message_count
        FROM eligible c
        LEFT JOIN eligible ctx
               ON ctx.request_id = c.request_id
              AND ctx.event_name = 'thread_context_loaded'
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
    windowed AS (
        SELECT an.anchor_day, b.source, b.model, b.context_bucket, b.latency_ms
        FROM anchors an
        JOIN ranked_days d ON d.rn = an.window_rn
        JOIN bucketed b ON b.day = d.day
    ),
    scored AS (
        SELECT
            w.anchor_day,
            w.source,
            w.model,
            w.context_bucket,
            w.latency_ms,
            ROW_NUMBER() OVER (
                PARTITION BY w.anchor_day, w.source, w.model, w.context_bucket
                ORDER BY w.latency_ms
            ) AS rn,
            COUNT(*) OVER (
                PARTITION BY w.anchor_day, w.source, w.model, w.context_bucket
            ) AS n
        FROM windowed w
    )
    SELECT
        s.anchor_day AS day,
        s.source,
        s.model,
        s.context_bucket,
        s.n AS calls,
        MAX(CASE WHEN s.rn = (s.n + 1) / 2 THEN s.latency_ms END) AS p50_ms,
        MAX(CASE WHEN s.rn = (19 * s.n + 19) / 20 THEN s.latency_ms END) AS p95_ms
    FROM scored s
    GROUP BY s.anchor_day, s.source, s.model, s.context_bucket, s.n
    UNION ALL
    SELECT '(no data)', 'all', 'all', 'all', 0, NULL, NULL
    WHERE NOT EXISTS (SELECT 1 FROM scored)
    ORDER BY 1, 2, 3, 4
)
SELECT 'M3 p50' AS metric, COALESCE(MAX(q.p50_ms), -1) AS value,
       CASE WHEN COALESCE(MAX(q.p50_ms), -1) = 200 THEN 'PASS' ELSE 'FAIL' END AS result
FROM q
UNION ALL
SELECT 'M3 p95', COALESCE(MAX(q.p95_ms), -1),
       CASE WHEN COALESCE(MAX(q.p95_ms), -1) = 300 THEN 'PASS' ELSE 'FAIL' END
FROM q
UNION ALL
SELECT 'M3 n', COALESCE(MAX(q.calls), -1),
       CASE WHEN COALESCE(MAX(q.calls), -1) = 3 THEN 'PASS' ELSE 'FAIL' END
FROM q;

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
    message_attempts AS (
        SELECT e.request_id, MAX(e.day) AS day
        FROM eligible e
        WHERE e.source = 'message'
          AND e.event_name IN ('model_completion_finished', 'reply_posted', 'handler_failed')
        GROUP BY e.request_id
    ),
    slash_attempts AS (
        SELECT e.request_id, MAX(e.day) AS day
        FROM eligible e
        WHERE e.event_name = 'ask_ai_command_invoked'
        GROUP BY e.request_id
    ),
    failures AS (
        SELECT
            e.request_id,
            MAX(e.day) AS day,
            MAX(e.source) AS source,
            MAX(e.error_class) AS error_class,
            MAX(e.failed_step) AS failed_step,
            MAX(e.channel_type) AS channel_type
        FROM eligible e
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
    calls AS (
        SELECT
            c.request_id,
            MAX(c.day) AS day,
            MAX(c.source) AS source,
            MAX(c.model) AS model,
            MAX(CASE WHEN c.outcome = 'fallback' THEN 1 ELSE 0 END) AS is_fallback,
            MAX(CAST(ctx.context_message_count AS INTEGER)) AS context_message_count
        FROM eligible c
        LEFT JOIN eligible ctx
               ON ctx.request_id = c.request_id
              AND ctx.event_name = 'thread_context_loaded'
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
    handled AS (
        SELECT
            e.request_id,
            MAX(e.day) AS day,
            MAX(e.channel_type) AS channel_type,
            MAX(e.thread_reply) AS thread_reply
        FROM eligible e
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
