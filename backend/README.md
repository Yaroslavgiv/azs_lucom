# АЗС — отдельный сервис API

FastAPI, SQLAlchemy, PostgreSQL, Alembic и Keycloak. Сервис не требует Flutter SDK и может собираться из каталога backend. Защищённые маршруты без настройки OIDC отвечают 401. Для запуска с входом используйте [локальный стенд](docs/authentication.md), для браузера — [web](docs/web.md).

| Область | Описание |
|---|---|
| Обзор, ТО, SLA, фильтры, демонстрация | [Проверка операций](docs/operations.md) |
| Реестр и доступ | [Организация](docs/organization.md), [АЗС](docs/stations.md), [закрепления](docs/assignments.md) |
| Пользователи и роли | [Администрирование](docs/administration.md) |
| Резервирование | [Создание и проверка копии PostgreSQL](docs/recovery.md) |
| Отчёты | [Заявки и оборудование, фильтры и XLSX](docs/reports.md) |
| Оборудование | [Карточки и история](docs/equipment.md) |
| Заявки | [Команды и переходы](docs/requests.md) |
| PostgreSQL | [Модель и миграции](docs/database.md) |

## Структура

- azs/domain — типы и правила без зависимости от FastAPI/SQLAlchemy.
- azs/application — use cases и порты; CheckReadiness зависит от протокола DatabaseProbe.
- azs/infrastructure — настройки, SQLAlchemy engine, PostgreSQL probe и транзакционная граница.
- azs/presentation — HTTP, DTO и безопасные ошибки.
- azs/main.py — composition root и жизненный цикл приложения.

В будущих модулях доменные порты репозиториев и Unit of Work будут реализованы инфраструктурными адаптерами; SQLAlchemy Session не передавать в domain/application. Модели и начальная миграция добавлены в #12; см. [модель данных](docs/database.md). Не запускать create_all из приложения в production.

## Локальный запуск без OIDC для проверки соединения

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

Состояние и оставшиеся работы перечислены в [сверке ТЗ](../docs/status.md).
