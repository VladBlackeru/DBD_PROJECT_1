/*
===============================================================================
ETL.sql - Extract/Transform/Load database procedures and scheduling reference
Run this file after DDL.sql and DML.sql, connected to programming_languages_db.

The Python loader (python/load_data.py) performs the Extract + raw Load stage:
- reads data/pldb.csv;
- selects the 30 chosen source columns;
- records the load in staging.etl_batches;
- inserts original source values as TEXT into staging.language_raw;
- marks the batch LOADED.

This file creates the SQL conversion functions and transformation procedures.

PGAGENT SCHEDULING (Windows):
- Install pgAgent matching your PostgreSQL major version and start its service.
- Connect to the postgres maintenance database and run:
      CREATE EXTENSION IF NOT EXISTS pgagent;
  (Do this separately in that maintenance database; pgAgent must be installed.)
- In pgAdmin create one enabled job named PLDB_Daily_ETL, scheduled daily at
  02:00 local server time.
- Step 1: Batch step - execute the project's run_load.bat from the project root.
- Step 2: SQL step - connect to programming_languages_db and execute:
      CALL processed.process_pending_batch();
- Configure the Batch step to stop the job on error, so transformation does
  not run when the CSV import fails.

The SQL job step above is included again at the end of this file as a comment.
Job and schedule records are created through pgAdmin's pgAgent Job interface;
pgAdmin can export the generated job-definition SQL from the job's SQL tab.
===============================================================================
*/

-- Run while connected to programming_languages_db.

-- Safe converters: invalid or blank source values become NULL rather than aborting a batch.
CREATE OR REPLACE FUNCTION processed.try_integer(p_value TEXT)
RETURNS INTEGER
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
    v TEXT := NULLIF(BTRIM(p_value), '');
BEGIN
    IF v IS NULL OR v !~ '^-?[0-9]+(\.0+)?$' THEN
        RETURN NULL;
    END IF;
    RETURN v::NUMERIC::INTEGER;
EXCEPTION
    WHEN numeric_value_out_of_range OR invalid_text_representation THEN
        RETURN NULL;
END;
$$;

CREATE OR REPLACE FUNCTION processed.try_bigint(p_value TEXT)
RETURNS BIGINT
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
    v TEXT := NULLIF(BTRIM(p_value), '');
BEGIN
    IF v IS NULL OR v !~ '^-?[0-9]+(\.0+)?$' THEN
        RETURN NULL;
    END IF;
    RETURN v::NUMERIC::BIGINT;
EXCEPTION
    WHEN numeric_value_out_of_range OR invalid_text_representation THEN
        RETURN NULL;
END;
$$;

CREATE OR REPLACE FUNCTION processed.try_boolean(p_value TEXT)
RETURNS BOOLEAN
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
    v TEXT := LOWER(NULLIF(BTRIM(p_value), ''));
BEGIN
    IF v IN ('true', 't', 'yes', '1') THEN RETURN TRUE; END IF;
    IF v IN ('false', 'f', 'no', '0') THEN RETURN FALSE; END IF;
    RETURN NULL;
END;
$$;

