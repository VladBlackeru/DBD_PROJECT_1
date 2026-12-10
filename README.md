# Programming Languages ETL Pipeline

PostgreSQL ETL project that loads 4,818 programming-language records from a Kaggle CSV, preserving 30 selected fields in staging and transforming them into a normalized relational model.

## Structure

- `data/pldb.csv` - source data
- `python/load_data.py` - loads the CSV into `staging.language_raw`
- `python/run_etl_manual.py` - runs the complete load and transform workflow
- `sql/DDL.sql` - creates schemas and tables
- `sql/DML.sql` - seeds lookup values and contains validation queries
- `sql/ETL.sql` - creates conversion functions and transformation procedures
- `schedule_etl.ps1` - creates a Windows scheduled task

## Requirements

- PostgreSQL and pgAdmin
- Python 3
- Python package from `requirements.txt`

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

The DDL, seed, and validation SQL can also be run from pgAdmin's Query Tool.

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
