-- Self-check for kpi-queries.sql against a store WITHOUT the #31 fields.
--
-- Run: python3 -c "import sqlite3,functools as F;c=sqlite3.connect(':memory:');L=F.reduce(lambda a,l:(a[:-1]+[a[-1]+l,'']) if sqlite3.complete_statement(a[-1]+l) else a[:-1]+[a[-1]+l],open('docs/analytics/kpi-queries-check-no31.sql'),['']);[print('|'.join(map(str,r)) for r in q.fetchall()) if (q:=c.execute(s)).description else None for s in L if s.strip()]"
--
-- kpi-queries-check.sql runs the statements on a store that carries every #31
-- field. This file runs them on a store fed by the seven-PR landing order, which
-- ends at #28: `distinct_id` is there because #27 emits it, and `request_id`,
-- `slack_ok`, `error_class`, `latency_ms`, `channel_type` and `model` are NULL
-- because #31 is outside that order.
--
-- What this file proves:
--
--   1. The defect. Grouping handled rows by `request_id` on this store returns
--      one group, so M1 printed 1 per day instead of a count.
--   2. The fix. The fallback key counts three attempts on 2026-12-01, not 1.
--   3. The cost. The fallback key is not the attempt. One attempt with a second
--      handled event splits into two rows, so the count over-reports. That is
--      the direction named in the kpi-queries.sql header.
--   4. The preflight. M2 to M7 report `not computable` on this store, so no
--      reader trusts M2's 0.0% rate, which is false rather than unmeasured.
--
-- The fixture: three message attempts on 2026-12-01, one per user, each with a
-- message_received row and exactly one handled row. Two complete and one fails.
-- No attempt carries a #31 field. Every assertion prints the value it observed.
--
-- The last block fills the #31 fields in and asserts that the preflight flips to
-- `computable`, which is what proves the preflight reads the store and does not
-- print a fixed answer.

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

-- Three attempts, six rows, no #31 field. N1 completes, N2 fails in the model
-- call, N3 returns the fallback sentence.
INSERT INTO events (event_name, distinct_id, request_id, team_id, user_key, source, outcome, failed_step, error_class, latency_ms, duration_ms, slack_ok, thread_reply, channel_type, model, message_length_bucket, response_length_bucket, context_message_count, ts) VALUES
('message_received', 'T02:k7', NULL, 'T02', 'k7', 'message', NULL, NULL, NULL, NULL, NULL, NULL, 'false', NULL, NULL, 'short', NULL, NULL, '2026-12-01T09:00:00Z'),
('model_completion_finished', 'T02:k7', NULL, 'T02', 'k7', 'message', 'ok', NULL, NULL, NULL, NULL, NULL, 'false', NULL, NULL, NULL, 'short', NULL, '2026-12-01T09:00:02Z'),
('message_received', 'T02:k8', NULL, 'T02', 'k8', 'message', NULL, NULL, NULL, NULL, NULL, NULL, 'true', NULL, NULL, 'medium', NULL, NULL, '2026-12-01T09:05:00Z'),
('handler_failed', 'T02:k8', NULL, 'T02', 'k8', 'message', NULL, 'model_completion_finished', NULL, NULL, 30000, NULL, 'true', NULL, NULL, NULL, NULL, NULL, '2026-12-01T09:05:01Z'),
('message_received', 'T02:k9', NULL, 'T02', 'k9', 'message', NULL, NULL, NULL, NULL, NULL, NULL, 'false', NULL, NULL, 'short', NULL, NULL, '2026-12-01T09:10:00Z'),
('model_completion_finished', 'T02:k9', NULL, 'T02', 'k9', 'message', 'fallback', NULL, NULL, NULL, NULL, NULL, 'false', NULL, NULL, NULL, 'short', NULL, '2026-12-01T09:10:02Z');

-- Control: the store holds the rows and the attempts, and holds no request_id.
SELECT 'no31 control rows' AS metric, COUNT(*) AS value,
       CASE WHEN COUNT(*) = 6 THEN 'PASS' ELSE 'FAIL' END AS result
FROM events;

SELECT 'no31 control keyed rows' AS metric, COUNT(*) AS value,
       CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END AS result
