CREATE TABLE IF NOT EXISTS users (
  user_id INTEGER PRIMARY KEY,
  signup_date DATE,
  country VARCHAR
);

CREATE TABLE IF NOT EXISTS subscriptions (
  user_id INTEGER,
  plan_type VARCHAR,
  start_date DATE,
  end_date DATE,
  status VARCHAR
);

CREATE TABLE IF NOT EXISTS sessions (
  user_id INTEGER,
  session_date DATE
);

CREATE TABLE IF NOT EXISTS content_views (
  user_id INTEGER,
  view_date DATE,
  minutes_watched INTEGER
);
