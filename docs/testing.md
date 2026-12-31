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

### Чтение web-клиента из nginx

Выполните `(umask 077 && sh scripts/build_local_web.sh)` на Linux при отсутствии старого каталога. Сборка проверяет обязательные файлы, исключает старые служебные файлы SQLite и задаёт права только в выходном каталоге. При проверке статических файлов команда ниже не должна вывести ни одного пути.

```sh
find build/web-local \( -type d ! -perm 0755 \) -o \( -type f ! -perm 0644 \) -o -type l
```

На [локальном стенде](../backend/docs/web.md) после запуска nginx проверьте ответы HTTPS. В корне проекта выполните

```sh
set -e
for asset in index.html flutter_bootstrap.js azs_identity.js vendor/keycloak/keycloak.js main.dart.js canvaskit/canvaskit.wasm; do
  curl --fail --silent --show-error --cacert backend/.local-tls/ca.pem \
    "https://web.azs.test:9443/$asset" | cmp - "build/web-local/$asset"
done
```

После повторной сборки пересоздайте контейнер web, чтобы Docker смонтировал новый каталог. Ошибка 404 вместе с `Permission denied` в журнале nginx указывает на проблему чтения или прохода по пути. Не меняйте права на корень проекта, .env.local или каталог сертификатов.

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
