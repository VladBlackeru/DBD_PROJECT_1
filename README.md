# Programming Languages ETL Pipeline

PostgreSQL ETL project that loads 4,818 programming-language records from a Kaggle CSV, preserving 30 selected fields in staging and transforming them into a normalized relational model.

## Structure

- `data/pldb.csv` - source data
- `python/load_data.py` - loads the CSV into `staging.language_raw`
- `python/run_etl_manual.py` - runs the complete load and transform workflow
- `sql/DDL.sql` - creates schemas and tables
- `sql/DML.sql` - seeds lookup values and contains validation queries
- `sql/ETL.sql` - creates conversion functions and transformation procedures
- `sql/LOAD_CSV.sql` - server-side CSV loader for pgAgent (no Python)
- `schedule_etl.ps1` - creates a Windows scheduled task

## Requirements

- PostgreSQL and pgAdmin
- pgAgent for database-native scheduling
- Python 3 and the package in `requirements.txt` only if using the Python loader

```powershell
python -m pip install -r requirements.txt
```

## Setup

1. In pgAdmin or `psql`, create the database:

```sql
CREATE DATABASE programming_languages_db;
```

2. Connect to `programming_languages_db` and execute, in order:
   - `sql/DDL.sql`
   - `sql/DML.sql`
   - `sql/ETL.sql`
   - `sql/LOAD_CSV.sql` (for the SQL-only loader)

The DDL, seed, and validation SQL can also be run from pgAdmin's Query Tool.

## Database-Native CSV Load (No Python)

`sql/LOAD_CSV.sql` creates a raw landing table for all 353 CSV columns and a
procedure that copies the file into that table, then maps the selected 30 fields
into `staging.language_raw`.

The loader checks the selected CSV headers against their expected positions
before importing rows.

The CSV path is read by the PostgreSQL server. Grant the PostgreSQL Windows
service account read access to `data/pldb.csv`, and run the procedure using a
database role that owns the staging tables and is a superuser or a member of
`pg_read_server_files`.

### Schedule the load with pgAgent

Install pgAgent for your PostgreSQL version and start its service. Enable its
extension in the maintenance database (commonly `postgres`):

```sql
CREATE EXTENSION IF NOT EXISTS pgagent;
```

Configure the pgAgent service to connect to the server and the database where
that extension is installed. In pgAdmin, create and enable a pgAgent job, add a
daily schedule (for example, 02:00), and add these two SQL steps **in order**.
Set the Database for both steps to `programming_languages_db`:

1. Load the CSV (replace the path with the server-side path):

   ```sql
   CALL staging.load_pldb_csv(
       'C:/Users/VURADO/Desktop/politemnita/DBD/DBD_PROJECT_1/data/pldb.csv'
   );
   ```

2. Transform the loaded batch:

   ```sql
   CALL processed.process_pending_batch();
   ```

Run the load step before the transform step, and configure the job to stop if a
step fails. This SQL route bypasses `python/load_data.py` and
`python/run_etl_manual.py`; `schedule_etl.ps1` is a separate Windows Task
Scheduler option, not required for pgAgent.

## Run the ETL

Set database environment variables if they differ from the defaults, then run:

```powershell
$env:DB_HOST="localhost"
$env:DB_PORT="5432"
$env:DB_NAME="programming_languages_db"
$env:DB_USER="postgres"
$env:DB_PASSWORD="your-password"

python python/run_etl_manual.py
```

The default CSV is `data/pldb.csv`. To use another file:

```powershell
$env:PLDB_CSV="C:\path\to\pldb.csv"
python python/run_etl_manual.py
```

To run only the staging load:

```powershell
python python/load_data.py
```

For two-stage execution, load the CSV first, then connect to `programming_languages_db` and run:

```sql
CALL processed.process_pending_batch();
```

## Validation

After the batch finishes, rerun the validation section in `sql/DML.sql`. The latest batch should have status `PROCESSED`; the expected processed-language count is 4,818.

Inspect recent batches with:

```sql
SELECT batch_id, status, rows_read, started_at, finished_at, error_message
FROM staging.etl_batches
ORDER BY started_at DESC;
```

## Daily Schedule

Create a Windows scheduled task that runs the end-to-end script daily at 02:00:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File ".\schedule_etl.ps1" -Time "02:00"
```

The task runs as the current Windows user and requires that user to remain signed in and have access to Python and PostgreSQL.
