-- 02_weekly_user_activity.sql
-- Weekly (Monday-based) aggregates for user sessions and watch time.
-- This is a reusable, DuckDB-compatible aggregation table that other
-- downstream models (warning signals, churn risk) build on.

CREATE OR REPLACE TABLE weekly_user_activity AS
WITH session_weekly AS (
  -- Weekly session counts per user
  SELECT
    user_id,
    date_trunc('week', session_date)::DATE AS week_start,
    COUNT(*) AS sessions_count
  FROM sessions
  GROUP BY
    user_id,
    week_start
),
views_weekly AS (
  -- Weekly total minutes watched per user
  SELECT
    user_id,
    date_trunc('week', view_date)::DATE AS week_start,
    SUM(minutes_watched) AS minutes_watched
  FROM content_views
  GROUP BY
    user_id,
    week_start
),
combined AS (
  -- Full outer join so we keep weeks where users had only sessions
  -- or only content views. Missing metrics are filled with zero.
  SELECT
    COALESCE(s.user_id, v.user_id)       AS user_id,
    COALESCE(s.week_start, v.week_start) AS week_start,
    COALESCE(s.sessions_count, 0)        AS sessions_count,
    COALESCE(v.minutes_watched, 0)       AS minutes_watched
  FROM session_weekly s
  FULL OUTER JOIN views_weekly v
    ON s.user_id = v.user_id
   AND s.week_start = v.week_start
)
SELECT
  user_id,
  week_start,
  sessions_count,
  minutes_watched
FROM combined;

-- ------------------------------------------------------------
-- Sanity checks (run ad hoc while developing)
-- ------------------------------------------------------------
-- SELECT COUNT(*) FROM weekly_user_activity;
-- SELECT MIN(week_start), MAX(week_start) FROM weekly_user_activity;
-- SELECT *
-- FROM weekly_user_activity
-- ORDER BY week_start DESC, user_id
-- LIMIT 50;

-- 02_weekly_user_activity.sql
-- Weekly aggregates for sessions + minutes watched

CREATE OR REPLACE TABLE weekly_user_activity AS
WITH session_weekly AS (
  SELECT
    user_id,
    date_trunc('week', session_date)::DATE AS week_start,
    COUNT(*) AS sessions_count
  FROM sessions
  GROUP BY 1, 2
),
views_weekly AS (
  SELECT
    user_id,
    date_trunc('week', view_date)::DATE AS week_start,
    SUM(minutes_watched) AS minutes_watched
  FROM content_views
  GROUP BY 1, 2
),
combined AS (
  SELECT
    COALESCE(s.user_id, v.user_id) AS user_id,
    COALESCE(s.week_start, v.week_start) AS week_start,
    COALESCE(s.sessions_count, 0) AS sessions_count,
    COALESCE(v.minutes_watched, 0) AS minutes_watched
  FROM session_weekly s
  FULL OUTER JOIN views_weekly v
    ON s.user_id = v.user_id AND s.week_start = v.week_start
)
SELECT * FROM combined;
