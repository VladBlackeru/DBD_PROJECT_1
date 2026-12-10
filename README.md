# Programming Languages Database - PostgreSQL ETL (30 columns)

## Project goal

Build a repeatable ETL pipeline from the supplied PLDB `pldb.csv` file into PostgreSQL. The pipeline keeps 30 selected source fields in a raw staging schema, then transforms them into a normalized `processed` schema. A pgAgent job schedules both the CSV-load step and the SQL transformation step every day at 02:00.

## Chosen 30 source columns

1. `pldbId`  2. `title`  3. `type`  4. `appeared`  5. `description`
6. `rank`  7. `languageRank`  8. `lastActivity`  9. `numberOfUsers`  10. `numberOfJobs`
11. `creators`  12. `originCommunity`  13. `country`  14. `website`  15. `wikipedia`
16. `reference`  17. `githubRepo`  18. `githubRepo.stars`  19. `githubRepo.forks`
20. `githubRepo.issues`  21. `githubRepo.subscribers`  22. `wikipedia.summary`
23. `wikipedia.pageId`  24. `wikipedia.dailyPageViews`  25. `wikipedia.backlinksCount`
26. `isOpenSource`  27. `features.hasComments`  28. `features.hasLineComments`
29. `features.hasStrings`  30. `features.hasPrintDebugging`

## Project layout

```text
PLDB_30_Column_Postgres_ETL/
|-- data/pldb.csv
|-- sql/
|   |-- DDL.sql
|   |-- DML.sql
|   `-- ETL.sql
|-- python/
|   |-- load_data.py
|   `-- run_etl_manual.py
|-- docs/
|   |-- ERD.mmd
|   |-- DATASET_AUDIT.md
|   |-- selected_30_columns.csv
|   |-- PGAGENT_JOB_SETUP.md
|   `-- project_report.pdf
|-- run_load.bat
`-- requirements.txt
```

## First-time setup (Windows 10/11)

1. Install PostgreSQL and pgAdmin. Keep port `5432` unless you have a reason to change it.
2. In pgAdmin, create a database named `programming_languages_db`. Alternatively, while connected to the `postgres` maintenance database, run `CREATE DATABASE programming_languages_db;` as a separate command. Do not run that command in the same Query Tool session as the schema script.
3. Open Query Tool connected to `programming_languages_db` and run the three SQL files in this order:
   - `sql/DDL.sql` - creates schemas, tables, keys and indexes.
   - `sql/DML.sql` - seeds the feature and link-type catalogues and provides validation/retry queries.
   - `sql/ETL.sql` - creates safe conversion functions and batch transformation procedures.
4. Install Python dependencies from a terminal in the project folder:

   ```powershell
   py -m pip install -r requirements.txt
   ```

5. Set database connection environment variables for the Windows account that runs pgAgent. At minimum set `DB_PASSWORD`; optionally set `DB_HOST`, `DB_PORT`, `DB_NAME`, and `DB_USER`. Do not put a real password in submitted scripts. Restart the pgAgent service after changing machine-level environment variables.
6. Test the complete pipeline manually:

   ```powershell
   py python\run_etl_manual.py
   ```

7. Run the validation SELECT statements in `sql/DML.sql` after the manual ETL run.

## Scheduling with pgAgent at 02:00 daily

pgAgent is the PostgreSQL job scheduler used by this project. A job has ordered steps and a schedule. One job performs the whole pipeline:

- Step 1 is a Windows Batch step that runs `run_load.bat`. It reads `data/pldb.csv` and loads the 30 selected raw fields to `staging.language_raw`.
- Step 2 is a SQL step connected to `programming_languages_db`. Its SQL is `CALL processed.process_pending_batch();` (also shown in `sql/ETL.sql`).
- The schedule is daily at 02:00 local server time.

### Install and configure pgAgent

1. With the EnterpriseDB PostgreSQL installer, use StackBuilder to install the pgAgent package matching your PostgreSQL major version. Confirm the pgAgent Windows service is installed and running.
2. Open Query Tool on the `postgres` maintenance database and run `CREATE EXTENSION IF NOT EXISTS pgagent;`. This command is separate because the extension is installed in the maintenance database used by pgAgent.
3. Refresh the server tree. Right-click **pgAgent Jobs** and choose **Create pgAgent Job**.
4. On General, name the job `PLDB_Daily_ETL` and enable it.
5. Add step `01_Load_Raw_CSV` with type **Batch**. Use the full path to `run_load.bat` as the command and set the project folder as the working directory. Configure the step to stop the job on error. The pgAgent service account must be able to read the project folder and CSV, execute Python, and read the DB connection environment variables.
6. Add step `02_Transform_Staging` with type **SQL**. Select database `programming_languages_db` and enter:

   ```sql
   CALL processed.process_pending_batch();
   ```

