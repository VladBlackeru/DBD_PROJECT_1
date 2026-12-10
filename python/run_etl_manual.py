"""Manual end-to-end runner for testing; pgAgent runs the two stages separately."""

import os
from pathlib import Path

from load_data import DEFAULT_CSV, get_connection, load_csv


def main() -> None:
    csv_path = Path(os.getenv("PLDB_CSV", str(DEFAULT_CSV))).resolve()
    batch_id = load_csv(csv_path)

    connection = get_connection()
    try:
        try:
            with connection:
                with connection.cursor() as cursor:
                    cursor.execute(
                        """
                        UPDATE staging.etl_batches
                        SET status = 'PROCESSING'
                        WHERE batch_id = %s AND status = 'LOADED'
                        """,
                        (batch_id,),
                    )
                    if cursor.rowcount != 1:
                        raise RuntimeError(f"Batch {batch_id} is not ready for processing.")
                    cursor.execute("CALL processed.transform_batch(%s);", (batch_id,))
                    cursor.execute(
                        """
                        UPDATE staging.etl_batches
                        SET status = 'PROCESSED', finished_at = clock_timestamp(),
                            error_message = NULL
                        WHERE batch_id = %s
                        """,
                        (batch_id,),
                    )
        except Exception as exc:
            connection.rollback()
            with connection:
                with connection.cursor() as cursor:
                    cursor.execute(
                        """
                        UPDATE staging.etl_batches
                        SET status = 'FAILED', finished_at = clock_timestamp(),
                            error_message = %s
                        WHERE batch_id = %s
                        """,
                        (str(exc)[:4000], batch_id),
                    )
            raise

        print(f"ETL batch {batch_id} completed successfully.")
    finally:
        connection.close()


if __name__ == "__main__":
    main()
