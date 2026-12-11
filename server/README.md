# Эталонный backend «Городской гид для прогулок»

FastAPI + SQLite backend для мобильного приложения с двумя предметными сущностями:

- **route** — основная карточка прогулочного маршрута;
- **checkpoint** — упорядоченная контрольная точка маршрута.

Предметное действие: отметка контрольных точек строго в порядке маршрута.
Публичный HTTP-контракт совместим с Flutter-клиентом из `lib/data/quest_api.dart`:
`/api/v1/session`, `/api/v1/routes`, `/progress`, `/snapshot`, `/map`.

## Версии и зависимости

Проверено локально:

- Python 3.12;
- FastAPI 0.115.6;
- Uvicorn 0.32.1;
- pytest 8.3.4;
- httpx 0.28.1;
- SQLite из стандартной библиотеки Python.

Внешняя БД и дополнительные Python-пакеты не нужны.

## Конфигурация через окружение

| Переменная | Назначение | Значение по умолчанию |
|---|---|---|
| `DATABASE_URL` | Основной путь SQLite. Поддерживаются `sqlite:///city_quest.db` и `sqlite:////absolute/path.db` | `sqlite` файл `city_quest.db` рядом с сервером |
| `QUEST_DATABASE_URL` | Fallback, если `DATABASE_URL` не задан | — |
| `QUEST_TOKEN_TTL` | Срок жизни Bearer token, секунды | `3600` |
| `QUEST_WALKER_ONE_PASSWORD` | Пароль первичного seed-аккаунта `walker-one` | нет; нужен при создании отсутствующего пользователя |
| `QUEST_WALKER_TWO_PASSWORD` | Пароль первичного seed-аккаунта `walker-two` | нет; нужен при создании отсутствующего пользователя |
| `QUEST_SEED_DEMO` | Загружать ли повторяемые demo-данные при старте API | `true` |
| `QUEST_WEB_ORIGINS` | Необязательные CORS origins через пробел | пусто, CORS не включён |

Пароли нигде не хранятся в открытом виде. В БД сохраняется только PBKDF2-HMAC-SHA256
(`pbkdf2_sha256`, 120000 итераций, случайная соль). Bearer token хранится как SHA-256 digest,
имеет `expires_at` и отзывается через `revoked_at` при logout.

## Чистый запуск

```bash
cd .quest-work/reference/server
python3.12 -m venv .venv
.venv/bin/python -m pip install -r requirements-dev.txt

export DATABASE_URL='sqlite:///city_quest.db'
export QUEST_TOKEN_TTL=3600
export QUEST_WALKER_ONE_PASSWORD='<учебный пароль walker-one>'
export QUEST_WALKER_TWO_PASSWORD='<учебный пароль walker-two>'

# актуальная схема + повторяемые demo-данные
.venv/bin/python manage.py init

# старт API; объект app инициализируется лениво при ASGI startup
.venv/bin/uvicorn app:app --host 127.0.0.1 --port 8000
```

OpenAPI и Swagger UI: `http://127.0.0.1:8000/docs`.
Для Android Emulator локальный backend обычно доступен как `http://10.0.2.2:8000`.
Для защищённой проверки нужно поставить API за HTTPS reverse proxy или передать uvicorn
реальные TLS-сертификаты через `--ssl-certfile`/`--ssl-keyfile`; адрес API остаётся внешней
runtime-настройкой клиента, проверку сертификата отключать не нужно.

Отдельные операции:

```bash
# только миграция схемы к актуальной версии
.venv/bin/python manage.py migrate

# только повторяемая загрузка demo-данных (схема при этом тоже проверяется)
.venv/bin/python manage.py seed
```

Приложение также автоматически выполняет migrate + seed при создании ASGI app, если
`QUEST_SEED_DEMO` не отключён. Повторный seed не дублирует пользователей, маршруты и точки. Инициализация помечается в `seed_state` на аккаунт в той же транзакции, поэтому автоматический seed при restart не восстанавливает демонстрационный route, уже удалённый через API.

## Схема БД и ограничения

