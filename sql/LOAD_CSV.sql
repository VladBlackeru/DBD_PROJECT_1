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

CREATE OR REPLACE PROCEDURE staging.load_pldb_csv(
    p_file_path TEXT,
    INOUT p_batch_id UUID
)
LANGUAGE plpgsql
AS $$
DECLARE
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

    p_batch_id := gen_random_uuid();
    INSERT INTO staging.etl_batches (batch_id, source_file, status)
    VALUES (p_batch_id, p_file_path, 'LOADING');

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
        p_batch_id, (source_row_number - 1)::INTEGER,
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
    WHERE batch_id = p_batch_id;

    RAISE NOTICE 'Loaded % rows into staging.language_raw (batch %)',
        v_rows_read, p_batch_id;
END;
$$;

CREATE OR REPLACE PROCEDURE staging.load_pldb_csv(p_file_path TEXT)
LANGUAGE plpgsql
AS $$
DECLARE
    v_batch_id UUID;
BEGIN
    CALL staging.load_pldb_csv(p_file_path, v_batch_id);
END;
$$;

CREATE OR REPLACE PROCEDURE processed.run_scheduled_etl(p_file_path TEXT)
LANGUAGE plpgsql
AS $$
DECLARE
    v_batch_id UUID;
BEGIN
    CALL staging.load_pldb_csv(p_file_path, v_batch_id);
    CALL processed.transform_batch(v_batch_id);

    UPDATE staging.etl_batches
    SET status = 'PROCESSED',
        finished_at = clock_timestamp(),
        error_message = NULL
    WHERE batch_id = v_batch_id;
END;
$$;
