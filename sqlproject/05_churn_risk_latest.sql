-- 04_churn_risk_users.sql
-- Per-user, per-week churn early-warning scores for currently paying users.
-- Scoring rules (business-approved):
--   * Decline streak (2 consecutive weekly session drops)  -> +2 points
--   * Inactive 7+ days (no sessions in last 7 days)       -> +2 points
--   * Minutes drop >=50% vs 4-week trailing avg           -> +1 point
-- Risk levels:
--   * 0–1  -> LOW
--   * 2–3  -> MEDIUM
--   * 4+   -> HIGH

CREATE OR REPLACE TABLE churn_risk_users AS
WITH base AS (
  -- Start from precomputed warning flags
  SELECT
    user_id,
    week_start,
    sessions_count,
    minutes_watched,
    decline_streak_2w,
    inactive_7d,
    mins_drop_50pct
  FROM churn_warning_signals
),
scored AS (
  SELECT
    user_id,
    week_start,
    sessions_count,
    minutes_watched,
    decline_streak_2w,
    inactive_7d,
    mins_drop_50pct,

    -- Points-based score according to business rules
    (decline_streak_2w * 2)
    + (inactive_7d       * 2)
    + (mins_drop_50pct   * 1) AS risk_score,

    CASE
      WHEN (decline_streak_2w * 2)
         + (inactive_7d       * 2)
         + (mins_drop_50pct   * 1) >= 4
        THEN 'HIGH'
      WHEN (decline_streak_2w * 2)
         + (inactive_7d       * 2)
         + (mins_drop_50pct   * 1) BETWEEN 2 AND 3
        THEN 'MEDIUM'
      ELSE 'LOW'
    END AS risk_level
  FROM base
)
SELECT
  user_id,
  week_start,
  sessions_count,
  minutes_watched,
  decline_streak_2w,
  inactive_7d,
  mins_drop_50pct,
  risk_score,
  risk_level
FROM scored;

-- ------------------------------------------------------------
-- Sanity checks (run ad hoc while developing)
-- ------------------------------------------------------------
-- Basic row count
-- SELECT COUNT(*) FROM churn_risk_users;
--
-- Risk level distribution
-- SELECT
--   risk_level,
--   COUNT(*) AS row_count
-- FROM churn_risk_users
-- GROUP BY 1
-- ORDER BY 1;
--
-- Top high-risk users in the most recent full week
-- WITH latest_week AS (
--   SELECT MAX(week_start) AS max_week_start FROM churn_risk_users
-- )
-- SELECT c.*
-- FROM churn_risk_users c
-- JOIN latest_week lw
--   ON c.week_start = lw.max_week_start
-- WHERE c.risk_level = 'HIGH'
-- ORDER BY c.risk_score DESC, c.user_id
-- LIMIT 50;