Актуальная схема: `PRAGMA user_version = 2`. На каждом подключении выполняется
`PRAGMA foreign_keys = ON` — это обязательное SQLite-свойство именно соединения.

### users

| Поле | Назначение/ограничение |
|---|---|
| `id` | `INTEGER PRIMARY KEY` |
| `login` | `TEXT NOT NULL UNIQUE` |
| `password_hash` | `TEXT NOT NULL`, только PBKDF2 hash |
| `created_at` | `TEXT NOT NULL`, UTC ISO-8601 |

### sessions

| Поле | Назначение/ограничение |
|---|---|
| `token_hash` | `TEXT PRIMARY KEY`, SHA-256 digest bearer token |
| `user_id` | `INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE` |
| `created_at` | `TEXT NOT NULL` |
| `expires_at` | `REAL NOT NULL`, Unix time |
| `revoked_at` | `TEXT NULL`; заполненное значение означает завершённую сессию |

### routes

| Поле | Назначение/ограничение |
|---|---|
| `id` | `TEXT PRIMARY KEY`, серверный slug |
| `owner_id` | `INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE` |
| `title`, `district` | `TEXT NOT NULL` |
| `difficulty` | `easy`, `medium` или `hard`, `CHECK` |
| `estimated_minutes` | `NULL` или положительное целое |
| `created_at`, `updated_at` | `TEXT NOT NULL` |
| `line_geojson` | optional JSON LineString coordinates для учебной карты |

### checkpoints

| Поле | Назначение/ограничение |
|---|---|
| `route_id` | часть составного PK, `REFERENCES routes(id) ON DELETE CASCADE` |
| `id` | часть составного PK `(route_id, id)` |
| `title`, `hint` | `TEXT NOT NULL` |
| `position` | положительный порядковый номер, `UNIQUE(route_id, position)` |
| `latitude`, `longitude` | optional координаты для GeoJSON |

Связанная точка всегда принадлежит родительскому маршруту. При удалении route дочерние
checkpoints и progress удаляются каскадно правилами FK.

### progress

| Поле | Назначение/ограничение |
|---|---|
| `user_id` | часть составного PK, `REFERENCES users(id) ON DELETE CASCADE` |
| `route_id` | часть составного PK, `REFERENCES routes(id) ON DELETE CASCADE` |
| `checkpoint_id` | часть составного PK; составной FK `(route_id, checkpoint_id)` на checkpoints |
| `completed_at` | время успешной отметки |

`PRIMARY KEY(user_id, route_id, checkpoint_id)` физически исключает дубли отметок.

Служебная таблица `seed_state(seed_key PRIMARY KEY, seeded_at NOT NULL)` фиксирует однократную инициализацию demo-аккаунта. Она нужна только для идемпотентности и семантики «не воскрешать удалённые записи».

## Миграция v1 → v2

Версия схемы хранится в `PRAGMA user_version`.

- чистая база сразу создаётся как v2;
- v1 не содержала `routes.updated_at`;
- переход v1 → v2 добавляет `updated_at`, заполняет его из `created_at`, не переписывает
  `users.id`, `routes.id` и IDs checkpoints;
- после миграции проверяется чтение старых строк и создание новых записей;
- SQL создания legacy v1 сохранён в `create_legacy_v1_schema()` исключительно для
  воспроизводимого миграционного теста.

Проверочный тест:

```bash
.venv/bin/python -m pytest -q tests/test_persistence.py -k migration
```

## Demo-данные

Повторяемая загрузка создаёт два аккаунта и не перезаписывает существующие строки.

### walker-one

1. `courtyard-signs` — `Знаки старых дворов`, easy, пустой список checkpoints;
2. `market-secrets` — `Секреты старого рынка`, medium, 25 минут, Q01; две ordered points:
   `market-gate` → `market-rows`;
3. `tram-trail` — `Тропа старого трамвая`, medium, 40 минут, две ordered points.

### walker-two

1. `river-letters` — две ordered points;
2. `north-lookouts` — hard, 45 минут, две ordered points;
3. `arcade-passages` — пустой список checkpoints.

