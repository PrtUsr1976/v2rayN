# Запуск скриптов проекта

Действующие правила перенесены в [project_rules/EDIT_RULES.md](project_rules/EDIT_RULES.md). Каталог именованных действий и соответствие прежним скриптам — в [ps_scripts/README.md](ps_scripts/README.md).

Единственная внешняя точка запуска — `pwsh -File .\ps_scripts\Invoke-CodexWorkflow.ps1`. Регистрацию полного JSON и исполнение выполнять отдельными вызовами согласно [AGENTS.md](AGENTS.md). Прежние `edit_operations.json` и `git_task.json` не используются.