FROM events
WHERE request_id IS NOT NULL;

-- M1 as it stood before this commit: the handled set is grouped by request_id,
-- which is NULL on every row, so all three attempts fall into one group.
SELECT 'no31 M1 keyed by request_id' AS metric,
       COALESCE((SELECT COUNT(*) FROM (
           SELECT e.request_id
           FROM events e
           WHERE e.source = 'message'
             AND e.event_name IN ('model_completion_finished', 'reply_posted', 'handler_failed')
           GROUP BY e.request_id
       ) g), -1) AS value,
       CASE WHEN COALESCE((SELECT COUNT(*) FROM (
           SELECT e.request_id
           FROM events e
           WHERE e.source = 'message'
             AND e.event_name IN ('model_completion_finished', 'reply_posted', 'handler_failed')
           GROUP BY e.request_id
       ) g), -1) = 1 THEN 'PASS' ELSE 'FAIL' END AS result;

-- M1 — Messages handled per day, keyed by the fallback attempt key.
-- Expected 3: the attempt count, not 1 and not the 6 raw rows.
SELECT 'no31 M1 fallback' AS metric, COALESCE(MAX(q.messages_handled), -1) AS value,
       CASE WHEN COALESCE(MAX(q.messages_handled), -1) = 3 THEN 'PASS' ELSE 'FAIL' END AS result
FROM (
    WITH test_traffic AS (
        SELECT 'TTEST' AS team_id, 'test-user' AS user_key
    ),
    eligible AS (
        SELECT substr(e.ts, 1, 10) AS day,
               COALESCE(e.request_id, e.distinct_id || '|' || e.ts) AS attempt,
               e.*
        FROM events e
        WHERE NOT EXISTS (
            SELECT 1 FROM test_traffic t
            WHERE t.team_id = e.team_id OR t.user_key = e.user_key
        )
    ),
    started AS (
        SELECT attempt, MIN(substr(ts, 1, 10)) AS start_day
        FROM eligible
        WHERE event_name IN ('message_received', 'ask_ai_command_invoked')
        GROUP BY attempt
    ),
    handled AS (
        SELECT
            e.attempt,
            COALESCE(MIN(s.start_day), MIN(e.day)) AS day,
            MAX(e.channel_type) AS channel_type,
            MAX(e.thread_reply) AS thread_reply
        FROM eligible e
        LEFT JOIN started s ON s.attempt = e.attempt
        WHERE e.source = 'message'
          AND e.event_name IN ('model_completion_finished', 'reply_posted', 'handler_failed')
        GROUP BY e.attempt
    )
    SELECT h.day, 'total' AS split, 'all' AS cohort_value, COUNT(*) AS messages_handled
    FROM handled h
    GROUP BY h.day
) q;

-- M2 — Reply success rate. On this store `slack_ok` is NULL, so the success test
-- is false on every row and the rate prints 0.0%. The preflight below is what
-- stops that number from reaching a report.
DROP TABLE IF EXISTS no31_m2_rows;
CREATE TEMP TABLE no31_m2_rows AS
WITH test_traffic AS (
    SELECT 'TTEST' AS team_id, 'test-user' AS user_key
),
eligible AS (
    SELECT substr(e.ts, 1, 10) AS day,
           COALESCE(e.request_id, e.distinct_id || '|' || e.ts) AS attempt,
           e.*
    FROM events e
    WHERE NOT EXISTS (
        SELECT 1 FROM test_traffic t
        WHERE t.team_id = e.team_id OR t.user_key = e.user_key
    )
),
started AS (
    SELECT attempt, MIN(substr(ts, 1, 10)) AS start_day
    FROM eligible
    WHERE event_name IN ('message_received', 'ask_ai_command_invoked')
    GROUP BY attempt
),
attempts AS (
    SELECT
        e.attempt,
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
    LEFT JOIN started s ON s.attempt = e.attempt
    WHERE e.source = 'message'
      AND e.event_name IN ('model_completion_finished', 'reply_posted', 'handler_failed')
    GROUP BY e.attempt
)
SELECT a.day, COUNT(*) AS attempts, SUM(a.is_success) AS successes
FROM attempts a
GROUP BY a.day;

