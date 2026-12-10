# Управление reasoning по профилям

[English](../reasoning.md)

В `postgresql_openai` 0.4.7 настройки reasoning используют имя из
`ai.model_profile.profile`. Имя модели из `ai.model_profile.model` передаётся
провайдеру. Каждому профилю можно задать режимы, которые поддерживает его endpoint.

## Настройка профиля

Администратор заполняет `ai.model_profile.reasoning_modes`. Ключами могут быть
`off`, `on`, `minimal`, `low`, `medium`, `high`, `xhigh`, `max`. Каждому ключу
соответствует один параметр запроса. Поддерживаются пути
`chat_template_kwargs.enable_thinking` (boolean),
`chat_template_kwargs.reasoning_effort` и `reasoning_effort` (непустая строка).
Укажите только режимы, которые принимает конкретный endpoint.

```sql
UPDATE ai.model_profile
SET reasoning_modes = '{
  "off": {"chat_template_kwargs": {"enable_thinking": false}},
  "on":  {"chat_template_kwargs": {"enable_thinking": true}}
}'::jsonb
WHERE profile = 'qwen_local';

UPDATE ai.model_profile
SET reasoning_modes = '{
  "off":  {"chat_template_kwargs": {"reasoning_effort": "no_think"}},
  "on":   {"chat_template_kwargs": {"reasoning_effort": "high"}},
  "high": {"chat_template_kwargs": {"reasoning_effort": "high"}}
}'::jsonb
WHERE profile = 'hy4_local';

SELECT ai.set_model_profile_reasoning('hy4_local', 'on');
```

Для временного переключения используйте явную транзакцию. Функции
`ai.set_reasoning` нужен `SELECT` на колонки `profile` и `reasoning_modes`.
Она работает и в READ ONLY. Сами операции Structured Query с обязательным
журналом требуют READ WRITE.

```sql
BEGIN READ ONLY;
SELECT ai.set_reasoning('hy4_local', 'off');
SELECT answer FROM ai.llm('Отвечай кратко', 'Сколько будет 19 × 23?', 'hy4_local');
COMMIT;
```

Транзакционный режим действует только для указанного профиля до COMMIT или
ROLLBACK. `ai.set_reasoning('hy4_local', 'default')` снимает временное
переопределение. `ai.set_model_profile_reasoning('hy4_local', 'default')`
сбрасывает сохранённый режим и требует права UPDATE на `reasoning_mode` и
SELECT на `profile` и `reasoning_modes`.

Если режим выбран, сборщик запроса заменяет поля reasoning выбранным
параметром. Остальные параметры, например `temperature` и другие ключи
`chat_template_kwargs`, сохраняются. Настроенный профиль без выбранного режима
использует исходные `request_options`. Профили без карты сохраняют прежнее
поведение, включая GUC `ai.enable_thinking` и `ai.reasoning_effort`.
Неподдерживаемый режим или неверная форма параметра даёт SQLSTATE `22023`
до HTTP. Допустимые значения параметра зависят от endpoint.

Для обновления установите SQL-пакет и выполните
`ALTER EXTENSION postgresql_openai UPDATE TO '0.4.7';`. Существующие профили
сохраняют настройки, транспорт `ai_fdw` 0.2.0 используется без обновления.
