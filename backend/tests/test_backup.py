import json

import pytest

from azs import backup


@pytest.fixture
def local(monkeypatch):
    monkeypatch.setenv("PGUSER", "test")
    monkeypatch.setenv("PGHOST", "127.0.0.1")
    monkeypatch.delenv("PGSERVICE", raising=False)
    monkeypatch.setenv("PGDATABASE", "azs_restore_test")
    monkeypatch.setattr(
        backup.psycopg, "connect", lambda **kw: pytest.fail("No DB access expected")
    )
    monkeypatch.setattr(
        backup.subprocess, "run", lambda *a, **kw: pytest.fail("No restore expected")
    )


@pytest.mark.parametrize(
    "target", ["", "azs", "azs_test", "dbname=azs_restore_test", "x_restore_test/"]
)
def test_restore_refuses_unsafe_target(local, monkeypatch, tmp_path, target):
    monkeypatch.setenv("PGDATABASE", target)
    with pytest.raises(backup.BackupError):
        backup.restore_test(tmp_path)


def test_refuse_service_override(local, monkeypatch, tmp_path):
    monkeypatch.setenv("PGSERVICE", "unexpected")
    with pytest.raises(backup.BackupError):
        backup.restore_test(tmp_path)


def test_backup_never_overwrites(local, tmp_path):
    original = tmp_path / backup.ARCHIVE
    original.write_bytes(b"original")
    with pytest.raises(FileExistsError):
        backup.create(tmp_path)
    assert original.read_bytes() == b"original"


def test_reject_damaged_archive_before_contacting_db(local, tmp_path):
    (tmp_path / backup.ARCHIVE).write_bytes(b"truncated")
    (tmp_path / backup.MANIFEST).write_text(
        json.dumps({"format": backup.FORMAT, "archive_sha256": "0" * 64})
    )
    with pytest.raises(backup.BackupError):
        backup.restore_test(tmp_path)
