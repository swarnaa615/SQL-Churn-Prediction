-- 03_warning_signals.sql
-- Binary warning flags and supporting metrics used for churn risk scoring.
-- This model:
--   * restricts to currently paying users
--   * computes week-over-week trends and rolling averages
--   * materializes interpretable warning features for downstream scoring

CREATE OR REPLACE TABLE churn_warning_signals AS
WITH paid_users AS (
  -- "Currently paying" = active subscription that has not yet ended.
  SELECT DISTINCT
    user_id
  FROM subscriptions
  WHERE status = 'active'
    AND (end_date IS NULL OR end_date > current_date)
),
wau AS (
  -- Weekly activity for paying users only
  SELECT
    w.*
  FROM weekly_user_activity w
  JOIN paid_users p USING (user_id)
),
with_lags AS (
  -- Add week-over-week lags and a 4-week trailing average of minutes watched.
  SELECT
    user_id,
    week_start,
    sessions_count,
    minutes_watched,
    LAG(sessions_count, 1) OVER (
      PARTITION BY user_id
      ORDER BY week_start
    ) AS sess_l1,
    LAG(sessions_count, 2) OVER (
      PARTITION BY user_id
      ORDER BY week_start
    ) AS sess_l2,
    LAG(minutes_watched, 1) OVER (
      PARTITION BY user_id
      ORDER BY week_start
    ) AS min_l1,
    AVG(minutes_watched) OVER (
      PARTITION BY user_id
      ORDER BY week_start
      ROWS BETWEEN 4 PRECEDING AND 1 PRECEDING
    ) AS mins_prev4_avg
  FROM wau
),
latest_activity AS (
  -- Latest known session date per user (across all time).
  -- Used to compute an "inactivity gap" vs today.
  SELECT
    user_id,
    MAX(session_date) AS last_session_date
  FROM sessions
  GROUP BY
    user_id
),
signals AS (
  SELECT
    w.user_id,
    w.week_start,
    w.sessions_count,
    w.minutes_watched,

    -- Rule 1: decline streak (2 consecutive drops vs prior weeks)
    CASE
      WHEN w.sess_l1 IS NOT NULL
       AND w.sess_l2 IS NOT NULL
       AND w.sessions_count < w.sess_l1
       AND w.sess_l1      < w.sess_l2
      THEN 1
      ELSE 0
    END AS decline_streak_2w,

    -- Rule 2: inactivity gap (no session for 7+ days from "today")
    CASE
      WHEN la.last_session_date IS NULL THEN 1
      WHEN date_diff('day', la.last_session_date, current_date) >= 7 THEN 1
      ELSE 0
    END AS inactive_7d,

    -- Rule 3: engagement collapse (>=50% drop vs previous 4-week avg)
    CASE
      WHEN w.mins_prev4_avg IS NULL OR w.mins_prev4_avg = 0 THEN 0
      WHEN w.minutes_watched < 0.5 * w.mins_prev4_avg THEN 1
      ELSE 0
    END AS mins_drop_50pct
  FROM with_lags w
  LEFT JOIN latest_activity la USING (user_id)
)
SELECT
  user_id,
  week_start,
  sessions_count,
  minutes_watched,
  decline_streak_2w,
  inactive_7d,
  mins_drop_50pct
FROM signals;

-- ------------------------------------------------------------
-- Sanity checks (run ad hoc while developing)
-- ------------------------------------------------------------
-- Basic row count
-- SELECT COUNT(*) FROM churn_warning_signals;
--
-- Time range and a quick activity sense-check
-- SELECT
--   MIN(week_start) AS min_week_start,
--   MAX(week_start) AS max_week_start,
--   AVG(sessions_count) AS avg_sessions_per_user_week,
--   AVG(minutes_watched) AS avg_minutes_per_user_week
-- FROM churn_warning_signals;
--
-- Distribution of warning flags
-- SELECT
--   decline_streak_2w,
--   inactive_7d,
--   mins_drop_50pct,
--   COUNT(*) AS row_count
-- FROM churn_warning_signals
-- GROUP BY 1, 2, 3
-- ORDER BY 1, 2, 3;
--
-- Recent weeks for a sample of users
-- SELECT *
-- FROM churn_warning_signals
-- ORDER BY week_start DESC, user_id
-- LIMIT 100;

-- 03_warning_signals.sql
-- Flags/metrics used for scoring churn risk

CREATE OR REPLACE TABLE churn_warning_signals AS
WITH paid_users AS (
  -- define "paying" as currently active subscription
  SELECT DISTINCT user_id
  FROM subscriptions
  WHERE status = 'active' AND end_date IS NULL
),
wau AS (
  SELECT w.*
  FROM weekly_user_activity w
  JOIN paid_users p USING (user_id)
),
with_lags AS (
  SELECT
    user_id,
    week_start,
    sessions_count,
    minutes_watched,
    LAG(sessions_count, 1) OVER (PARTITION BY user_id ORDER BY week_start) AS sess_l1,
    LAG(sessions_count, 2) OVER (PARTITION BY user_id ORDER BY week_start) AS sess_l2,
    LAG(minutes_watched, 1) OVER (PARTITION BY user_id ORDER BY week_start) AS min_l1,
    AVG(minutes_watched) OVER (
      PARTITION BY user_id
      ORDER BY week_start
      ROWS BETWEEN 4 PRECEDING AND 1 PRECEDING
    ) AS mins_prev4_avg
  FROM wau
),
latest_activity AS (
  SELECT
    user_id,
    MAX(session_date) AS last_session_date
  FROM sessions
  GROUP BY 1
),
signals AS (
  SELECT
    w.user_id,
    w.week_start,
    w.sessions_count,
    w.minutes_watched,

    -- Rule 1: decline streak (2 consecutive drops vs prior weeks)
    CASE
      WHEN w.sess_l1 IS NOT NULL AND w.sess_l2 IS NOT NULL
           AND w.sessions_count < w.sess_l1
           AND w.sess_l1 < w.sess_l2
      THEN 1 ELSE 0
    END AS decline_streak_2w,

    -- Rule 2: inactivity gap (no session for 7+ days from "today")
    CASE
      WHEN la.last_session_date IS NULL THEN 1
      WHEN date_diff('day', la.last_session_date, current_date) >= 7 THEN 1
      ELSE 0
    END AS inactive_7d,

    -- Rule 3: engagement collapse (>=50% drop vs previous 4-week avg)
    CASE
      WHEN w.mins_prev4_avg IS NULL OR w.mins_prev4_avg = 0 THEN 0
      WHEN w.minutes_watched < 0.5 * w.mins_prev4_avg THEN 1
      ELSE 0
    END AS mins_drop_50pct
  FROM with_lags w
  LEFT JOIN latest_activity la USING (user_id)
)
SELECT * FROM signals;