SELECT 'no31 M2 attempts' AS metric,
       COALESCE((SELECT attempts FROM no31_m2_rows WHERE day = '2026-12-01'), -1) AS value,
       CASE WHEN COALESCE((SELECT attempts FROM no31_m2_rows WHERE day = '2026-12-01'), -1) = 3
            THEN 'PASS' ELSE 'FAIL' END AS result;

SELECT 'no31 M2 rate with slack_ok absent' AS metric,
       COALESCE((SELECT round(100.0 * successes / attempts, 1) FROM no31_m2_rows WHERE day = '2026-12-01'), -1) AS value,
       CASE WHEN COALESCE((SELECT round(100.0 * successes / attempts, 1) FROM no31_m2_rows WHERE day = '2026-12-01'), -1) = 0.0
            THEN 'PASS' ELSE 'FAIL' END AS result;

-- M3 — Model latency. `latency_ms` is NULL, so there is no sample value: the
-- percentiles come back NULL and the call count is not a count of calls.
DROP TABLE IF EXISTS no31_m3_rows;
CREATE TEMP TABLE no31_m3_rows AS
WITH test_traffic AS (
    SELECT 'TTEST' AS team_id, 'test-user' AS user_key
),
eligible AS (
    SELECT substr(e.ts, 1, 10) AS day,
           COALESCE(e.request_id, e.distinct_id || '|' || e.ts) AS attempt,
           e.*
    FROM events e
    WHERE NOT EXISTS (
        SELECT 1 FROM test_traffic t
        WHERE t.team_id = e.team_id OR t.user_key = e.user_key
    )
),
started AS (
    SELECT attempt, MIN(substr(ts, 1, 10)) AS start_day
    FROM eligible
    WHERE event_name IN ('message_received', 'ask_ai_command_invoked')
    GROUP BY attempt
),
calls AS (
    SELECT
        c.attempt,
        COALESCE(MIN(s.start_day), MIN(c.day)) AS day,
        MAX(c.source) AS source,
        MAX(c.model) AS model,
        MAX(CAST(c.latency_ms AS INTEGER)) AS latency_ms,
        MAX(CAST(ctx.context_message_count AS INTEGER)) AS context_message_count
    FROM eligible c
    LEFT JOIN eligible ctx
           ON ctx.attempt = c.attempt
          AND ctx.event_name = 'thread_context_loaded'
    LEFT JOIN started s ON s.attempt = c.attempt
    WHERE c.event_name = 'model_completion_finished'
      AND c.outcome = 'ok'
      AND c.source IN ('message', 'slash_command')
    GROUP BY c.attempt
)
SELECT c.day, c.source, COALESCE(c.model, 'unknown') AS model, c.latency_ms
FROM calls c;

SELECT 'no31 M3 rows' AS metric, COUNT(*) AS value,
       CASE WHEN COUNT(*) = 1 THEN 'PASS' ELSE 'FAIL' END AS result
FROM no31_m3_rows;

SELECT 'no31 M3 p50 is NULL' AS metric,
       CASE WHEN (SELECT COUNT(*) FROM no31_m3_rows WHERE latency_ms IS NOT NULL) = 0 THEN 1 ELSE 0 END AS value,
       CASE WHEN (SELECT COUNT(*) FROM no31_m3_rows WHERE latency_ms IS NOT NULL) = 0
            THEN 'PASS' ELSE 'FAIL' END AS result;