7. Add a schedule named `Daily_0200`. Enable all days and set the start time to 02:00. Save the job.
8. Right-click the job and select **Run now** to test. Check pgAgent job statistics and `staging.etl_batches` for a `PROCESSED` batch.
9. The pgAdmin job dialog's **SQL** tab can export the generated job-definition SQL. The assignment package intentionally keeps only the three requested SQL files; retain the generated job SQL separately only if your instructor specifically asks for it.

## ETL workflow

1. **Extract**: Python's CSV reader opens `data/pldb.csv`, checks that all 30 selected source columns exist and reads all 4,818 data rows.
2. **Load**: Python creates a batch record and inserts the 30 raw values as TEXT into `staging.language_raw`. A batch ID and source row number identify each row. This preserves the source values before conversion.
3. **Transform**: `processed.process_pending_batch()` selects the oldest loaded batch and calls `processed.transform_batch()`.
4. **Clean**: text is trimmed; blank values become NULL; safe conversion functions parse integers, big integers and booleans. Invalid values become NULL rather than failing the batch.
5. **Normalize**: lookup entities and bridge tables are populated. Repeated PLDB types, countries, origin communities, creators, link types, features and GitHub repositories are stored once and referenced through keys.
6. **Audit**: each import is represented in `staging.etl_batches` with row count, timestamps and status.

## Country normalization (many-to-many)

The source `country` field can contain multiple names in one cell. The staging table preserves that original text, while the ETL splits values on the observed separators `and` and `amd` (a source typo) into individual rows in `processed.countries`. `processed.language_countries` is the junction table with the composite primary key `(language_id, country_id)`. This allows one language to have multiple countries and one country to be linked to multiple languages. Country names are retained as supplied; this is not a country-name standardization process.

## Normal forms

- **1NF**: each raw source field is retained as a single staging value. In the processed schema, multi-country source values are split into individual country rows and linked through `language_countries`; creator strings use `and` as the observed co-creator separator and are split into individual creator rows. Feature flags become separate language-feature rows, and links of different kinds are stored as separate rows.
- **2NF**: junction tables use composite keys (`language_id, creator_id`, `language_id, feature_id`, and `language_id, repository_id`). Their non-key attributes depend on the complete key.
- **3NF**: type codes, country names, origin communities, creators, feature names, link types and GitHub repositories are separated into their own tables. Descriptive attributes are not repeated across programming-language rows. `pldbId`, not `title`, is the unique source key.

## Data quality, improvements and limitations

- `title` repeats for 40 distinct title values; `pldbId` is unique in all 4,818 rows.
- 515 rows have no `languageRank` value. `isOpenSource` is populated in 613 rows only. Optional URLs, creator attribution, country, GitHub and Wikipedia data are also sparse.
- Creator parsing relies on the observed `and` delimiter. Country parsing splits on `and` and the observed source typo `amd`; review unusual source values if a future version uses either word inside a country/region name. The original combined country string remains preserved in staging.
- Five GitHub repository URLs are reused and their available metrics agree, so a repository entity plus a bridge table is used.
- Nine Wikipedia URLs are reused; seven have incomplete or inconsistent metadata. Wikipedia values are kept per language rather than merged by URL.
- The CSV is a static local file. pgAgent schedules the Batch import and SQL transformation steps, but a new upstream Kaggle release must be downloaded/replaced separately if the source changes.
- The processed design contains 16 tables in total: 2 staging tables and 14 processed tables, including the new `processed.language_countries` many-to-many bridge. The SQL/Python scripts are prepared from the uploaded file. Run them on your PostgreSQL installation and replace expected counts in the report with observed database counts before final submission.

## Files to submit

Submit exactly these three SQL files in `sql/`: `DDL.sql`, `DML.sql`, and `ETL.sql`. Also submit the `python/` directory, `run_load.bat`, `requirements.txt`, pgAgent job configuration/screenshot, and `docs/project_report.pdf`. Include `data/pldb.csv` only if your instructor permits submitting the source dataset.
