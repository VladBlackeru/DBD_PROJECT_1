\set ON_ERROR_STOP on

BEGIN;

CREATE EXTENSION IF NOT EXISTS pg_cron;

SELECT cron.schedule_in_database(
    'pldb_daily_etl',
    '0 2 * * *',
    format('CALL processed.run_scheduled_etl(%L);', :'csv_path'),
    'programming_languages_db'
) AS job_id;

COMMIT;
