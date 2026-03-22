## Churn Early-Warning System (DuckDB SQL)

This project builds a **churn early-warning system** on top of synthetic subscription and engagement data, using **DuckDB SQL only**. The goal is not to perfectly predict churn, but to surface **actionable leading indicators** that a currently paying user might be at risk of cancelling soon.

The pipeline is intentionally simple, deterministic, and **rerunnable** via `CREATE OR REPLACE TABLE` statements.

---

### Business Problem

Subscription businesses need to understand **which active users are starting to disengage** before they churn. Waiting until a user has already cancelled (or gone completely dark) is too late; instead, a retention team needs:

- **Early warning signals** that a user is trending in the wrong direction
- A **prioritized list of risky users** to target with outreach, offers, and product nudges
- Signals that are **interpretable**, not a black-box score

This project produces that early-warning view at a **weekly grain**, restricted to **currently paying users**.

---

### Data Model Overview

Raw tables (created in `00_create_raw_tables.sql` and populated by `01_insert_synthetic_data.sql`):

- **`users`**: user profile  
  - `user_id`, `signup_date`, `country`

- **`subscriptions`**: subscription lifecycle  
  - `user_id`, `plan_type`, `start_date`, `end_date`, `status`

- **`sessions`**: app / site sessions  
  - `user_id`, `session_date`

- **`content_views`**: content consumption  
  - `user_id`, `view_date`, `minutes_watched`

Analytical tables:

- **`weekly_user_activity`** (`02_weekly_user_activity.sql`)  
  Weekly rollup of **sessions** and **minutes watched** per user.

- **`churn_warning_signals`** (`03_warning_signals.sql`)  
  Per-user, per-week **binary flags** capturing concerning patterns:
  declining sessions, inactivity gaps, and engagement collapse.

- **`churn_risk_users`** (`04_churn_risk_users.sql`)  
  Per-user, per-week **churn risk score and level**, composed from the warning signals.

All analytical tables are defined with **`CREATE OR REPLACE TABLE`** so they can be safely rebuilt.

---

### Weekly Activity Logic (`weekly_user_activity`)

File: `02_weekly_user_activity.sql`

Grain: **`(user_id, week_start)`** where `week_start` is `DATE_TRUNC('week', ...)::DATE` (Monday-based in DuckDB).

Sources:

- `sessions` → weekly session counts
- `content_views` → weekly minutes watched

Key points:

- Uses a **full outer join** between weekly sessions and weekly views so weeks with only sessions or only views are still represented.
- Missing metrics are filled as **zero**, not `NULL`, for easier downstream logic.
- This table contains **all users**, regardless of subscription status. Filtering to **currently paying** users is handled later in `churn_warning_signals`.

Example sanity checks (in the SQL file, commented out):

- Row counts
- Min / max `week_start`
- Sample recent weeks ordered by `week_start DESC, user_id`

---

### Warning Signal Logic (`churn_warning_signals`)

File: `03_warning_signals.sql`

Grain: **`(user_id, week_start)`** for **currently paying users only**.

#### 1. Currently paying users

Definition:

- `status = 'active'`
- `end_date IS NULL OR end_date > current_date`

Only users meeting this definition are brought into `churn_warning_signals`. This ensures the system is an **early-warning layer** on active revenue, not a post-mortem churn label.

#### 2. Features engineered

From `weekly_user_activity` (for paid users):

- `sessions_count` (weekly session count)
- `minutes_watched` (weekly total minutes watched)

Window functions:

- `LAG(sessions_count, 1)` as `sess_l1` (1-week lag)
- `LAG(sessions_count, 2)` as `sess_l2` (2-week lag)
- `AVG(minutes_watched)` over **4 preceding weeks (1–4 weeks ago)** as `mins_prev4_avg`
- Latest **raw session date** per user (`last_session_date`) for inactivity checks

#### 3. Warning signals (business rules)

All signals are **binary flags (0/1)**:

- **Decline streak** (`decline_streak_2w`)  
  - `1` if the user has **two consecutive weekly drops** in session count:  
    \( \text{sessions\_count} < \text{sess\_l1} < \text{sess\_l2} \)  
  - Else `0`.

- **Inactivity gap** (`inactive_7d`)  
  - `1` if **no session for 7+ days** as of `current_date`:  
    - `last_session_date IS NULL`, or  
    - `DATE_DIFF('day', last_session_date, current_date) >= 7`
  - Else `0`.

