# Текущее состояние

В рабочее дерево ветки `v7_25_6` интегрирован upstream 7.25.6 (`1883178b5f1e222b6c6db2782e7a3d989b7cc18f`). Версия приложения — **7.25.6.alex**, числовая — 7.25.6.0. Исходный fork HEAD — 6cc020761c98460048fa461907ab056526e3b1b6; контрольный коммит подготовки — 80af15ce. Слияние в индексе ещё не завершено; коммит и push разрешены текущим поручением.

Сохранены TUN recovery/отложенный запуск/очередь reload и журналы, HWID с чтением hwid/agent_v, импорт TXT/JSON, исходные VLESS-ссылки и XKeen. Экспорт VLESS из JSON теперь понимает vnext и плоский settings. Восстановлен точный User-Agent и все заголовки в резервном загрузчике.

В xkeen_sets.ini добавлены `[Params]` и `new_format=0`. По умолчанию и при отсутствии параметра 04_outbounds.json сохраняет старый формат. Только `new_format=1` включает плоский settings. Папки, readme, ZIP и параметры Reality/spiderX сохранены.

Подтверждены 200 успешных тестов (u7256r-tests-043), Windows Release без предупреждений/ошибок и пакет замены (u7256r-build-044), разбор 40 PS1 (u7256r-final-script-check-041), неизменность 33 канонических файлов и повторная инициализация (u7256r-runtime-verify-042). Исторический SOURCE_BASELINE.json сохранён; runtime_only=true не сравнивает намеренно изменённое приложение с миграционным снимком.

Следующий шаг — итоговые ProjectCheck/Manifest, завершение merge-коммита и публикация v7_25_6 через GitPush с живым GitAuditGithub. Отчёт — [UPGRADE_7.25.6.md](../reports/UPGRADE_7.25.6.md); критерии — [REQUIREMENTS.md](../task/REQUIREMENTS.md). Реальные TUN-трафик и роутер не проверялись. Предоставленные конфиги working_data/xkeen2_1_conf не изменены и не включаются в Git.

Работа выполняется только через `pwsh -File .\ps_scripts\Invoke-CodexWorkflow.ps1`: ReadText, FileHashes, EditFiles, отдельное EditSourceFiles для .NET-текстов в v2rayN/, именованные Git-действия. Канонические actions не переопределять. Карта правил — [README.md](../../../project_rules/README.md), каталог действий — [ps_scripts/README.md](../../../ps_scripts/README.md).
