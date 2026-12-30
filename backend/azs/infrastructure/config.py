from urllib.parse import urlsplit
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

from pydantic import SecretStr, field_validator, model_validator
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
    oidc_authorized_party: str = "azs-mobile"
    oidc_ca_file: str | None = None
    web_origin: str | None = None
    business_timezone: str = "UTC"
    maintenance_scheduler: bool = True

    @field_validator("business_timezone")
    @classmethod
    def validate_timezone(cls, value: str) -> str:
        try:
            ZoneInfo(value)
        except (ValueError, ZoneInfoNotFoundError):
            raise ValueError("An IANA time zone is required") from None
        return value

    @model_validator(mode="after")
    def validate_oidc(self):
        if bool(self.oidc_issuer) != bool(self.oidc_client_secret):
            raise ValueError("OIDC issuer and introspection secret must be configured together")
        if self.web_origin and not self.oidc_issuer:
            raise ValueError("Web access requires OIDC")
        return self

    @field_validator("web_origin")
    @classmethod
    def validate_web_origin(cls, value: str | None) -> str | None:
        if value is not None:
            url = urlsplit(value)
            if (url.scheme != "https" or not url.hostname or url.username or url.password
                    or url.path or url.query or url.fragment or value != f"https://{url.netloc}"
                    or "*" in value):
                raise ValueError("An exact HTTPS origin is required")
            _ = url.port
        return value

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