CREATE OR REPLACE PROCEDURE processed.transform_batch(p_batch_id UUID)
LANGUAGE plpgsql
AS $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM staging.etl_batches
        WHERE batch_id = p_batch_id AND status IN ('LOADED', 'PROCESSING')
    ) THEN
        RAISE EXCEPTION 'Batch % is not in LOADED/PROCESSING state', p_batch_id;
    END IF;

    -- 1. Populate lookup tables.
    INSERT INTO processed.language_types(type_code)
    SELECT DISTINCT NULLIF(BTRIM(type_code), '')
    FROM staging.language_raw
    WHERE batch_id = p_batch_id
      AND NULLIF(BTRIM(type_code), '') IS NOT NULL
    ON CONFLICT (type_code) DO NOTHING;

    -- Split multi-country source values into one country per lookup row.
    -- Both 'and' and the source typo 'amd' are treated as separators.
    INSERT INTO processed.countries(country_name)
    SELECT DISTINCT NULLIF(BTRIM(parts.country_name), '')
    FROM staging.language_raw r
    CROSS JOIN LATERAL regexp_split_to_table(r.country, '\s+and\s+|\s+amd\s+', 'i')
        AS parts(country_name)
    WHERE r.batch_id = p_batch_id
      AND NULLIF(BTRIM(parts.country_name), '') IS NOT NULL
    ON CONFLICT (country_name) DO NOTHING;

    INSERT INTO processed.origin_communities(community_name)
    SELECT DISTINCT NULLIF(BTRIM(origin_community), '')
    FROM staging.language_raw
    WHERE batch_id = p_batch_id
      AND NULLIF(BTRIM(origin_community), '') IS NOT NULL
    ON CONFLICT (community_name) DO NOTHING;

    INSERT INTO processed.creators(creator_name)
    SELECT DISTINCT NULLIF(BTRIM(parts.creator_name), '')
    FROM staging.language_raw r
    CROSS JOIN LATERAL regexp_split_to_table(r.creators, '\s+and\s+') AS parts(creator_name)
    WHERE r.batch_id = p_batch_id
      AND NULLIF(BTRIM(parts.creator_name), '') IS NOT NULL
    ON CONFLICT (creator_name) DO NOTHING;


    -- 2. Load/update the core language entity. pldb_id is the business key;
    -- title is not unique in the source file.
    WITH source_rows AS (
        SELECT DISTINCT ON (BTRIM(r.pldb_id)) r.*
        FROM staging.language_raw r
        WHERE r.batch_id = p_batch_id
          AND NULLIF(BTRIM(r.pldb_id), '') IS NOT NULL
          AND NULLIF(BTRIM(r.title), '') IS NOT NULL
        ORDER BY BTRIM(r.pldb_id), r.source_row_number
    )
    INSERT INTO processed.programming_languages (
        pldb_id, title, appeared_year, type_id, global_rank, language_rank,
        last_activity_year, number_of_users, number_of_jobs,
        origin_community_id, description, is_open_source, source_batch_id,
        updated_at
    )
    SELECT
        BTRIM(s.pldb_id), BTRIM(s.title),
        processed.try_integer(s.appeared),
        t.type_id,
        processed.try_integer(s.rank),
        processed.try_integer(s.language_rank),
        processed.try_integer(s.last_activity),
        processed.try_bigint(s.number_of_users),
        processed.try_bigint(s.number_of_jobs),
        oc.community_id,
        NULLIF(BTRIM(s.description), ''),
        processed.try_boolean(s.is_open_source),
        p_batch_id,
        clock_timestamp()
    FROM source_rows s
    LEFT JOIN processed.language_types t
        ON t.type_code = NULLIF(BTRIM(s.type_code), '')
    LEFT JOIN processed.origin_communities oc
        ON oc.community_name = NULLIF(BTRIM(s.origin_community), '')
    ON CONFLICT (pldb_id) DO UPDATE SET
        title = EXCLUDED.title,
        appeared_year = EXCLUDED.appeared_year,
        type_id = EXCLUDED.type_id,
        global_rank = EXCLUDED.global_rank,
        language_rank = EXCLUDED.language_rank,
        last_activity_year = EXCLUDED.last_activity_year,
        number_of_users = EXCLUDED.number_of_users,
        number_of_jobs = EXCLUDED.number_of_jobs,
        origin_community_id = EXCLUDED.origin_community_id,
        description = EXCLUDED.description,
        is_open_source = EXCLUDED.is_open_source,
        source_batch_id = EXCLUDED.source_batch_id,
        updated_at = clock_timestamp();

    -- 2b. Refresh language-country relationships for this batch.
    DELETE FROM processed.language_countries lc
    USING processed.programming_languages l
    WHERE lc.language_id = l.language_id
      AND l.source_batch_id = p_batch_id;

    INSERT INTO processed.language_countries(language_id, country_id)
    SELECT DISTINCT l.language_id, c.country_id
    FROM staging.language_raw r
    JOIN processed.programming_languages l ON l.pldb_id = BTRIM(r.pldb_id)
    CROSS JOIN LATERAL regexp_split_to_table(r.country, '\s+and\s+|\s+amd\s+', 'i')
        AS parts(country_name)
    JOIN processed.countries c
      ON c.country_name = NULLIF(BTRIM(parts.country_name), '')
    WHERE r.batch_id = p_batch_id
      AND NULLIF(BTRIM(parts.country_name), '') IS NOT NULL
    ON CONFLICT DO NOTHING;

    -- Remove obsolete combined/unused country labels left by an earlier schema run.
    DELETE FROM processed.countries c
    WHERE NOT EXISTS (
        SELECT 1 FROM processed.language_countries lc
        WHERE lc.country_id = c.country_id
    );

    -- 3. Normalize the creator field into individual rows. The source uses
    -- the word 'and' as its co-creator separator; repeated separators can
    -- create empty tokens, which are discarded.
    DELETE FROM processed.language_creators lc
    USING processed.programming_languages l
    WHERE lc.language_id = l.language_id
      AND l.source_batch_id = p_batch_id;

    INSERT INTO processed.language_creators(language_id, creator_id)
    SELECT DISTINCT l.language_id, c.creator_id
    FROM staging.language_raw r
    JOIN processed.programming_languages l ON l.pldb_id = BTRIM(r.pldb_id)
    CROSS JOIN LATERAL regexp_split_to_table(r.creators, '\s+and\s+') AS parts(creator_name)
    JOIN processed.creators c ON c.creator_name = NULLIF(BTRIM(parts.creator_name), '')
    WHERE r.batch_id = p_batch_id
      AND NULLIF(BTRIM(parts.creator_name), '') IS NOT NULL
    ON CONFLICT DO NOTHING;

    -- 4. Load the four selected Boolean language capabilities into a
    -- feature catalogue and a language-feature junction table (1NF/3NF).
    DELETE FROM processed.language_features lf
    USING processed.programming_languages l
    WHERE lf.language_id = l.language_id
      AND l.source_batch_id = p_batch_id;

    INSERT INTO processed.language_features(language_id, feature_id, feature_value)
    SELECT DISTINCT l.language_id, f.feature_id, v.feature_value
    FROM staging.language_raw r
    JOIN processed.programming_languages l ON l.pldb_id = BTRIM(r.pldb_id)
    CROSS JOIN LATERAL (VALUES
        ('hasComments'::TEXT, processed.try_boolean(r.has_comments)),
        ('hasLineComments'::TEXT, processed.try_boolean(r.has_line_comments)),
        ('hasStrings'::TEXT, processed.try_boolean(r.has_strings)),
        ('hasPrintDebugging'::TEXT, processed.try_boolean(r.has_print_debugging))
    ) AS v(feature_code, feature_value)
    JOIN processed.features f ON f.feature_code = v.feature_code
    WHERE r.batch_id = p_batch_id
      AND v.feature_value IS NOT NULL
    ON CONFLICT (language_id, feature_id)
    DO UPDATE SET feature_value = EXCLUDED.feature_value;

    -- The following refreshes child rows for the languages in this batch.
    -- It also removes stale URLs if a later source snapshot has blank values.
    DELETE FROM processed.language_links ll
    USING processed.programming_languages l
    WHERE ll.language_id = l.language_id
      AND l.source_batch_id = p_batch_id;

    INSERT INTO processed.language_links(language_id, link_type_id, url)
    SELECT l.language_id, lt.link_type_id, v.url
    FROM staging.language_raw r
    JOIN processed.programming_languages l ON l.pldb_id = BTRIM(r.pldb_id)
    CROSS JOIN LATERAL (VALUES
        ('website'::TEXT, NULLIF(BTRIM(r.website), '')),
        ('reference'::TEXT, NULLIF(BTRIM(r.reference_url), ''))
    ) AS v(link_type_code, url)
    JOIN processed.link_types lt ON lt.link_type_code = v.link_type_code
    WHERE r.batch_id = p_batch_id
      AND v.url IS NOT NULL
    ON CONFLICT (language_id, link_type_id) DO UPDATE SET url = EXCLUDED.url;

    -- 3. GitHub repositories are independent entities. Duplicate repo URLs
    -- in the CSV have matching metrics, so they can be safely shared.
    INSERT INTO processed.github_repositories(
        repository_url, stars, forks, issues, subscribers
    )
    SELECT DISTINCT ON (BTRIM(github_repo_url))
        BTRIM(github_repo_url),
        processed.try_bigint(github_stars),
        processed.try_bigint(github_forks),
        processed.try_bigint(github_issues),
        processed.try_bigint(github_subscribers)
    FROM staging.language_raw
    WHERE batch_id = p_batch_id
      AND NULLIF(BTRIM(github_repo_url), '') IS NOT NULL
    ORDER BY BTRIM(github_repo_url), source_row_number
    ON CONFLICT (repository_url) DO UPDATE SET
        stars = COALESCE(EXCLUDED.stars, processed.github_repositories.stars),
        forks = COALESCE(EXCLUDED.forks, processed.github_repositories.forks),
        issues = COALESCE(EXCLUDED.issues, processed.github_repositories.issues),
        subscribers = COALESCE(EXCLUDED.subscribers, processed.github_repositories.subscribers);

    DELETE FROM processed.language_github_repositories lgr
    USING processed.programming_languages l
    WHERE lgr.language_id = l.language_id
      AND l.source_batch_id = p_batch_id;

    INSERT INTO processed.language_github_repositories(language_id, repository_id)
    SELECT DISTINCT l.language_id, gr.repository_id
    FROM staging.language_raw r
    JOIN processed.programming_languages l ON l.pldb_id = BTRIM(r.pldb_id)
    JOIN processed.github_repositories gr
      ON gr.repository_url = BTRIM(r.github_repo_url)
    WHERE r.batch_id = p_batch_id
      AND NULLIF(BTRIM(r.github_repo_url), '') IS NOT NULL
    ON CONFLICT DO NOTHING;

    -- 4. Wikipedia values remain per language because the file contains
    -- repeated Wikipedia URLs with inconsistent or incomplete metrics.
    DELETE FROM processed.language_wikipedia lw
    USING processed.programming_languages l
    WHERE lw.language_id = l.language_id
      AND l.source_batch_id = p_batch_id;

    INSERT INTO processed.language_wikipedia(
        language_id, wikipedia_url, page_id, summary,
        daily_page_views, backlinks_count
    )
    SELECT
        l.language_id,
        NULLIF(BTRIM(r.wikipedia_url), ''),
        processed.try_bigint(r.wikipedia_page_id),
        NULLIF(BTRIM(r.wikipedia_summary), ''),
        processed.try_bigint(r.wikipedia_daily_page_views),
        processed.try_bigint(r.wikipedia_backlinks_count)
    FROM staging.language_raw r
    JOIN processed.programming_languages l ON l.pldb_id = BTRIM(r.pldb_id)
    WHERE r.batch_id = p_batch_id
      AND (
        NULLIF(BTRIM(r.wikipedia_url), '') IS NOT NULL OR
        NULLIF(BTRIM(r.wikipedia_summary), '') IS NOT NULL OR
        NULLIF(BTRIM(r.wikipedia_page_id), '') IS NOT NULL OR
        NULLIF(BTRIM(r.wikipedia_daily_page_views), '') IS NOT NULL OR
        NULLIF(BTRIM(r.wikipedia_backlinks_count), '') IS NOT NULL
      )
    ON CONFLICT (language_id) DO UPDATE SET
        wikipedia_url = EXCLUDED.wikipedia_url,
        page_id = EXCLUDED.page_id,
        summary = EXCLUDED.summary,
        daily_page_views = EXCLUDED.daily_page_views,
        backlinks_count = EXCLUDED.backlinks_count;
