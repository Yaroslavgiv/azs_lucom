# Issue #13 — локальная авторизация

Локальный проект Docker Compose, отдельная БД приложения и отдельная БД Keycloak.
Никаких обращений к Firebase, реальным данным или серверу заказчика. Не переносить
этот Compose и его сертификаты в production.

## Запуск (локальный компьютер)
1. Установить Docker Compose и OpenSSL. В каталоге backend выполнить
   `sh keycloak/init-local.sh`. Указанный скрипт создаёт новые случайные секреты,
   локальную CA с отдельными сертификатами API/Keycloak; повторный запуск не
   перезаписывает существующие данные.
2. Добавить в локальный hosts: `127.0.0.1 keycloak.azs.test api.azs.test`.
   Доверить только локальную тестовую CA (`.local-tls/ca.pem`) в отдельной тестовой
   среде/устройстве. Не отключать TLS-проверку. Удалить доверие после тестирования.
3. `docker compose --env-file .env.local -p azs-local-auth -f compose.yaml -f compose.keycloak.yaml up -d --build`.
   API применяет Alembic upgrade head. API https://api.azs.test:8000/docs,
   Keycloak https://keycloak.azs.test:8443/admin/. Оба порта только loopback.
4. Войти в отдельную локальную консоль Keycloak как azs-local-admin; пароль взять
   из локального .env.local, не публиковать его. Создать тестовых пользователей
   realm azs-local, задать временный пароль, для руководителя/администратора
   назначить Configure OTP. В базе приложения привязать **точный Keycloak UUID**
   (claim sub) к учетной записи с согласованной ролью. Никакой автопривязки по email.
   Пример для локальной базы (вставить UUID тестового пользователя из консоли):
   ```sql
   INSERT INTO users (id, identity_subject, display_name, role_code, status)
   VALUES (gen_random_uuid(), '<test-keycloak-user-id>', 'Тестовый специалист', 'specialist', 'approved');
   ```
   Не использовать запрос на реальных данных. Учётные записи в Keycloak и приложении
   независимы: роли приложения хранятся в PostgreSQL, а не в параметрах клиента.
5. Flutter Android/iOS: тестовое устройство должно разрешать указанные DNS имена
   до тестового localhost-туннеля/сервера и доверять тестовой CA для AppAuth и HTTP.
   Не расширять сетевую доступность Compose по умолчанию. Сборка:
   ```sh
   flutter run --dart-define=AZS_BACKEND_MODE=true \
     --dart-define=AZS_OIDC_ISSUER=https://keycloak.azs.test:8443/realms/azs-local \
     --dart-define=AZS_API_URL=https://api.azs.test:8000
   ```
   Native AppAuth выполняет Authorization Code + PKCE, системный браузер,
   точный callback; режим новой системы не инициализирует Firebase/SQLite/seed.
   Windows/Linux/Web пока закрыты (отдельный клиент и callback требуют проверки).
   Токены хранятся только в памяти, refresh по запросу, без фонового обновления.
6. Выход завершает локальную сессию и инициирует RP-initiated logout. При сбое
   внешнего logout токены всё равно удалены из памяти; администратор может
   завершить сессию в Keycloak. Для отзыва пользовательского доступа выставить
   статус disabled и завершить сессии Keycloak; проверка PostgreSQL и introspection
   выполняется на каждом защищённом запросе. Восстановление пароля только через
   администратора Keycloak, самообслуживание отключено.

## Безопасность и приёмка
- Access token 300 сек, idle 1800 сек, max 43200 сек. Проверяются подпись RS256,
  issuer, audience, azp, sid, sub, typ, TTL, ACR и онлайн introspection.
- Руководителю и администратору сервер не выдаёт профиль без подписанного
  ACR=2; Flutter выполняет step-up. Специалист может войти с ACR=1.
- Роли и разрешения читаются только из базы; профиль требует profile.read.
  Выдача областей управления/отдела не является фильтром объектов: каждый
  будущий прикладной endpoint обязан проверять область на сервере (#14).
- Обязательное MFA в реальном браузерном сценарии, отзыв сессии, истечение
  токенов, восстановления, политика блокировок и паролей, проверка сборок
  устройств — обязательные отдельные критерии; не считать их принятыми.
- Параметры политики паролей/блокировки и устройство доступа к локальной сети
  остаются предметом обследования; production-конфигурацию не использовать.
- CI: Ruff / pytest / PostgreSQL / Docker build, отдельный Compose TLS smoke,
  Flutter format/analyze/tests/Android build. Smoke не равен полной E2E-приёмке.
