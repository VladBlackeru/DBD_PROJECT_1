/*
===============================================================================
LOAD_CSV.sql - Server-side CSV loader (no Python required)

Run once in programming_languages_db, after DDL.sql. It creates a 353-column
raw landing table and a procedure that copies the PLDB CSV into it, then maps
the selected 30 source fields into staging.language_raw.

The PostgreSQL SERVER must be able to read the CSV path. The database role
calling the procedure must own the staging tables and be a superuser or a
member of pg_read_server_files.

pgAgent SQL step 1 (replace the path with the server-side path):
    CALL staging.load_pldb_csv('C:/path/to/data/pldb.csv');

pgAgent SQL step 2, connected to programming_languages_db:
    CALL processed.process_pending_batch();
===============================================================================
*/

CREATE SCHEMA IF NOT EXISTS staging;

DO $$
DECLARE
    v_columns TEXT;
BEGIN
    SELECT string_agg(
               format('c%s TEXT', lpad(n::TEXT, 3, '0')),
               ', ' ORDER BY n
           )
    INTO v_columns
    FROM generate_series(1, 353) AS n;

    EXECUTE format(
        'CREATE TABLE IF NOT EXISTS staging.pldb_csv_full (
            source_row_number BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
            %s
        )',
        v_columns
    );
END;
$$;

CREATE OR REPLACE PROCEDURE staging.load_pldb_csv(p_file_path TEXT)
LANGUAGE plpgsql
AS $$
DECLARE
    v_batch_id UUID := gen_random_uuid();
    v_copy_columns TEXT;
    v_rows_read INTEGER;
BEGIN
    IF NULLIF(BTRIM(p_file_path), '') IS NULL THEN
        RAISE EXCEPTION 'CSV file path must not be empty';
    END IF;

    SELECT string_agg(
               format('c%s', lpad(n::TEXT, 3, '0')),
               ', ' ORDER BY n
           )
    INTO v_copy_columns
    FROM generate_series(1, 353) AS n;

    INSERT INTO staging.etl_batches (batch_id, source_file, status)
    VALUES (v_batch_id, p_file_path, 'LOADING');

    TRUNCATE TABLE staging.pldb_csv_full RESTART IDENTITY;

    EXECUTE format(
        'COPY staging.pldb_csv_full (%s)
         FROM %L
         WITH (FORMAT CSV, HEADER FALSE, ENCODING ''UTF8'')',
        v_copy_columns,
        p_file_path
    );
    GET DIAGNOSTICS v_rows_read = ROW_COUNT;

    IF NOT EXISTS (
        SELECT 1
        FROM staging.pldb_csv_full
        WHERE source_row_number = 1
          AND c004 = 'pldbId'
          AND c001 = 'title'
          AND c003 = 'type'
          AND c002 = 'appeared'
          AND c040 = 'description'
          AND c005 = 'rank'
          AND c006 = 'languageRank'
          AND c008 = 'lastActivity'
          AND c012 = 'numberOfUsers'
          AND c013 = 'numberOfJobs'
          AND c015 = 'creators'
          AND c019 = 'originCommunity'
          AND c020 = 'country'
          AND c017 = 'website'
          AND c018 = 'wikipedia'
          AND c022 = 'reference'
          AND c016 = 'githubRepo'
          AND c034 = 'githubRepo.stars'
          AND c035 = 'githubRepo.forks'
          AND c041 = 'githubRepo.issues'
          AND c037 = 'githubRepo.subscribers'
          AND c026 = 'wikipedia.summary'
          AND c027 = 'wikipedia.pageId'
          AND c024 = 'wikipedia.dailyPageViews'
          AND c025 = 'wikipedia.backlinksCount'
          AND c047 = 'isOpenSource'
          AND c045 = 'features.hasComments'
          AND c049 = 'features.hasLineComments'
          AND c072 = 'features.hasStrings'
          AND c080 = 'features.hasPrintDebugging'
    ) THEN
        RAISE EXCEPTION
            'CSV header does not match the expected PLDB column order';
    END IF;

    DELETE FROM staging.pldb_csv_full
    WHERE source_row_number = 1;
    v_rows_read := v_rows_read - 1;

    INSERT INTO staging.language_raw (
        batch_id, source_row_number,
        pldb_id, title, type_code, appeared, description,
        rank, language_rank, last_activity, number_of_users, number_of_jobs,
        creators, origin_community, country, website, wikipedia_url,
        reference_url, github_repo_url, github_stars, github_forks,
        github_issues, github_subscribers, wikipedia_summary, wikipedia_page_id,
        wikipedia_daily_page_views, wikipedia_backlinks_count, is_open_source,
        has_comments, has_line_comments, has_strings, has_print_debugging
    )
    SELECT
        v_batch_id, (source_row_number - 1)::INTEGER,
        c004, c001, c003, c002, c040,
        c005, c006, c008, c012, c013,
        c015, c019, c020, c017, c018,
        c022, c016, c034, c035,
        c041, c037, c026, c027,
        c024, c025, c047,
        c045, c049, c072, c080
    FROM staging.pldb_csv_full
    ORDER BY source_row_number;

    UPDATE staging.etl_batches
    SET status = 'LOADED',
        rows_read = v_rows_read,
        finished_at = clock_timestamp(),
        error_message = NULL
    WHERE batch_id = v_batch_id;

    RAISE NOTICE 'Loaded % rows into staging.language_raw (batch %)',
        v_rows_read, v_batch_id;
END;
$$;

-- Check the newest load:
-- SELECT batch_id, source_file, status, rows_read, error_message
-- FROM staging.etl_batches
-- ORDER BY started_at DESC
-- LIMIT 1;
