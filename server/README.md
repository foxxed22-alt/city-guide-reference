# Локальный FastAPI-стенд «Городской квест»

Самодостаточный учебный API для ЛР 10–14a. Он не использует внешние аккаунты,
публикацию или сетевые сервисы; каталог, сессии и прогресс хранятся в памяти
процесса и сбрасываются при остановке сервера.

## Запуск

```bash
python3 -m venv .venv
. .venv/bin/activate
pip install -r requirements.txt
uvicorn app:app --host 127.0.0.1 --port 8000
```

Swagger UI: `http://127.0.0.1:8000/docs`.

Режим выбирается переменной `QUEST_MODE`:

- `demo` (по умолчанию) — каталог и CRUD доступны без входа; личные операции
  прогресса и snapshot всё равно требуют учебную сессию;
- `protected` — все операции `/api/v1/routes*` требуют Bearer-токен.

Срок токена задаётся `QUEST_TOKEN_TTL` в секундах, по умолчанию 3600. Для
короткого сценария истечения можно запустить, например, `QUEST_TOKEN_TTL=20`.

## Учебные пользователи

Пользователи `walker-one` и `walker-two` входят в локальный стенд. Назначьте
пароли через скрытый ввод в Bash перед запуском:

```bash
read -r -s -p 'Пароль walker-one: ' QUEST_WALKER_ONE_PASSWORD; printf '\n'
read -r -s -p 'Пароль walker-two: ' QUEST_WALKER_TWO_PASSWORD; printf '\n'
export QUEST_WALKER_ONE_PASSWORD QUEST_WALKER_TWO_PASSWORD
```

Стенд не включает пароли по умолчанию. В отчёты и журналы вносятся только
результаты запросов без паролей и токенов.

Для защищённого режима запустите Uvicorn с TLS-сертификатом, которому доверяет
тестовое устройство. Имя в сертификате должно совпадать с хостом в
`QUEST_API_BASE`.

```bash
QUEST_MODE=protected uvicorn app:app --host 0.0.0.0 --port 8443 \
  --ssl-certfile /path/to/certificate.pem --ssl-keyfile /path/to/private-key.pem
```

`QUEST_PROFILE=12` добавляет к Q01 вторую точку для проверки «1 из 2».
Профиль `13` по умолчанию оставляет одну точку для проверки завершения и кеша.
Для demo из Flutter Web задайте `QUEST_WEB_ORIGINS=http://localhost:5000`
и запустите клиент с `--web-port=5000`.

## Контракт API

### Сессия

- `POST /api/v1/session` — вход. Тело: `{"username":"walker-one","password":"<пароль из переменной окружения>"}`.
  Успех `200`: `{"user_id":"walker-one","access_token":"...","expires_in":3600}`.
  Неверная пара — `401`.
- `GET /api/v1/session` — проверка токена из `Authorization: Bearer ...`; успех
  `200`: `user_id`, `expires_in`. Недействительный или истёкший токен — `401`.
- `DELETE /api/v1/session` — отзыв текущего токена, пустой `204`.

### Каталог и CRUD

- `GET /api/v1/routes?q=&difficulty=&offset=0&limit=20&search_in=title`
  возвращает страницу `{"items":[...],"next_offset":2|null}`. Пустая выдача —
  валидный `200` с `items: []`. По умолчанию `q` ищет по названию; для Q01
  поддержан `search_in=title_or_district`, добавляющий район.
- `GET /api/v1/routes/{id}` — карточка с `checkpoints`; отсутствующий ID — `404`.
- `POST /api/v1/routes` — создание, `201`, тело карточки и заголовок `Location`.
- `PATCH /api/v1/routes/{id}` — частичное обновление. Отсутствующий ключ не
  меняет значение; явный `"estimated_minutes": null` очищает оценку времени.
- `DELETE /api/v1/routes/{id}` — пустой `204`; повторное чтение даёт `404`.

Обязательные строки `title`, `district` должны быть непустыми. `difficulty` —
`easy`, `medium` или `hard`. `estimated_minutes` — положительное целое либо
`null`. По индивидуальному правилу Q01 сложный (`hard`) маршрут требует оценку
не менее 30 минут. Предметные нарушения возвращают `422` со структурой
`detail[]`, где `loc` имеет вид `["body","estimated_minutes"]`.

### Прогресс и snapshot

Эти операции персональные и требуют Bearer-токен в обоих режимах:

- `GET /api/v1/routes/{id}/progress` — прогресс текущего пользователя:
  `route_id`, `completed_checkpoint_ids`, `completed_count`, `total_count`,
  `next_checkpoint_id`, `updated_at`.
- `PUT /api/v1/routes/{id}/progress/{checkpoint_id}` — отметка без тела.
  Точки проходятся по `position`. Правильная отметка возвращает `200` с новым
  прогрессом; повтор уже отмеченной точки идемпотентен. Попытка пропустить
  предыдущую точку — `409` с текущим серверным прогрессом в `details.progress`;
  точка другого маршрута — `404`.
- `GET /api/v1/routes/{id}/snapshot` — единый объект `{"route":...,"progress":...}`
  с подсказками и прогрессом текущего пользователя. `route.id` и
  `progress.route_id` совпадают с запрошенным ID.

Прогресс `walker-one` и `walker-two` хранится независимо.

### Карта

`GET /api/v1/routes/{id}/map` возвращает GeoJSON `FeatureCollection`: линию
`LineString` с `properties.kind == "route"` и точки `Point` с
`properties.kind == "checkpoint"`, `id`, `title`, `position`. Координаты идут в
порядке `[долгота, широта]`. Для маршрута без учебной геометрии возвращается
`404` с кодом `map_not_found`.

## Исходные данные Q01

Первый серверный порядок выбран для контрольного сценария ЛР 10:
`courtyard-signs`, `market-secrets`, `tram-trail`. Запись Q01:

```json
{
  "id": "market-secrets",
  "title": "Секреты старого рынка",
  "district": "Торговые ряды",
  "difficulty": "medium",
  "estimated_minutes": 25
}
```

У `tram-trail` две упорядоченные точки `tram-depot` и `tram-clock`; это даёт
контрольный сценарий `1 из 2`, `409` при пропуске и `next_checkpoint_id: null`
после завершения. У `market-secrets` для Q01 одна точка `market-gate`.

## Контрактные тесты и реальный прогон

```bash
python3 -m venv .venv
. .venv/bin/activate
pip install -r requirements-dev.txt
pytest -q
```

Для проверки настоящего HTTP-сервера:

```bash
uvicorn app:app --host 127.0.0.1 --port 8000
curl 'http://127.0.0.1:8000/api/v1/routes?limit=2'
```

Тесты используют `fastapi.testclient.TestClient` и проверяют контракт без
внешних сервисов.
