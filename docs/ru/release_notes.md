# postgresql_openai 0.4.7
Версия 0.4.7 добавляет управление reasoning по профилям. Функция ai.set_reasoning переопределяет режим в текущей транзакции. Функция ai.set_model_profile_reasoning сохраняет режим по умолчанию. Настройте в профиле режимы, которые принимает его endpoint.

Обновление с 0.4.6 сохраняет параметры профилей и использует ai_fdw 0.2.0. На PostgreSQL 17.12 прошли 22 проверки reasoning на чистой установке, 22 после обновления и 142 регрессионные проверки. Mock подтвердил форму API-запроса и ноль HTTP при отклонении режима.

[English](../release_notes.md)

[Предыдущий выпуск v0.4.6](https://github.com/alexsis71/postgresql-openai-release/releases/tag/v0.4.6)