Каталоги полностью разделены по `owner_id`: чужая запись для второго аккаунта не отличается
от несуществующей и возвращает 404.

## HTTP contract

Аутентификация всех операций каталога/CRUD/progress/map/snapshot обязательна:
`Authorization: Bearer <token>`.

| Метод и путь | Результат |
|---|---|
| `POST /api/v1/session` | 200 `{user_id, access_token, expires_in}` либо 401 `invalid_credentials` |
| `GET /api/v1/session` | 200 `{user_id, expires_in}` |
| `DELETE /api/v1/session` | 204 без тела; токен отзывается |
| `GET /api/v1/routes` | owner-scoped страница `{items, next_offset}`; query `q`, `difficulty`, `offset`, `limit`, `search_in=title|title_or_district` |
| `POST /api/v1/routes` | 201, сервер назначает `id` и `owner_id`, возвращает запись и `Location` |
| `GET /api/v1/routes/{id}` | 200 запись с ordered checkpoints либо 404 |
| `PATCH /api/v1/routes/{id}` | partial update; omitted fields не меняются; explicit `estimated_minutes:null` очищает значение |
| `DELETE /api/v1/routes/{id}` | 204 без тела, cascade дочерних строк |
| `GET /api/v1/routes/{id}/progress` | текущее состояние прогресса владельца |
| `PUT /api/v1/routes/{id}/progress/{checkpoint_id}` | ordered mark; 200 с новым состоянием |
| `GET /api/v1/routes/{id}/snapshot` | composite `{route, progress}` |
| `GET /api/v1/routes/{id}/map` | GeoJSON FeatureCollection либо 404 `map_not_found` |

Правило Q01: `hard` route требует `estimated_minutes >= 30`. Нарушение возвращает 422
в стандартной для клиента форме списка:

```json
{
  "detail": [
    {
      "loc": ["body", "estimated_minutes"],
      "msg": "для сложного маршрута нужно не менее 30 минут",
      "type": "value_error"
    }
  ]
}
```

Ошибки доменного уровня имеют объектный detail:

- 401: `invalid_token` для отсутствующего/просроченного/отозванного Bearer token,
  `invalid_credentials` для неверного логина или пароля;
- 404: `route_not_found`, `checkpoint_not_found`, `map_not_found`;
- 409: `checkpoint_order_conflict` с `details.expected_checkpoint_id` и полным progress;
- 422: стандартный FastAPI/Pydantic list `loc/msg/type` для validation errors.

## Атомарность ordered progression и повтор

Проверка владельца, существования точки, текущего `next_checkpoint_id` и insert progress
выполняются в одной SQLite транзакции `BEGIN IMMEDIATE`. Поэтому решение, зависящее от уже
сохранённых строк, и изменение сериализуются на уровне БД.

Повторный `PUT` уже отмеченной checkpoint является **документированно идемпотентным**:
сервер не создаёт дубль, не меняет `completed_at`/`updated_at` и возвращает 200 с ранее
сохранённым состоянием. Если точка ещё не является текущей ожидаемой, возвращается 409.

## Тесты

```bash
cd .quest-work/reference/server
.venv/bin/python -m pytest -q
```

Фактический результат после реализации:

```text
23 passed, 1 warning
```

Покрыто:

- login/session/logout/revocation/expiry;
- owner-scoped 401/404;
- pagination/search/filter с точными query-режимами клиента;
- CRUD, `Location`, partial PATCH, explicit null для estimated_minutes и отказ null для non-null полей;
- validation 422 и правило hard route;
- ordered progress, 409, idempotent repeat;
- snapshot consistency и GeoJSON shape;
- restart persistence и живость неистёкшего token после пересоздания app;
- migration v1 → v2, сохранность IDs и создание новой записи после миграции;
- repeatable seeds, отсутствие дублей и отсутствие воскрешения удалённого seed-route после restart;
- per-connection foreign keys и cascade delete.

Единственное предупреждение pytest исходит из starlette TestClient (`anyio` deprecation)
и не влияет на runtime API.
