import os

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import text

from azs.infrastructure.config import Settings
from azs.infrastructure.database import TransactionManager, build_engine
from azs.main import create_app


@pytest.mark.skipif(not os.getenv("AZS_TEST_DATABASE_URL"), reason="PostgreSQL test service not configured")
def test_postgres_readiness_and_transaction():
    settings = Settings(database_url=os.environ["AZS_TEST_DATABASE_URL"], environment="test")
    engine = build_engine(settings)
    try:
        with TransactionManager(engine).begin() as session:
            assert session.execute(text("SELECT 1")).scalar_one() == 1
        with TestClient(create_app(settings)) as client:
            assert client.get("/api/v1/health/ready").status_code == 200
    finally:
        engine.dispose()
