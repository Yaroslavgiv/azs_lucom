"""Logical PostgreSQL backup and verification for an isolated restore drill."""

import argparse
import hashlib
import json
import os
import re
import subprocess
from datetime import UTC, datetime
from pathlib import Path

import psycopg
from psycopg import sql

ARCHIVE = "application.dump"
MANIFEST = "manifest.json"
FORMAT = 1


class BackupError(Exception):
    pass


def database_name(*, drill: bool) -> str:
    name = os.environ.get("PGDATABASE", "")
    if not re.fullmatch(r"[A-Za-z0-9_]{1,63}", name) or (
        drill and not name.endswith("_restore_test")
    ):
        raise BackupError("Invalid PGDATABASE or unsafe test target")
    if os.getenv("PGSERVICE") or not os.getenv("PGHOST") or not os.getenv("PGUSER"):
        raise BackupError("Use explicit libpq environment variables")
    return name


def fingerprint(db: psycopg.Connection) -> dict:
    db.execute("SET LOCAL TIME ZONE 'UTC'")
    db.execute("SET LOCAL DateStyle TO 'ISO, YMD'")
    db.execute("SET LOCAL extra_float_digits TO 3")
    db.execute("SET LOCAL search_path TO pg_catalog")
    tables = db.execute("""
        SELECT c.relname, array_agg(a.attname ORDER BY k.ord)
        FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
        LEFT JOIN pg_index i ON i.indrelid=c.oid AND i.indisprimary
        LEFT JOIN LATERAL unnest(i.indkey) WITH ORDINALITY AS k(num,ord) ON true
        LEFT JOIN pg_attribute a ON a.attrelid=c.oid AND a.attnum=k.num
        WHERE n.nspname='public' AND c.relkind IN ('r','p')
        GROUP BY c.relname
    """).fetchall()
    required = {
        "alembic_version",
        "stations",
        "station_assignments",
        "requests",
        "maintenance",
        "equipment",
        "equipment_history",
        "audit_events",
    }
    if not required.issubset({name for name, _ in tables}):
        raise BackupError("Missing application tables")
    result = {}
    for name, keys in tables:
        if not all(keys):
            raise BackupError("Unsupported table without primary key")
        # A binary COPY stream has stable field boundaries, independent of network chunks.
        query = sql.SQL(
            "COPY (SELECT to_jsonb(t)::text FROM public.{} t ORDER BY {}) TO STDOUT (FORMAT binary, ENCODING 'UTF8')"
        ).format(
            sql.Identifier(name),
            sql.SQL(", ").join(
                sql.SQL('t.{}::text COLLATE "C"').format(sql.Identifier(k)) for k in keys
            ),
        )
        digest = hashlib.sha256()
        with db.cursor() as cursor:
            with cursor.copy(query) as data:
                for block in data:
                    digest.update(block)
            result[name] = {"rows": cursor.rowcount, "sha256": digest.hexdigest()}
    links = db.execute("""
        SELECT conrelid::regclass::text, conname, pg_get_constraintdef(oid), convalidated
        FROM pg_constraint WHERE connamespace='public'::regnamespace AND contype='f'
        ORDER BY conrelid::regclass::text COLLATE "C", conname COLLATE "C"
    """).fetchall()
    if not links or not all(link[-1] for link in links):
        raise BackupError("Missing or unvalidated foreign keys")
    return {
        "tables": result,
        "foreign_keys": len(links),
        "constraints_sha256": hashlib.sha256(json.dumps(links).encode()).hexdigest(),
    }


def _digest(file):
    return hashlib.file_digest(file, "sha256").hexdigest()


def create(directory: Path) -> dict:
    name = database_name(drill=False)
    directory.mkdir(mode=0o700, exist_ok=False)
    archive = directory / ARCHIVE
    with psycopg.connect(dbname=name) as db:
        db.execute("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ, READ ONLY")
        snapshot = db.execute("SELECT pg_export_snapshot()").fetchone()[0]
        created = datetime.now(UTC).isoformat()
        with archive.open("xb") as target:
            subprocess.run(
                [
                    "pg_dump",
                    "--no-password",
                    "--format=custom",
                    "--no-privileges",
                    "--no-owner",
                    "--snapshot",
                    snapshot,
                    "--dbname",
                    name,
                ],
                stdout=target,
                stderr=subprocess.PIPE,
                check=True,
            )
            os.fsync(target.fileno())
        state = fingerprint(db)
    with archive.open("rb") as source:
        checksum = _digest(source)
    result = {"format": FORMAT, "created_at": created, "archive_sha256": checksum, "state": state}
    with (directory / MANIFEST).open("x", encoding="utf-8") as file:
        json.dump(result, file, indent=2, sort_keys=True)
        file.flush()
        os.fsync(file.fileno())
    return result


def restore_test(directory: Path) -> dict:
    """Only for a trusted local backup and a newly provisioned, empty test database."""
    name = database_name(drill=True)
    expected = json.loads((directory / MANIFEST).read_text(encoding="utf-8"))
    with (directory / ARCHIVE).open("rb") as source:
        if expected["format"] != FORMAT or _digest(source) != expected["archive_sha256"]:
            raise BackupError("Invalid archive")
        source.seek(0)
        with psycopg.connect(dbname=name) as db:
            if db.execute("""SELECT EXISTS(
                SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
                WHERE n.nspname NOT LIKE 'pg_%' AND n.nspname<>'information_schema'
            )""").fetchone()[0]:
                raise BackupError("Target must be empty")
        subprocess.run(
            [
                "pg_restore",
                "--no-password",
                "--no-owner",
                "--no-privileges",
                "--single-transaction",
                "--exit-on-error",
                "--dbname",
                name,
            ],
            stdin=source,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.PIPE,
            check=True,
        )
    with psycopg.connect(dbname=name) as db:
        db.execute("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ, READ ONLY")
        if fingerprint(db) != expected["state"]:
            raise BackupError("Restored data differ from source")
    return expected


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=["create", "restore-test"])
    parser.add_argument("directory", type=Path)
    args = parser.parse_args()
    os.umask(0o077)
    try:
        job = create if args.command == "create" else restore_test
        result = job(args.directory)
        state = result["state"]
        print(
            json.dumps(
                {
                    "command": args.command,
                    "created_at": result["created_at"],
                    "tables": len(state["tables"]),
                    "rows": sum(item["rows"] for item in state["tables"].values()),
                    "foreign_keys": state["foreign_keys"],
                }
            )
        )
    except (
        OSError,
        ValueError,
        TypeError,
        KeyError,
        psycopg.Error,
        subprocess.CalledProcessError,
        BackupError,
    ):
        parser.exit(
            1, "Backup operation failed. Check connection, archive, schema and destination.\n"
        )


if __name__ == "__main__":
    main()
