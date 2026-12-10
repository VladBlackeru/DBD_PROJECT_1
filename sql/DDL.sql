/*
===============================================================================
DDL.sql - Database Definition Language
Project: Programming Languages Database (30 selected PLDB fields)

FIRST-TIME SETUP:
1. In pgAdmin, create a database named programming_languages_db.
   Alternatively, while connected to the postgres maintenance database, run:
       CREATE DATABASE programming_languages_db;
   Run that command separately because PostgreSQL cannot switch databases
   in the same Query Tool session.
2. Open Query Tool connected to programming_languages_db.
3. Execute this complete DDL.sql file.

This file creates schemas, tables, primary/foreign keys, indexes and comments.
It does not load source rows or execute the ETL process.
===============================================================================
*/

-- Programming Languages Database - 30-column model
-- Run this file while connected to programming_languages_db.

CREATE SCHEMA IF NOT EXISTS staging;
CREATE SCHEMA IF NOT EXISTS processed;

-- A batch row records each CSV load and allows retries/auditing.
CREATE TABLE IF NOT EXISTS staging.etl_batches (
    batch_id UUID PRIMARY KEY,
    source_file TEXT NOT NULL,
    started_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    finished_at TIMESTAMPTZ,
    status TEXT NOT NULL CHECK (status IN
        ('LOADING', 'LOADED', 'PROCESSING', 'PROCESSED', 'FAILED')),
    rows_read INTEGER,
    error_message TEXT
);

-- Raw staging: the selected 30 source fields are deliberately TEXT.
-- This preserves the CSV's source representation; type conversion happens in ETL.
CREATE TABLE IF NOT EXISTS staging.language_raw (
    batch_id UUID NOT NULL REFERENCES staging.etl_batches(batch_id),
    source_row_number INTEGER NOT NULL,
    imported_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    pldb_id TEXT,
    title TEXT,
    type_code TEXT,
    appeared TEXT,
    description TEXT,
    rank TEXT,
    language_rank TEXT,
    last_activity TEXT,
    number_of_users TEXT,
    number_of_jobs TEXT,
    creators TEXT,
    origin_community TEXT,
    country TEXT,
    website TEXT,
    wikipedia_url TEXT,
    reference_url TEXT,
    github_repo_url TEXT,
    github_stars TEXT,
    github_forks TEXT,
    github_issues TEXT,
    github_subscribers TEXT,
    wikipedia_summary TEXT,
    wikipedia_page_id TEXT,
    wikipedia_daily_page_views TEXT,
    wikipedia_backlinks_count TEXT,
    is_open_source TEXT,
    has_comments TEXT,
    has_line_comments TEXT,
    has_strings TEXT,
    has_print_debugging TEXT,
    PRIMARY KEY (batch_id, source_row_number)
);

CREATE INDEX IF NOT EXISTS ix_language_raw_batch_pldb
    ON staging.language_raw(batch_id, pldb_id);

-- Lookup/reference tables (3NF dimensions).
CREATE TABLE IF NOT EXISTS processed.language_types (
    type_id BIGSERIAL PRIMARY KEY,
    type_code TEXT NOT NULL UNIQUE
);

CREATE TABLE IF NOT EXISTS processed.countries (
    country_id BIGSERIAL PRIMARY KEY,
    country_name TEXT NOT NULL UNIQUE
);

CREATE TABLE IF NOT EXISTS processed.origin_communities (
    community_id BIGSERIAL PRIMARY KEY,
    community_name TEXT NOT NULL UNIQUE
);

-- A person or organization extracted from the source creators field.
CREATE TABLE IF NOT EXISTS processed.creators (
    creator_id BIGSERIAL PRIMARY KEY,
    creator_name TEXT NOT NULL UNIQUE
);

CREATE TABLE IF NOT EXISTS processed.programming_languages (
    language_id BIGSERIAL PRIMARY KEY,
    pldb_id TEXT NOT NULL UNIQUE,
    title TEXT NOT NULL,
    appeared_year INTEGER,
    type_id BIGINT REFERENCES processed.language_types(type_id),
    global_rank INTEGER,
    language_rank INTEGER,
    last_activity_year INTEGER,
    number_of_users BIGINT,
    number_of_jobs BIGINT,
    origin_community_id BIGINT REFERENCES processed.origin_communities(community_id),
    description TEXT,
    is_open_source BOOLEAN,
    source_batch_id UUID REFERENCES staging.etl_batches(batch_id),
    created_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp()
);

