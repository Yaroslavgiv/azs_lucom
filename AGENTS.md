# AGENTS.md — azs_app (mobile)

Flutter-приложение учёта заявок и ТО по АЗС (СПб + Новгород). 

**Переходное ограничение #6:** рабочие разделы и общий legacy SQLite-кэш закрыты до серверной изоляции доступа. Регистрация и доверенное администрирование описаны в [docs/security.md](docs/security.md). Описания прототипа ниже не разрешают включать рабочий доступ или cloud seed. ТЗ 1.5 требует сервер заказчика; Firebase — временный адаптер.

## Стек (обязательно соблюдать)

- Flutter / Dart `^3.11`, Material 3, тёмная glass-тема
- State: **flutter_riverpod**
- Локальный кеш: **sqflite** (`azs_app.db`)
- Облако: **Firebase** проект `my-home-chat-915a3` — Auth (email/password) + Cloud Firestore
- Sync: `lib/core/services/sync_service.dart` (pull/push + `sync_queue` / `sync_map`)
- Excel: пакет **`excel`** + **`share_plus`** (не Syncfusion, не csv)
- Карта: вендорный пакет `packages/ntk_map_view` (MapLibre: WebView на mobile, iframe на web — как в edet_gruz)
- Desktop/web: SQLite через `sqflite_common_ffi` / `sqflite_common_ffi_web` (см. `lib/core/bootstrap*.dart`)
- Web руководитель/админ: `ManagerWebShell` (Обзор / Заявки / Станции / Отчёты / Пользователи)
- Сеть: DaData Suggest (геокодинг) + Firestore sync

## Архитектура

```
lib/
  core/          # DB, models, repositories, services, providers, theme, constants
  features/      # UI по фичам (auth, map, stations, station_detail, station_info, export, shell, geocode)
  shared/        # dialogs, widgets, navigation, utils
```

- Доступ к данным **только через repositories / services**, не из UI напрямую в `_db`
- UI пишет в sqflite; репозитории ставят задачи в `SyncService` → Firestore
- Перед Excel-экспортом при online — `pullAll()` из Firestore
- Новая фича → `lib/features/<name>/`
- Providers — в `lib/core/providers/app_providers.dart` (или рядом по согласованности)
- UI-тексты на **русском**, идентификаторы кода на **английском**
- Регионы в DB: `spb`, `novgorod`

## Firebase

- Конфиг: `lib/firebase_options.dart`, `android/app/google-services.json`, `ios/Runner/GoogleService-Info.plist`
- Rules: `firestore.rules`, default-deny; не ослаблять правила до согласованной серверной изоляции
- Автоматический cloud seed запрещён; импорт данных только через согласованный административный процесс
- Регистрация создаёт ожидающего специалиста; доверенный администратор назначается уполномоченным владельцем вне клиентского кода

## Excel (критично)

Вся генерация xlsx — только `lib/core/services/export_service.dart`.
Имена файлов и схемы — совместимы с Telegram-ботом `azs_bot` (`заявки.xlsx`, `ТО.xlsx`, …).
Подробности: skill `excel-export`.

## Seed / данные

JSON assets + bump версий в seed-сервисах при изменении (fallback без сети):

| Asset | Meta key | Версия в коде |
|-------|----------|---------------|
| `assets/stations_yandex.json` | `stations_seed_version` | `StationSeedService._seedVersion` |
| `assets/operational_data.json` | `operational_data_version` | `OperationalDataSeedService._dataVersion` |
| `assets/station_equipment.json` | `equipment_data_version` | `EquipmentSeedService._dataVersion` |

В переходном режиме sync рабочих данных запрещён; целевой источник истины — сервер заказчика.

## Роли субагентов

При делегировании через Task используй промпт из `.cursor/agents/` и тип ниже.

| Роль | Task type | Когда |
|------|-----------|--------|
| explore-azs | explore | Поиск по коду, «где X?», обзор фичи |
| flutter-implementer | generalPurpose | Реализация UI/фич/репозиториев |
| excel-export-agent | generalPurpose | Любые изменения xlsx / ExportService |
| data-pipeline-agent | generalPurpose | Seed JSON, scripts/, миграции schema |
| maps-geo-agent | generalPurpose | Карта, маркеры, DaData, geolocator, deep links |
| shell-runner | shell | flutter analyze / test / pub get |
| security-reviewer | security-review | Только по явной просьбе security review |
| bugbot-reviewer | bugbot | Только по явной просьбе Bugbot review |

Отвечай пользователю **по-русски**.

## Секреты

- `DADATA_TOKEN` / `DADATA_SECRET` не должны попадать в Flutter; геокодирование через будущую серверную интеграцию
- Не печатать секреты в чат и логи
- Не предлагать коммитить keystore / `local.properties` с паролями
- `google-services.json` / `firebase_options.dart` — клиентский конфиг Firebase (не класть service account JSON в репозиторий)
