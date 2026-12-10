/*
===============================================================================
DML.sql - Data Manipulation Language
Run this file after DDL.sql while connected to programming_languages_db.
The catalogue inserts are safe to run more than once. The validation queries
can be run after an ETL batch has been processed.
===============================================================================
*/

-- Seed the controlled feature catalogue used by the ETL procedure.
INSERT INTO processed.features (feature_code)
VALUES
    ('hasComments'),
    ('hasLineComments'),
    ('hasStrings'),
    ('hasPrintDebugging')
ON CONFLICT (feature_code) DO NOTHING;

-- Seed the controlled link-type catalogue used by the ETL procedure.
INSERT INTO processed.link_types (link_type_code)
VALUES
    ('website'),
    ('reference')
ON CONFLICT (link_type_code) DO NOTHING;


-- VALIDATION QUERIES: rerun this section after an ETL batch has completed.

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


-- Optional: retry a failed batch after correcting the cause.
-- Replace the placeholder UUID with the actual failed batch_id, then execute.
-- UPDATE staging.etl_batches
-- SET status = 'LOADED', finished_at = NULL, error_message = NULL
-- WHERE batch_id = '00000000-0000-0000-0000-000000000000'
--   AND status = 'FAILED';