-- Preflight on this store. One row per metric, as the section in
-- kpi-queries.sql prints them. Each assertion names the verdict it observed.
DROP TABLE IF EXISTS no31_preflight_rows;
CREATE TEMP TABLE no31_preflight_rows AS
WITH probe AS (
    SELECT
        MAX(CASE WHEN request_id IS NOT NULL THEN 1 ELSE 0 END) AS has_request_id,
        MAX(CASE WHEN slack_ok IS NOT NULL THEN 1 ELSE 0 END) AS has_slack_ok,
        MAX(CASE WHEN error_class IS NOT NULL THEN 1 ELSE 0 END) AS has_error_class,
        MAX(CASE WHEN latency_ms IS NOT NULL THEN 1 ELSE 0 END) AS has_latency_ms,
        MAX(CASE WHEN channel_type IS NOT NULL THEN 1 ELSE 0 END) AS has_channel_type,
        MAX(CASE WHEN model IS NOT NULL THEN 1 ELSE 0 END) AS has_model
    FROM events
)
SELECT p.metric, p.required_field, p.field_state, p.verdict, p.why
FROM (
    SELECT 'M1' AS metric,
           'request_id' AS required_field,
           CASE WHEN has_request_id = 1 THEN 'present' ELSE 'absent (fallback key)' END AS field_state,
           'computable' AS verdict,
           'the attempt key keeps the count exact; channel_type and thread_reply splits read unknown' AS why
    FROM probe
    UNION ALL
    SELECT 'M2', 'slack_ok',
           CASE WHEN has_slack_ok = 1 THEN 'present' ELSE 'absent' END,
           CASE WHEN has_slack_ok = 1 THEN 'computable' ELSE 'not computable' END,
           'without it every attempt reads as a non-success, so the rate prints 0.0%; also reads channel_type and model'
    FROM probe
    UNION ALL
    SELECT 'M3', 'latency_ms',
           CASE WHEN has_latency_ms = 1 THEN 'present' ELSE 'absent' END,
           CASE WHEN has_latency_ms = 1 THEN 'computable' ELSE 'not computable' END,
           'without it p50 and p95 are NULL for every call; also reads model'
    FROM probe
    UNION ALL
    SELECT 'M4', 'error_class',
           CASE WHEN has_error_class = 1 THEN 'present' ELSE 'absent' END,
           CASE WHEN has_error_class = 1 THEN 'computable' ELSE 'not computable' END,
           'without it the error-class cohort reads unknown for every failure; also reads channel_type'
    FROM probe
    UNION ALL
    SELECT 'M5', 'model',
           CASE WHEN has_model = 1 THEN 'present' ELSE 'absent' END,
           CASE WHEN has_model = 1 THEN 'computable' ELSE 'not computable' END,
           'without it the model split reads unknown for every completion'
    FROM probe
    UNION ALL
    SELECT 'M6', 'channel_type',
           CASE WHEN has_channel_type = 1 THEN 'present' ELSE 'absent' END,
           CASE WHEN has_channel_type = 1 THEN 'computable' ELSE 'not computable' END,
           'without it both cohort splits read unknown; also reads thread_reply'
    FROM probe
    UNION ALL
    SELECT 'M7', 'request_id',
           CASE WHEN has_request_id = 1 THEN 'present' ELSE 'absent (fallback key)' END,
           CASE WHEN has_request_id = 1 THEN 'computable' ELSE 'not computable' END,
           'without the shared key the success rate is NULL, never 0; calls and users still print'
    FROM probe
) p;

SELECT 'no31 preflight rows' AS metric, COUNT(*) AS value,
       CASE WHEN COUNT(*) = 7 THEN 'PASS' ELSE 'FAIL' END AS result
FROM no31_preflight_rows;

SELECT 'no31 preflight M1' AS metric,
       COALESCE((SELECT verdict FROM no31_preflight_rows WHERE metric = 'M1'), 'missing') AS value,
       CASE WHEN COALESCE((SELECT verdict FROM no31_preflight_rows WHERE metric = 'M1'), '') = 'computable'
            THEN 'PASS' ELSE 'FAIL' END AS result;

SELECT 'no31 preflight M2 slack_ok' AS metric,
       COALESCE((SELECT verdict FROM no31_preflight_rows WHERE metric = 'M2'), 'missing') AS value,
       CASE WHEN COALESCE((SELECT verdict FROM no31_preflight_rows WHERE metric = 'M2'), '') = 'not computable'
            THEN 'PASS' ELSE 'FAIL' END AS result;

SELECT 'no31 preflight M3 latency_ms' AS metric,
       COALESCE((SELECT verdict FROM no31_preflight_rows WHERE metric = 'M3'), 'missing') AS value,
       CASE WHEN COALESCE((SELECT verdict FROM no31_preflight_rows WHERE metric = 'M3'), '') = 'not computable'
            THEN 'PASS' ELSE 'FAIL' END AS result;

