"""Small operational CLI for migration and repeatable demo-data loading."""

from __future__ import annotations

import argparse
import os
from pathlib import Path

from db import connect_database, database_path_from_env, migrate_database, transaction
from seed import seed_demo_data


def seed_passwords() -> dict[str, str | None]:
    return {
        "QUEST_WALKER_ONE_PASSWORD": os.getenv("QUEST_WALKER_ONE_PASSWORD"),
        "QUEST_WALKER_TWO_PASSWORD": os.getenv("QUEST_WALKER_TWO_PASSWORD"),
    }


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "command",
        choices=("migrate", "seed", "init"),
        help="migrate: schema only; seed: data only after migration; init: both",
    )
    parser.add_argument(
        "--database",
        type=Path,
        default=None,
        help="SQLite file path; defaults to DATABASE_URL/QUEST_DATABASE_URL or ./city_quest.db",
    )
    args = parser.parse_args()
    db_path = args.database or database_path_from_env()

    migrate_database(db_path)
    if args.command in {"seed", "init"}:
        conn = connect_database(db_path)
        try:
            with transaction(conn, immediate=True):
                seed_demo_data(conn, seed_passwords())
        finally:
            conn.close()
    print(f"{args.command}: ok ({db_path})")


if __name__ == "__main__":
    main()
