# Проверки

Для Flutter 3.47.0 нужен системный SQLite. На Linux установите пакет разработки libsqlite3. Локальная web-сборка требует Node, npm и Python 3.

```sh
flutter pub get
dart format --output=none --set-exit-if-changed lib test packages
flutter analyze --fatal-infos
flutter test --coverage
flutter build apk --debug
sh scripts/build_local_web.sh
```

Команда APK проверяет компиляцию. Для запуска укажите HTTPS-адреса по [инструкции](../README.md). Для повторной web-сборки переместите прежний build/web-local.

Для серверных тестов в изолированном окружении Python 3.12 задайте AZS_TEST_DATABASE_URL в формате postgresql+psycopg для пустой одноразовой PostgreSQL 17 с именем, оканчивающимся на _test. Тесты создают и удаляют схему и требуют btree_gist. Без этой переменной интеграционные проверки пропускаются.

```sh
cd backend
python -m pip install '.[test]'
ruff check .
pytest
```

- test/security проверяет отсутствие переходного входа, доступа к общей базе и облачных зависимостей.
- test/backend_auth/report_test.dart сверяет выборку, структуру и ID строк XLSX, смену версии и отзыв доступа. Пройдите [ручную проверку отчётов](../backend/docs/reports.md).
- test/backend_auth проверяет команды, карту, фильтры, XLSX, очередь SQLite, авторизацию и выход.
- Проверка восстановления на втором экземпляре требует [отдельных параметров](../backend/docs/recovery.md).
- backend/tests/test_schema.py проверяет миграции в обе стороны, права, транзакции, параллельную фиксацию ТО, счётчики и детализацию.
- backend/tests/test_maintenance.py и test_contracts.py проверяют переход года, комбинации маркеров и границу дедлайна.

Проверки реального Keycloak и Docker перечислены в [CI](../.github/workflows/backend.yml). Пройдите также [ручной сценарий](../backend/docs/operations.md) на целевых устройствах и отдельно проверьте отзыв полномочий, разрыв соединения и повторный вход с другой учётной записью.