- **Engagement collapse** (`mins_drop_50pct`)  
  - `1` if the current week’s minutes watched is **< 50% of the 4-week trailing average**:  
    \( \text{minutes\_watched} < 0.5 \times \text{mins\_prev4\_avg} \)  
  - Only computed when `mins_prev4_avg` is non-null and > 0; otherwise `0`.

The output table exposes both the **raw metrics** and the **flags** so analysts can audit why a user was flagged.

---

### Scoring Methodology (`churn_risk_users`)

File: `04_churn_risk_users.sql`

Grain: **`(user_id, week_start)`** for currently paying users, with a **points-based churn risk score** and discrete risk level.

Inputs (from `churn_warning_signals`):

- `decline_streak_2w` (0/1)
- `inactive_7d` (0/1)
- `mins_drop_50pct` (0/1)

Scoring rules:

- **Decline streak (2w)** → **+2 points**
- **Inactive 7+ days** → **+2 points**
- **Minutes drop ≥50% vs 4-week average** → **+1 point**

Risk score:

\[
\text{risk\_score} =
  2 \times \text{decline\_streak\_2w} +
  2 \times \text{inactive\_7d} +
  1 \times \text{mins\_drop\_50pct}
\]

Risk levels:

- **0–1** → `LOW`
- **2–3** → `MEDIUM`
- **4+** → `HIGH`

The final `churn_risk_users` table therefore provides:

- User ID and week
- Core engagement metrics (sessions and minutes)
- Individual warning flags
- A simple, interpretable **risk score and level**

---

### How a Retention Team Would Use This Table

In practice, a lifecycle marketing or retention team could:

- **Weekly prioritization**  
  - Each week, filter `churn_risk_users` to the **latest `week_start`** and `risk_level = 'HIGH'` to get a ranked list of at-risk accounts.

- **Targeted campaigns**  
  - For **`inactive_7d = 1`**: send **reactivation** emails/pushes highlighting new content or features.
  - For **`decline_streak_2w = 1` but `inactive_7d = 0`**: consider **product education** or subtle nudges, as these users are sliding but not gone.
  - For **`mins_drop_50pct = 1`**: test personalized content recommendations or plan/price messaging.

- **Experimentation and monitoring**
  - Use `risk_score` as a **segmenting variable** in A/B tests (e.g., test different offers for high-risk vs medium-risk cohorts).
  - Track the **share of active users by risk_level** over time as a leading indicator of future churn.

- **Analyst workflows**
  - Join `churn_risk_users` back to `users` and `subscriptions` for **country**, **plan type**, and **tenure** breakdowns.
  - Investigate outliers by inspecting raw flags and underlying weekly metrics.

---

### Running the Pipeline

Assuming you are in the `sqlproject/` directory and using DuckDB CLI or a client:

1. **Create raw tables**

   ```sql
   .open churn.duckdb;
   .read 00_create_raw_tables.sql;
   ```

2. **Generate synthetic data**

   ```sql
   .read 01_insert_synthetic_data.sql;
   ```

3. **Build weekly activity**

   ```sql
   .read sqlproject/02_weekly_user_activity.sql;
   ```

4. **Build warning signals**

   ```sql
   .read sqlproject/03_warning_signals.sql;
   ```

5. **Build churn risk scores**

   ```sql
   .read sqlproject/04_churn_risk_users.sql;
   ```

Because each analytical table uses **`CREATE OR REPLACE TABLE`**, you can safely re-run these scripts after logic changes without manual cleanup.

---

### How I’d Explain This in an Interview

> I built a **DuckDB-based churn early-warning system** on top of synthetic subscription data. The core idea was to focus on **currently paying users** and surface **interpretable warning signals** at a weekly grain, rather than predicting churn as a one-shot label.
>
> The pipeline is broken into three layers: a **weekly engagement rollup** (`weekly_user_activity`), a **warning-features layer** (`churn_warning_signals`) that captures decline streaks, inactivity gaps, and engagement collapses via window functions, and finally a **scoring layer** (`churn_risk_users`) that combines these into a simple points-based risk score and LOW/MEDIUM/HIGH tiers.
>
> Everything is implemented in **pure SQL with `CREATE OR REPLACE TABLE`**, making it rerunnable and easy to port to a production warehouse. I also added **sanity-check queries** in each file, and I designed the features so that a retention marketer can **see exactly why** a user is high risk (which rule fired) and plug that directly into campaigns and experiments.