END;
$$;

CREATE OR REPLACE PROCEDURE processed.process_pending_batch()
LANGUAGE plpgsql
AS $$
DECLARE
    v_batch_id UUID;
BEGIN
    SELECT batch_id
    INTO v_batch_id
    FROM staging.etl_batches
    WHERE status = 'LOADED'
    ORDER BY started_at, batch_id
    LIMIT 1
    FOR UPDATE SKIP LOCKED;

    IF v_batch_id IS NULL THEN
        RAISE NOTICE 'No loaded PLDB batch is waiting for processing.';
        RETURN;
    END IF;

    UPDATE staging.etl_batches
    SET status = 'PROCESSING'
    WHERE batch_id = v_batch_id;

    BEGIN
        CALL processed.transform_batch(v_batch_id);

        UPDATE staging.etl_batches
        SET status = 'PROCESSED',
            finished_at = clock_timestamp(),
            error_message = NULL
        WHERE batch_id = v_batch_id;
    EXCEPTION WHEN OTHERS THEN
        -- Keep a durable failure status and message for monitoring. The inner
        -- block rolls back its transformation statements before this update.
        UPDATE staging.etl_batches
        SET status = 'FAILED',
            finished_at = clock_timestamp(),
            error_message = SQLERRM
        WHERE batch_id = v_batch_id;
        RAISE NOTICE 'PLDB batch % failed: %', v_batch_id, SQLERRM;
    END;
END;
$$;

-- SQL text for pgAgent Step 2 (execute this statement in the job's SQL step):
-- CALL processed.process_pending_batch();
