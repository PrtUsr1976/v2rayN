# Текущее состояние

Обновление до **7.25.6.alex** выполнено в ветке `v7_25_6`. Интеграционный коммит — [`aa523cfa`](https://github.com/PrtUsr1976/v2rayN/commit/aa523cfa3c62ab174d1530b2c2731e482b31ffe1); ветка [опубликована на GitHub](https://github.com/PrtUsr1976/v2rayN/tree/v7_25_6), живой удалённый SHA подтверждён u7256r-integration-audit-082. Ветка subs-modify не переписывалась. База upstream — `1883178b5f1e222b6c6db2782e7a3d989b7cc18f` (7.25.6); числовая версия приложения — 7.25.6.0.

Сохранены TUN recovery, -tundelay, очередь reload и журналы, HWID с чтением hwid/agent_v, импорт TXT/JSON с определением SOCKS-порта, исходные VLESS-ссылки и XKeen. JSON-экспорт понимает старый vnext и новый плоский settings; резервный загрузчик сохраняет точные HTTP-заголовки и User-Agent.

В xkeen_sets.ini добавлены `[Params]` и `new_format=0`. При 0 и при отсутствии параметра 04_outbounds.json остаётся старым. Только 1 включает плоский settings для нового Xray. Папки, readme, ZIP и параметры Reality/spiderX сохранены.

Подтверждены 200 успешных тестов (u7256r-tests-076), Windows Release без предупреждений/ошибок (u7256r-build-077), ProjectCheck с 40 PS1/46 действиями и Manifest/Verify на 72 файла (u7256r-project-check-079, u7256r-manifest-verify-079). Все 33 канонических файла раннера неизменны, повторная инициализация идемпотентна (u7256r-runtime-verify-042). Исторический SOURCE_BASELINE.json сохранён; для намеренно обновлённого приложения используется runtime_only=true.

Отчёт и ограничения — [UPGRADE_7.25.6.md](../reports/UPGRADE_7.25.6.md), критерии — [REQUIREMENTS.md](../task/REQUIREMENTS.md). Реальные TUN-трафик, подписки и роутер не проверялись. Предоставленные working_data/xkeen2_1_conf не изменены и не включены в Git. replacement_bins содержит только три файла замены; для перехода между версиями нужен полный build/publish с зависимостями.

Все действия выполняются через `pwsh -File .\ps_scripts\Invoke-CodexWorkflow.ps1`. Обычные текстовые правки — EditFiles, .NET-тексты в v2rayN/ — EditSourceFiles; GitSave учитывает уже индексированные удаления. Канонические actions не переопределять. Карта правил — [README.md](../../../project_rules/README.md), каталог — [ps_scripts/README.md](../../../ps_scripts/README.md). Следующий этап определяется новым поручением пользователя; актуальное состояние публикации проверяется GitAuditGithub.
