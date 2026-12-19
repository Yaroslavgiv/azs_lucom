# AZS API — каркас Issue #11

Статус: техническая основа, не production. ТЗ 1.5: ARC-01–07, TS-01/08, SEC-02/10. Python/FastAPI и PostgreSQL — целевой вариант, подлежащий согласованию заказчиком. Ни один рабочий endpoint не открыт до реализации аутентификации и серверных областей доступа (#12–15).

## Структура

- azs/domain — типы и правила без зависимости от FastAPI/SQLAlchemy.
- azs/application — use cases и порты; CheckReadiness зависит от протокола DatabaseProbe.
- azs/infrastructure — настройки, SQLAlchemy engine, PostgreSQL probe и транзакционная граница.
- azs/presentation — HTTP, DTO и безопасные ошибки.
- azs/main.py — composition root и жизненный цикл приложения.

В будущих модулях доменные порты репозиториев и Unit of Work будут реализованы инфраструктурными адаптерами; SQLAlchemy Session не передавать в domain/application. Модели и начальная миграция добавлены в #12; см. [модель данных](docs/database.md). Не запускать create_all из приложения в production.

## Локальный запуск

Требования: Docker Compose v2 либо Python 3.12 и PostgreSQL.

```sh
cd backend
cp .env.example .env
# Заменить оба placeholder локальным паролем; URL-encode в AZS_DATABASE_URL.
docker compose up --build -d db
docker compose run --rm api alembic upgrade head
docker compose up -d api
docker compose ps
curl -f http://127.0.0.1:8000/api/v1/health/live
curl -f http://127.0.0.1:8000/api/v1/health/ready
```

OpenAPI: http://127.0.0.1:8000/openapi.json и Swagger UI /docs доступны только при AZS_DOCS_ENABLED=true и development/test. PostgreSQL не публикуется на хосте. API слушает только loopback хоста в Compose. Не использовать пример окружения для production; нет утверждённого TLS/reverse proxy, identity provider, backup или production secret store. Остановить: docker compose down (без -v, чтобы сохранить данные).

## Контракт v1

| Метод | URL | Ответ |
|---|---|---|
| GET | /api/v1/health/live | 200 status=ok |
| GET | /api/v1/health/ready | 200 status=ok или 503 status=unavailable |

Все HTTP-ответы имеют X-Correlation-ID и Cache-Control: no-store. Ошибки 4xx/5xx содержат code и correlation_id, без SQL, stack traces или credentials. Health не раскрывает детали инфраструктуры; на production ограничить доступ к health endpoints на уровне сети. Readiness проверяет SELECT 1 с таймаутами, не миграции; после #12 добавить проверку версии схемы.

## Тесты

```sh
cd backend
python -m venv .venv
# Активировать окружение.
python -m pip install '.[test]'
ruff check .
pytest
```

Без AZS_TEST_DATABASE_URL PostgreSQL integration test пропускается; в GitHub Actions запускается отдельная тестовая БД. Не задавать адрес рабочей базы. Unit-тесты используют fake, транзакционные smoke-тесты — SQLite, реальный PostgreSQL проверяется отдельно. CI также собирает Docker-образ.

## Следующие задачи

#7–9 — согласовать контракты и инфраструктуру; #12 — согласование модели и миграция legacy SQLite; #13–15 — identity, RBAC, scopes и закрепления; #20–27 — бизнес-правила и синхронизация; #32–35 — backup, мониторинг и испытания. Клиенты Flutter пока не переведены на API. Issue #11 остаётся открытым до интеграции клиента, согласования и проверки серверной среды.

### Локальный Keycloak и Flutter

См. [authentication.md](docs/authentication.md) и матрицу требований в корне
репозитория. Локальный OIDC-стек запускается отдельным Compose overlay; обычный
каркас API без OIDC не выдаёт защищённый профиль.