CREATE INDEX IF NOT EXISTS ix_programming_languages_title
    ON processed.programming_languages(title);
CREATE INDEX IF NOT EXISTS ix_programming_languages_type
    ON processed.programming_languages(type_id);

-- Countries are many-to-many: a language may have multiple countries of origin,
-- and each country may be associated with multiple programming languages.
-- DROP COLUMN also migrates databases created with the earlier one-country design.
ALTER TABLE processed.programming_languages
    DROP COLUMN IF EXISTS country_id;

CREATE TABLE IF NOT EXISTS processed.language_countries (
    language_id BIGINT NOT NULL REFERENCES processed.programming_languages(language_id)
        ON DELETE CASCADE,
    country_id BIGINT NOT NULL REFERENCES processed.countries(country_id),
    PRIMARY KEY (language_id, country_id)
);

CREATE INDEX IF NOT EXISTS ix_language_countries_country
    ON processed.language_countries(country_id);

-- Creators are many-to-many: a language can have multiple creators and
-- a creator can be associated with multiple languages.
CREATE TABLE IF NOT EXISTS processed.language_creators (
    language_id BIGINT NOT NULL REFERENCES processed.programming_languages(language_id)
        ON DELETE CASCADE,
    creator_id BIGINT NOT NULL REFERENCES processed.creators(creator_id),
    PRIMARY KEY (language_id, creator_id)
);

CREATE TABLE IF NOT EXISTS processed.features (
    feature_id SMALLSERIAL PRIMARY KEY,
    feature_code TEXT NOT NULL UNIQUE
);

CREATE TABLE IF NOT EXISTS processed.language_features (
    language_id BIGINT NOT NULL REFERENCES processed.programming_languages(language_id)
        ON DELETE CASCADE,
    feature_id SMALLINT NOT NULL REFERENCES processed.features(feature_id),
    feature_value BOOLEAN NOT NULL,
    PRIMARY KEY (language_id, feature_id)
);

-- Link type catalogue keeps link kinds controlled and normalized.
CREATE TABLE IF NOT EXISTS processed.link_types (
    link_type_id SMALLSERIAL PRIMARY KEY,
    link_type_code TEXT NOT NULL UNIQUE
);

CREATE TABLE IF NOT EXISTS processed.language_links (
    language_id BIGINT NOT NULL REFERENCES processed.programming_languages(language_id)
        ON DELETE CASCADE,
    link_type_id SMALLINT NOT NULL REFERENCES processed.link_types(link_type_id),
    url TEXT NOT NULL,
    PRIMARY KEY (language_id, link_type_id)
);

-- GitHub repository is an independent entity. A bridge table supports
-- one repository being associated with more than one language.
CREATE TABLE IF NOT EXISTS processed.github_repositories (
    repository_id BIGSERIAL PRIMARY KEY,
    repository_url TEXT NOT NULL UNIQUE,
    stars BIGINT,
    forks BIGINT,
    issues BIGINT,
    subscribers BIGINT
);

CREATE TABLE IF NOT EXISTS processed.language_github_repositories (
    language_id BIGINT NOT NULL REFERENCES processed.programming_languages(language_id)
        ON DELETE CASCADE,
    repository_id BIGINT NOT NULL REFERENCES processed.github_repositories(repository_id),
    PRIMARY KEY (language_id, repository_id)
);

-- Wikipedia source data is kept per language. The CSV contains a small
-- number of repeated URLs with conflicting/incomplete metrics, so this
-- model preserves each language's source snapshot rather than merging unlike rows.
CREATE TABLE IF NOT EXISTS processed.language_wikipedia (
    language_id BIGINT PRIMARY KEY REFERENCES processed.programming_languages(language_id)
        ON DELETE CASCADE,
    wikipedia_url TEXT,
    page_id BIGINT,
    summary TEXT,
    daily_page_views BIGINT,
    backlinks_count BIGINT
);

COMMENT ON TABLE staging.language_raw IS
    'Raw values for the chosen 30 CSV columns; all source values retained as text.';
COMMENT ON TABLE processed.programming_languages IS
    'Core programming-language entity keyed by the unique source PLDB identifier.';
COMMENT ON TABLE processed.language_countries IS
    'Many-to-many bridge between programming languages and individual countries of origin.';
COMMENT ON TABLE processed.creators IS
    'Creator names and organizations parsed from the source creators field.';
COMMENT ON TABLE processed.language_wikipedia IS
    'Per-language Wikipedia snapshot; repeated source URLs with inconsistent metadata are not collapsed.';
