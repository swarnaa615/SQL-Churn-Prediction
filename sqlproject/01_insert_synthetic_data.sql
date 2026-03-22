-- ============================================================
-- Synthetic data generator for churn early-warning project
-- DuckDB-compatible, rerunnable
-- ============================================================

-- Make script rerunnable
DELETE FROM content_views;
DELETE FROM sessions;
DELETE FROM subscriptions;
DELETE FROM users;

-- ------------------------------------------------------------
-- Params
-- ------------------------------------------------------------
CREATE OR REPLACE TEMP TABLE params AS
SELECT
  current_date AS today,
  (current_date - INTERVAL '6 months')::DATE AS start_date;

-- ------------------------------------------------------------
-- USERS (500)
-- ------------------------------------------------------------
CREATE OR REPLACE TEMP TABLE users_generated AS
SELECT
  user_id,
  (
    (SELECT start_date FROM params)
    + CAST(random() * date_diff('day', (SELECT start_date FROM params), (SELECT today FROM params)) AS INTEGER)
  )::DATE AS signup_date,
  CASE
    WHEN random() < 0.40 THEN 'US'
    WHEN random() < 0.60 THEN 'UK'
    WHEN random() < 0.90 THEN 'IN'
    ELSE 'DE'
  END AS country
FROM range(1, 501) t(user_id);

-- ------------------------------------------------------------
-- SUBSCRIPTIONS (~70% users, 40% of those cancelled)
-- ------------------------------------------------------------
CREATE OR REPLACE TEMP TABLE subscriptions_generated AS
WITH subs_base AS (
  SELECT
    u.user_id,
    u.signup_date,
    random() AS r_sub,
    random() AS r_plan,
    random() AS r_cancel
  FROM users_generated u
),
subs_chosen AS (
  SELECT *
  FROM subs_base
  WHERE r_sub < 0.7
),
sub_dates AS (
  SELECT
    user_id,
    CASE WHEN r_plan < 0.75 THEN 'monthly' ELSE 'yearly' END AS plan_type,
    (
      signup_date
      + CAST(random() * GREATEST(1, date_diff('day', signup_date, (SELECT today FROM params))) AS INTEGER)
    )::DATE AS start_date,
    r_cancel
  FROM subs_chosen
)
SELECT
  user_id,
  plan_type,
  start_date,
  CASE
    WHEN r_cancel < 0.4 THEN
      (
        start_date
        + CAST(random() * GREATEST(1, date_diff('day', start_date, (SELECT today FROM params))) AS INTEGER)
      )::DATE
    ELSE NULL
  END AS end_date,
  CASE WHEN r_cancel < 0.4 THEN 'cancelled' ELSE 'active' END AS status
FROM sub_dates;

-- ------------------------------------------------------------
-- USER ACTIVITY PROFILE (drives sessions + views)
-- ------------------------------------------------------------
CREATE OR REPLACE TEMP TABLE user_activity AS
SELECT
  u.user_id,
  u.signup_date,
  u.country,
  s.plan_type,
  s.start_date AS sub_start_date,
  s.end_date   AS sub_end_date,
  s.status     AS sub_status,
  CASE WHEN s.user_id IS NOT NULL THEN 1 ELSE 0 END AS has_subscription,
  2 + FLOOR(random() * 5) AS sub_weekly_sessions,     -- 2–6
  FLOOR(random() * 3)     AS non_sub_weekly_sessions  -- 0–2
FROM users_generated u
LEFT JOIN subscriptions_generated s USING (user_id);

-- ------------------------------------------------------------
-- USER DAILY CALENDAR (last 6 months)
-- ------------------------------------------------------------
CREATE OR REPLACE TEMP TABLE user_daily AS
SELECT
  ua.*,
  gs.generate_series::DATE AS activity_date
FROM user_activity ua
CROSS JOIN (
  SELECT generate_series AS generate_series
  FROM generate_series(
    (SELECT start_date FROM params)::TIMESTAMP,
    (SELECT today FROM params)::TIMESTAMP,
    INTERVAL '1 day'
  )
) gs;

-- ------------------------------------------------------------
-- SESSIONS (decline in last 28 days before cancellation)
-- ------------------------------------------------------------
CREATE OR REPLACE TEMP TABLE sessions_generated AS
WITH daily_sessions AS (
  SELECT
    user_id,
    activity_date AS session_date,
    CASE
      WHEN has_subscription = 1
           AND sub_start_date IS NOT NULL
           AND activity_date >= sub_start_date
           AND (sub_end_date IS NULL OR activity_date <= sub_end_date)
      THEN
        CASE
          WHEN sub_status = 'cancelled'
               AND sub_end_date IS NOT NULL
               AND date_diff('day', activity_date, sub_end_date) BETWEEN 0 AND 28
          THEN sub_weekly_sessions * 0.2
          ELSE sub_weekly_sessions
        END
      ELSE non_sub_weekly_sessions
    END AS effective_weekly_sessions
  FROM user_daily
),
session_counts AS (
  SELECT
    user_id,
    session_date,
    CASE
      WHEN effective_weekly_sessions <= 0 THEN 0
      ELSE
        CASE
          WHEN random() < LEAST(0.95, effective_weekly_sessions / 7.0)
          THEN 1 + FLOOR(random() * 3)  -- 1–3 sessions on active day
          ELSE 0
        END
    END AS sessions_per_day
  FROM daily_sessions
)
SELECT
  sc.user_id,
  sc.session_date
FROM session_counts sc
JOIN range(1, 4) g(n)   -- 1..3
  ON g.n <= sc.sessions_per_day;

-- ------------------------------------------------------------
-- CONTENT VIEWS (one per session, minutes tied to engagement)
-- ------------------------------------------------------------
CREATE OR REPLACE TEMP TABLE content_views_generated AS
SELECT
  s.user_id,
  s.session_date AS view_date,
  CAST(
    (5 + random() * 55) *
    CASE
      WHEN ua.has_subscription = 1
           AND ua.sub_start_date IS NOT NULL
           AND s.session_date >= ua.sub_start_date
           AND (ua.sub_end_date IS NULL OR s.session_date <= ua.sub_end_date)
      THEN
        CASE
          WHEN ua.sub_status = 'cancelled'
               AND ua.sub_end_date IS NOT NULL
               AND date_diff('day', s.session_date, ua.sub_end_date) BETWEEN 0 AND 28
          THEN 0.3
          ELSE 1.2
        END
      ELSE 0.6
    END
  AS INTEGER) AS minutes_watched
FROM sessions_generated s
JOIN user_activity ua USING (user_id);

-- ------------------------------------------------------------
-- FINAL INSERTS
-- ------------------------------------------------------------
INSERT INTO users (user_id, signup_date, country)
SELECT user_id, signup_date, country
FROM users_generated
ORDER BY user_id;

INSERT INTO subscriptions (user_id, plan_type, start_date, end_date, status)
SELECT user_id, plan_type, start_date, end_date, status
FROM subscriptions_generated
ORDER BY user_id, start_date;

INSERT INTO sessions (user_id, session_date)
SELECT user_id, session_date
FROM sessions_generated
ORDER BY user_id, session_date;

INSERT INTO content_views (user_id, view_date, minutes_watched)
SELECT user_id, view_date, minutes_watched
FROM content_views_generated
ORDER BY user_id, view_date;

