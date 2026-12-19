from pydantic import SecretStr, field_validator
from pydantic_settings import BaseSettings, SettingsConfigDict
from sqlalchemy.engine import make_url
from sqlalchemy.exc import ArgumentError


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_prefix="AZS_", extra="ignore", hide_input_in_errors=True)

    database_url: SecretStr
    environment: str = "development"
    docs_enabled: bool = False
    oidc_issuer: str | None = None
    oidc_audience: str = "azs-api"
    oidc_client_id: str = "azs-api"
    oidc_client_secret: SecretStr | None = None

    @field_validator("database_url")
    @classmethod
    def validate_database_url(cls, value: SecretStr) -> SecretStr:
        try:
            url = make_url(value.get_secret_value())
            valid = url.drivername == "postgresql+psycopg" and bool(url.host and url.database)
        except (ArgumentError, ValueError):
            valid = False
        if not valid:
            raise ValueError("A PostgreSQL psycopg URL is required")
        return value

    @field_validator("environment")
    @classmethod
    def validate_environment(cls, value: str) -> str:
        if value not in {"development", "test", "staging", "production"}:
            raise ValueError("Unsupported environment")
        return value
