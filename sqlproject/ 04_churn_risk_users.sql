-- 04_churn_risk_users.sql
-- Final scoring table for retention/CS teams

CREATE OR REPLACE TABLE churn_risk_users AS
WITH latest_week AS (
  SELECT MAX(week_start) AS max_week FROM churn_warning_signals
),
latest_signals AS (
  SELECT s.*
  FROM churn_warning_signals s
  JOIN latest_week lw ON s.week_start = lw.max_week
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

    (decline_streak_2w * 2)
    + (inactive_7d * 2)
    + (mins_drop_50pct * 1) AS risk_score
  FROM latest_signals
),
labeled AS (
  SELECT
    user_id,
    risk_score,
    CASE
      WHEN risk_score >= 4 THEN 'HIGH'
      WHEN risk_score >= 2 THEN 'MEDIUM'
      ELSE 'LOW'
    END AS risk_level
  FROM scored
),
last_active AS (
  SELECT user_id, MAX(session_date) AS last_active_date
  FROM sessions
  GROUP BY 1
),
reasoned AS (
  SELECT
    l.user_id,
    l.risk_level,
    l.risk_score,
    la.last_active_date,
    TRIM(BOTH ' + ' FROM
      CONCAT(
        CASE WHEN s.decline_streak_2w = 1 THEN 'decline_streak' ELSE '' END,
        CASE WHEN s.decline_streak_2w = 1 AND s.inactive_7d = 1 THEN ' + ' ELSE '' END,
        CASE WHEN s.inactive_7d = 1 THEN 'inactive_7d' ELSE '' END,
        CASE
          WHEN (s.decline_streak_2w = 1 OR s.inactive_7d = 1) AND s.mins_drop_50pct = 1
          THEN ' + ' ELSE ''
        END,
        CASE WHEN s.mins_drop_50pct = 1 THEN 'mins_drop_50pct' ELSE '' END
      )
    ) AS reason
  FROM labeled l
  JOIN churn_warning_signals s
    ON s.user_id = l.user_id
   AND s.week_start = (SELECT max_week FROM latest_week)
  LEFT JOIN last_active la USING (user_id)
)
SELECT * FROM reasoned
ORDER BY risk_score DESC, last_active_date ASC;
