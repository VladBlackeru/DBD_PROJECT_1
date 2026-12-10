# Programming Languages ETL Pipeline

This project loads the public [Programming Language Database CSV](https://www.kaggle.com/datasets/sujaykapadnis/programming-language-database) into PostgreSQL. The supplied snapshot contains 4,818 records and 353 columns. The ETL selects 30 fields and transforms them into a relational schema. The scheduled job runs daily at 02:00 Bucharest time.

## Files for submission

- [Current project report](docs/project_report.pdf) and [original report](docs/project_report-1.pdf)
- [DDL.sql](sql/DDL.sql) creates the staging and processed schemas, keys, and indexes.
- [DML.sql](sql/DML.sql) seeds the feature and link-type lookups.
- [ETL.sql](sql/ETL.sql) defines the conversions and transformation.
- [LOAD_CSV.sql](sql/LOAD_CSV.sql) defines the server-side CSV loader and the scheduled pipeline procedure.
- [run_all.sql](sql/run_all.sql) runs those four setup scripts in order.
- [SCHEDULE_ETL.sql](sql/SCHEDULE_ETL.sql) enables pg_cron and creates the scheduled job.

## 1. Install and configure PostgreSQL on macOS

1. Install [Postgres.app with PostgreSQL 18](https://postgresapp.com/downloads.html). Open it and click **Initialize** if the server is new.
2. Install the matching [pg_cron package for PostgreSQL 18](https://postgresapp.com/extensions/).
3. In Postgres.app, open **Server Settings → Config File → Show** and open the revealed file, `postgresql.conf`. With the default data directory, you can also open it in Terminal:

   ~~~sh
   open -a TextEdit "$HOME/Library/Application Support/Postgres/var-18/postgresql.conf"
   ~~~

4. At the bottom of the file, below **Add settings for extensions here**, add:

   ~~~ini
   shared_preload_libraries = 'pg_cron'
   cron.timezone = 'Europe/Bucharest'
   cron.use_background_workers = on
   ~~~

   If there is already an active `shared_preload_libraries` setting, add `pg_cron` to its comma-separated list. Leave the commented example in place.

5. Save, then click **Stop** and **Start** in Postgres.app. Allow the local Terminal connection if Postgres.app prompts for permission.

## 2. Create the project database and register the job

From the repository root in Terminal, run the following using the local PostgreSQL superuser created by Postgres.app:

~~~sh
export PATH="/Applications/Postgres.app/Contents/Versions/18/bin:$PATH"

createdb programming_languages_db
psql -d programming_languages_db -v ON_ERROR_STOP=1 -f sql/run_all.sql
psql -d postgres -v csv_path="$PWD/data/pldb.csv" -f sql/SCHEDULE_ETL.sql
~~~

If `programming_languages_db` already exists, skip `createdb`. Use `postgres` for the schedule script unless you configured a different `cron.database_name`. The script creates the extension, so a separate `CREATE EXTENSION` command is unnecessary. Rerunning the registration with the same database role updates the same named job.

The CSV path must be absolute and readable by the operating-system account running PostgreSQL. PostgreSQL must be running and the Mac awake at the scheduled time. Terminal can be closed.

## 3. Run and demonstrate the ETL

### Show a scheduled run

Run both commands from Terminal. If you opened a new Terminal, set the PATH again using the first command in step 2.

~~~sh
psql -d postgres -c "
SELECT j.jobname, j.schedule, j.active, r.start_time, r.end_time,
       r.status, r.return_message
FROM cron.job AS j
LEFT JOIN cron.job_run_details AS r USING (jobid)
WHERE j.jobname = 'pldb_daily_etl'
ORDER BY r.runid DESC
LIMIT 5;"

psql -d programming_languages_db -c "
SELECT batch_id, status, rows_read, started_at, finished_at, error_message,
       (SELECT count(*) FROM processed.programming_languages) AS processed_records
FROM staging.etl_batches
ORDER BY started_at DESC
LIMIT 5;"
~~~

The demonstration is successful when the scheduler shows **succeeded** and the batch from the same time window shows **PROCESSED**, with **4,818** rows read and **4,818** processed records for the supplied snapshot. On 10 December 2026, the scheduler-triggered test started at 22:21:50 Bucharest time, completed successfully at 22:21:52, and processed all 4,818 records. The daily schedule was restored afterward.

### Trigger a live scheduler demo

To demonstrate it without waiting for 02:00, briefly set the job to run every five seconds:

~~~sh
psql -d postgres -c "
SELECT cron.alter_job(jobid, schedule := '5 seconds')
FROM cron.job
WHERE jobname = 'pldb_daily_etl';"
~~~

Repeat the verification queries until you see a new run, then immediately restore the daily schedule to avoid repeated imports:

~~~sh
psql -d postgres -c "
SELECT cron.alter_job(jobid, schedule := '0 2 * * *')
FROM cron.job
WHERE jobname = 'pldb_daily_etl';"
~~~

Run the scheduler query again to confirm the daily schedule and `active = true`.

### Run manually for debugging

From the repository root, run the same ETL procedure directly:

~~~sh
psql -d programming_languages_db -v ON_ERROR_STOP=1 \
  -v csv_path="$PWD/data/pldb.csv" <<'SQL'
CALL processed.run_scheduled_etl(:'csv_path');
SQL
~~~

This creates a batch in the project database. Only a scheduler-triggered run creates an entry in the pg_cron run history.

## Schema and workflow

1. PostgreSQL copies all 353 source fields into `staging.pldb_csv_full` and checks the positions of the 30 selected headers. It copies those fields as text to `staging.language_raw`, which is keyed by batch ID and source row number. `staging.etl_batches` records each committed load and processing status.
2. The transformation trims fields, safely casts numbers and booleans, and inserts or updates `processed.programming_languages` by the unique source `pldb_id`. Creators, countries, features, link types, and GitHub repositories use lookup and relationship tables. Wikipedia metadata stays per language because shared URLs sometimes have different or missing metadata.
3. PostgreSQL runs the load and transformation for the same batch in one transaction. A failure rolls back the transaction and appears in `cron.job_run_details`. The next run reads the configured local CSV again.

Country and creator lists are split using known source delimiters. Labels such as **USA** and **United States** remain distinct. The schedule reimports the current local snapshot, so a new source release must be downloaded and placed at the configured path separately.

## Optional compatibility commands

The project uses pg_cron. On a system set up for pgAgent, enable its extension in the pgAgent maintenance database. Create a daily SQL step in `programming_languages_db` that calls `processed.run_scheduled_etl` with the server-side CSV path. Use one scheduler per database.

For the legacy Python loader, install its dependency and set the connection settings for your PostgreSQL server. The examples below use PowerShell:

~~~powershell
python -m pip install -r requirements.txt
$env:DB_HOST = "localhost"
$env:DB_PORT = "5432"
$env:DB_NAME = "programming_languages_db"
$env:DB_USER = "postgres"
$env:DB_PASSWORD = "your-password"
python python/run_etl_manual.py
~~~

Set `PLDB_CSV` for an alternate file in the end-to-end Python runner. For a staging-only load, use `python python/load_data.py --csv "C:\path\to\pldb.csv"` and then `CALL processed.process_pending_batch();` to transform the next pending batch. For a failed legacy batch with intact staging rows, fix the cause, set that batch's status back to **LOADED**, and call the pending-batch procedure again. Scheduled SQL runs roll back on failure, so fix the cause and let the job run again.

The Windows Task Scheduler helper runs the Python route as the signed-in user. To create or remove the Windows task, respectively:

~~~powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File ".\schedule_etl.ps1" -Time "02:00"
~~~

~~~powershell
Unregister-ScheduledTask -TaskName "PLDB_Daily_ETL" -Confirm:$false
~~~

<details>
<summary>Additional database checks</summary>

Run these queries in `programming_languages_db` after a batch is processed.

~~~sql
-- 1. Staging and processed row counts.
SELECT
    (SELECT rows_read FROM staging.etl_batches ORDER BY started_at DESC LIMIT 1) AS latest_batch_rows,
    (SELECT COUNT(*) FROM staging.language_raw) AS total_staging_rows_all_batches,
    (SELECT COUNT(DISTINCT pldb_id) FROM processed.programming_languages) AS processed_languages,
    (SELECT COUNT(*) FROM processed.language_types) AS language_types,
    (SELECT COUNT(*) FROM processed.countries) AS countries,
    (SELECT COUNT(*) FROM processed.language_countries) AS language_country_links,
    (SELECT COUNT(*) FROM processed.language_features) AS language_feature_facts,
    (SELECT COUNT(*) FROM processed.github_repositories) AS github_repositories,
    (SELECT COUNT(*) FROM processed.language_wikipedia) AS wikipedia_profiles;

-- 2. Latest load/ETL batches.
SELECT batch_id, source_file, started_at, finished_at, status, rows_read, error_message
FROM staging.etl_batches
ORDER BY started_at DESC
LIMIT 10;

-- 3. Check primary business-key uniqueness (expected: no rows).
SELECT pldb_id, COUNT(*)
FROM processed.programming_languages
GROUP BY pldb_id
HAVING COUNT(*) > 1;

-- 4. Check missing required identifiers/titles (expected: no rows).
SELECT *
FROM processed.programming_languages
WHERE pldb_id IS NULL OR BTRIM(pldb_id) = ''
   OR title IS NULL OR BTRIM(title) = '';

-- 5. Sample joined report.
SELECT
    l.pldb_id,
    l.title,
    t.type_code,
    l.appeared_year,
    (SELECT STRING_AGG(c.country_name, ', ' ORDER BY c.country_name)
     FROM processed.language_countries lc
     JOIN processed.countries c ON c.country_id = lc.country_id
     WHERE lc.language_id = l.language_id) AS countries,
    l.global_rank,
    l.number_of_users,
    gr.repository_url,
    gr.stars AS github_stars,
    lw.daily_page_views
FROM processed.programming_languages l
LEFT JOIN processed.language_types t ON t.type_id = l.type_id
LEFT JOIN processed.language_github_repositories lgr ON lgr.language_id = l.language_id
LEFT JOIN processed.github_repositories gr ON gr.repository_id = lgr.repository_id
LEFT JOIN processed.language_wikipedia lw ON lw.language_id = l.language_id
ORDER BY l.global_rank
LIMIT 25;

-- 6. Count absent values in selected source fields after transformation.
SELECT
    COUNT(*) FILTER (WHERE language_rank IS NULL) AS missing_language_rank,
    COUNT(*) FILTER (WHERE number_of_users IS NULL) AS missing_number_of_users,
    COUNT(*) FILTER (WHERE NOT EXISTS (
        SELECT 1 FROM processed.language_countries lc
        WHERE lc.language_id = l.language_id
    )) AS languages_without_country_links,
    COUNT(*) FILTER (WHERE NOT EXISTS (
        SELECT 1 FROM processed.language_creators lc
        WHERE lc.language_id = l.language_id
    )) AS languages_without_creator_rows,
    COUNT(*) FILTER (WHERE is_open_source IS NULL) AS missing_open_source_status
FROM processed.programming_languages l;

-- 7. Check foreign-key relationships (these queries should return zero rows).
SELECT l.language_id
FROM processed.programming_languages l
LEFT JOIN processed.language_types t ON t.type_id = l.type_id
WHERE l.type_id IS NOT NULL AND t.type_id IS NULL;

SELECT lgr.language_id
FROM processed.language_github_repositories lgr
LEFT JOIN processed.programming_languages l ON l.language_id = lgr.language_id
LEFT JOIN processed.github_repositories r ON r.repository_id = lgr.repository_id
WHERE l.language_id IS NULL OR r.repository_id IS NULL;

-- 8. Selected language-feature values.
SELECT l.title, f.feature_code, lf.feature_value
FROM processed.language_features lf
JOIN processed.programming_languages l ON l.language_id = lf.language_id
JOIN processed.features f ON f.feature_id = lf.feature_id
ORDER BY l.title, f.feature_code
LIMIT 40;


-- Run inside programming_languages_db to inspect processed objects:
SELECT table_schema, table_name
FROM information_schema.tables
WHERE table_schema IN ('staging', 'processed')
ORDER BY table_schema, table_name;
~~~

</details>