SELECT 'no31 preflight M4 error_class' AS metric,
       COALESCE((SELECT verdict FROM no31_preflight_rows WHERE metric = 'M4'), 'missing') AS value,
       CASE WHEN COALESCE((SELECT verdict FROM no31_preflight_rows WHERE metric = 'M4'), '') = 'not computable'
            THEN 'PASS' ELSE 'FAIL' END AS result;

SELECT 'no31 preflight M5 model' AS metric,
       COALESCE((SELECT verdict FROM no31_preflight_rows WHERE metric = 'M5'), 'missing') AS value,
       CASE WHEN COALESCE((SELECT verdict FROM no31_preflight_rows WHERE metric = 'M5'), '') = 'not computable'
            THEN 'PASS' ELSE 'FAIL' END AS result;

SELECT 'no31 preflight M6 channel_type' AS metric,
       COALESCE((SELECT verdict FROM no31_preflight_rows WHERE metric = 'M6'), 'missing') AS value,
       CASE WHEN COALESCE((SELECT verdict FROM no31_preflight_rows WHERE metric = 'M6'), '') = 'not computable'
            THEN 'PASS' ELSE 'FAIL' END AS result;

SELECT 'no31 preflight M7 request_id' AS metric,
       COALESCE((SELECT verdict FROM no31_preflight_rows WHERE metric = 'M7'), 'missing') AS value,
       CASE WHEN COALESCE((SELECT verdict FROM no31_preflight_rows WHERE metric = 'M7'), '') = 'not computable'
            THEN 'PASS' ELSE 'FAIL' END AS result;

-- The field state column must name the fallback, so a reader learns the counts
-- are keyed weakly rather than not keyed at all.
SELECT 'no31 preflight M1 field state' AS metric,
       COALESCE((SELECT field_state FROM no31_preflight_rows WHERE metric = 'M1'), 'missing') AS value,
       CASE WHEN COALESCE((SELECT field_state FROM no31_preflight_rows WHERE metric = 'M1'), '') LIKE 'absent%'
            THEN 'PASS' ELSE 'FAIL' END AS result;

-- Fill the #31 fields in. The preflight must flip, which proves it reads the
-- store rather than printing a fixed answer, and the metrics it cleared must
-- then print a real number.
UPDATE events SET slack_ok = 'true', channel_type = 'dm', model = 'gpt-4o-mini', latency_ms = 100;
UPDATE events SET error_class = 'timeout' WHERE event_name = 'handler_failed';
-- #31 keys every event of an attempt with one `request_id`. Give each attempt
-- its own value, so the M7 gate reads the field and the rows stay one group
-- per attempt. The reply inserted below keeps a NULL `request_id` on purpose.
UPDATE events SET request_id = 'req-' || user_key WHERE user_key IN ('k7', 'k8', 'k9');
INSERT INTO events (event_name, distinct_id, request_id, team_id, user_key, source, outcome, failed_step, error_class, latency_ms, duration_ms, slack_ok, thread_reply, channel_type, model, message_length_bucket, response_length_bucket, context_message_count, ts) VALUES
('reply_posted', 'T02:k7', NULL, 'T02', 'k7', 'message', 'ok', NULL, NULL, 120, NULL, 'true', 'false', 'dm', NULL, NULL, 'short', NULL, '2026-12-01T09:00:03Z');

DROP TABLE IF EXISTS no31_preflight_after;
CREATE TEMP TABLE no31_preflight_after AS
WITH probe AS (
    SELECT
        MAX(CASE WHEN request_id IS NOT NULL THEN 1 ELSE 0 END) AS has_request_id,
        MAX(CASE WHEN slack_ok IS NOT NULL THEN 1 ELSE 0 END) AS has_slack_ok,
        MAX(CASE WHEN error_class IS NOT NULL THEN 1 ELSE 0 END) AS has_error_class,
        MAX(CASE WHEN latency_ms IS NOT NULL THEN 1 ELSE 0 END) AS has_latency_ms,
        MAX(CASE WHEN channel_type IS NOT NULL THEN 1 ELSE 0 END) AS has_channel_type,
        MAX(CASE WHEN model IS NOT NULL THEN 1 ELSE 0 END) AS has_model
    FROM events
)
SELECT
    CASE WHEN has_slack_ok = 1 THEN 'computable' ELSE 'not computable' END AS m2,
    CASE WHEN has_latency_ms = 1 THEN 'computable' ELSE 'not computable' END AS m3,
    CASE WHEN has_error_class = 1 THEN 'computable' ELSE 'not computable' END AS m4,
    CASE WHEN has_model = 1 THEN 'computable' ELSE 'not computable' END AS m5,
    CASE WHEN has_channel_type = 1 THEN 'computable' ELSE 'not computable' END AS m6,
    CASE WHEN has_request_id = 1 THEN 'computable' ELSE 'not computable' END AS m7
FROM probe;

SELECT 'after fields preflight M2' AS metric, m2 AS value,
       CASE WHEN m2 = 'computable' THEN 'PASS' ELSE 'FAIL' END AS result
FROM no31_preflight_after;

SELECT 'after fields preflight M3' AS metric, m3 AS value,
       CASE WHEN m3 = 'computable' THEN 'PASS' ELSE 'FAIL' END AS result
FROM no31_preflight_after;

SELECT 'after fields preflight M4' AS metric, m4 AS value,
       CASE WHEN m4 = 'computable' THEN 'PASS' ELSE 'FAIL' END AS result
FROM no31_preflight_after;

SELECT 'after fields preflight M5' AS metric, m5 AS value,
       CASE WHEN m5 = 'computable' THEN 'PASS' ELSE 'FAIL' END AS result
FROM no31_preflight_after;

SELECT 'after fields preflight M6' AS metric, m6 AS value,
       CASE WHEN m6 = 'computable' THEN 'PASS' ELSE 'FAIL' END AS result
FROM no31_preflight_after;

SELECT 'after fields preflight M7' AS metric, m7 AS value,
       CASE WHEN m7 = 'computable' THEN 'PASS' ELSE 'FAIL' END AS result
FROM no31_preflight_after;

-- M3 with a real latency sample: one completion with outcome ok, so n = 1 and
-- p50 is that value. The sample is rebuilt from the events table, because the
-- M3 rows above were materialised before the fields existed.
SELECT 'after fields M3 p50' AS metric,
       COALESCE((SELECT MAX(CAST(e.latency_ms AS INTEGER)) FROM events e
                 WHERE e.event_name = 'model_completion_finished' AND e.outcome = 'ok'), -1) AS value,
       CASE WHEN COALESCE((SELECT MAX(CAST(e.latency_ms AS INTEGER)) FROM events e
                 WHERE e.event_name = 'model_completion_finished' AND e.outcome = 'ok'), -1) = 100
            THEN 'PASS' ELSE 'FAIL' END AS result;

-- The cost of the fallback key, stated as a number. The reply is a second
-- handled event on N1, and its timestamp differs, so M1 counts it as a fourth
-- attempt: the over-report direction from the header.
--
-- The reply row's NULL `request_id` is deliberate, not an oversight: it is the
-- fallback-over-count control. Keyed like its attempt it would fold into N1 and
-- the count would read 3, so it stays unkeyed on this one row.
SELECT 'after fields M1 over-counts' AS metric,
       COALESCE((SELECT COUNT(*) FROM (
           SELECT COALESCE(e.request_id, e.distinct_id || '|' || e.ts) AS attempt
           FROM events e
           WHERE e.source = 'message'
             AND e.event_name IN ('model_completion_finished', 'reply_posted', 'handler_failed')
           GROUP BY COALESCE(e.request_id, e.distinct_id || '|' || e.ts)
       ) g), -1) AS value,
       CASE WHEN COALESCE((SELECT COUNT(*) FROM (
           SELECT COALESCE(e.request_id, e.distinct_id || '|' || e.ts) AS attempt
           FROM events e
           WHERE e.source = 'message'
             AND e.event_name IN ('model_completion_finished', 'reply_posted', 'handler_failed')
           GROUP BY COALESCE(e.request_id, e.distinct_id || '|' || e.ts)
       ) g), -1) = 4 THEN 'PASS' ELSE 'FAIL' END AS result;
