# Действия общего раннера

Единственная внешняя точка запуска — `pwsh -File .\ps_scripts\Invoke-CodexWorkflow.ps1` из корня репозитория. Порядок входа, регистрации и проверки результатов — в [AGENTS.md](../AGENTS.md) и [EDIT_RULES.md](../project_rules/EDIT_RULES.md).

| Action | Назначение |
| --- | --- |
| ChatReady | Безопасная проверка входа чата. |
| FileRoots | Список настроенных файловых корней. |
| RunExternalTool | Запуск только именованной программы из разрешённого профиля. |
| ProjectExtend | Выборочный импорт из SCRIPT_LIBRARY с зависимостями. |
| CopyProjectFiles | Копирование в новый резерв текущего чата. |
| ReadText | Чтение текста с выбором строк, поиска и кодировки. |
| ListProjectFiles | Список проектных файлов. |
| FindProjectFiles | Поиск путей. |
| FindText | Поиск текста с text_masks и сводкой полноты. |
| EditFiles | Правки стандартных текстовых форматов с SHA-256 и резервом. |
| EditSourceFiles | Правки .NET-текстов только в v2rayN/: .cs/.csproj/.props/.targets/.xaml/.axaml/.resx/.slnx; SHA-256, резерв, точное число замен. |
| ConvertTextEncoding | Явное преобразование кодировки. |
| NormalizeLineEndings | Явная нормализация переносов строк. |
| ScriptCheck | Разбор выбранных PS1 парсером. |
| FileHashes | Размеры и SHA-256 указанных файлов. |
| Manifest | Update/Verify манифеста установленной инфраструктуры. |
| ReadZipText | Чтение текста из ZIP. |
| ProjectLayoutCheck | Проверка настроенных каталогов. |
| ProjectCheck | Статическая проверка файлов, ссылок, JSON, PS1 и каталога действий. |
| PackageFiles | Упаковка явно выбранных проектных файлов. |
| ProjectProcesses | Просмотр и управление только собственными зарегистрированными процессами. |
| ClearTemp | Очистка разрешённых временных файлов своего чата. |
| DeleteFiles | Удаление явно перечисленных файлов с защитой служебных журналов. |
| DeleteEmptyDirectories | Удаление явно перечисленных пустых каталогов. |
| GitStatus | Состояние репозитория и выбранной ветки. |
| GitDiff | Diff выбранных файлов; check_whitespace=true проверяет пробелы без изменения индекса. |
| GitInitialize | Инициализация Git по отдельному поручению. |
| GitConnect | Подключение remote по настроенному профилю и поручению. |
| GitSave | Коммит явных paths/message; проверяет GitHub noreply, сохраняет уже индексированные удаления без повторного git add; не выполняет push. |
| GitAmend | Замена проверенной вершины только по отдельному поручению. |
| GitPush | Отдельная отправка текущей ветки и проверка удалённого SHA. |
| GitCompareGithub | Сверка коммитов с GitHub. |
| GitAuditGithub | Проверка рабочего дерева, индекса, untracked и живого удалённого SHA. |
| GithubInspect | Ограниченные операции просмотра GitHub. |
| GitPreflight | Проверка отслеживаемых файлов и индекса без коммита; допускает объявленный GlobalHotKeys. |
| GitIdentity | Проверка действующих автора и коммиттера без раскрытия личного адреса. |
| UpstreamUpgrade | Ограниченный перенос тега 7.25.6 в v7_25_6: Inspect/CreateBranch/Fetch/Merge/Diff и проверка структуры предоставленных JSON XKeen (InspectRouter). |
| SyncMaster | Fetch master; с fetch_only=false переключает ветку и выполняет pull --ff-only. |
| TestServiceLib | Тесты ServiceLib, configuration=Release/Debug, no_restore=false по умолчанию. |
| BuildReplacements | Полный Release publish приложения и AmazTool; в replacement_bins выдаются только новые и изменённые файлы по SHA последней поставки. skip_build проверяет весь publish по квитанции. |
| CompareXKeenSets | Сравнение наборов из настроенных корней; порядок ключей JSON не учитывается, различия дают ошибку. |
| FindCustomChanges | Поиск собственных доработок в исходниках и истории Git. |
| InspectRuntime | Проверка предоставленной папки в working_data: версии и SHA, остатки DLL, обезличенные правила routing и сводка журналов; runtime_path по умолчанию working_data/v_work/v2rayN. Ничего не удаляет. |
| RuntimeLog | Последний guiLogs/*.txt из настроенного корня; поля runtime_root/runtime_path/last/pattern. |
| V2RayNStatus | Пути .NET-проектов и фактическая версия SDK. |
| WorkflowVerify | SHA канонического runtime и повторная инициализация; по умолчанию также проверяет старый миграционный список исходников. runtime_only=true используется после намеренного обновления приложения. |
| WorkflowRegression | Изолированная регрессия ресурсов и протокола из исходного комплекта new-project. |

## Запросы и результаты

После `-InitializeChat` подготовить полный однострочный JSON с новым `id`, буквальным значением `CODEX_THREAD_ID` в `chat_id` и зарегистрированным `action`. Отдельно выполнить регистрацию через `-WriteRequestJson` либо `-WriteRequestPath` с `-QueueRequest`. Проверить exit code=0, status=staged и сохранить request/result/sha256. Адресное исполнение — отдельный вызов с `-RequestId <id>`.

После завершения отдельно прочитать result по пути из staged и проверить id/chat_id/action/request_sha256/mode/status и action_started. Реестр в `working_data/workflow_state/requests` хранит неизменяемые ID и claims. Не исполнять прежний ID повторно. Совместимый последовательный слот также поддерживается; pending/running не затирать.

Для чтения использовать ReadText; перед изменением существующего файла — ReadText и FileHashes. Для .NET-текстов внутри v2rayN/ использовать EditSourceFiles, для остальных поддерживаемых форматов — EditFiles. Оба действия получают expected_sha256 и UTF-8 Base64 либо поддерживаемый *_path, для Replace также expected_count. После записи отдельно ReadText. Большие полные запросы хранить в собственном scratch и передавать через -WriteRequestPath.

EditSourceFiles также поддерживает ReplaceMany: один expected_sha256 на файл и список replacements с old_text_base64/new_text_base64/expected_count. Все замены проверяются до единственной записи; вложенные *_path не принимаются. Это позволяет точечно менять большие .NET-файлы без ослабления guards.

## Действия v2rayN

TestServiceLib запускает TUnit через Microsoft.Testing.Platform и сохраняет TRX в `working_data/v2rayn/tests/<request-id>`. BuildReplacements выполняет `dotnet publish -c Release -r win-x64 --self-contained false -p:PublishSingleFile=false` в новую `working_data/v2rayn/replacement_bins/<request-id>`. Приложение и AmazTool публикуются в одну полную папку: основные файлы, зависимости, нативные библиотеки, переводы и служебные JSON. Для доставки выбираются только добавленные или изменённые по SHA-256 файлы относительно последней подтверждённой поставки в тот же корень. Установленный .NET Desktop Runtime должен соответствовать требованиям runtimeconfig.json.

Доставка включается именем `v2rayn.replacement_delivery_root` из project-layout.json. В локальном профиле корень `file_roots.replacement_bins` должен иметь ready=true, writable=true и toolchain_key=replacement_bins_root; значение replacement_bins_root — существующая папка назначения. На текущем компьютере настроена предоставленная пользователем `C:\MyJobs\V2RayN_alex\newbins`. В переносимом примере корень отключён до настройки.

Перед доставкой проверяются пути, после каждого копирования — SHA-256. Посторонние файлы назначения не удаляются; hwid, agent_v, guiConfigs, guiLogs и xkeen_sets.ini в publish не допускаются. Полный эталон хранится в `working_data/v2rayn/build/replacement-receipt.json` и не зависит от очистки newbins. Внешний `replacement-manifest.json` содержит только текущую выдачу и список исключённых из publish путей; последние не удаляются автоматически. Если изменений нет, в newbins не записывается ничего, включая манифест. Если эталон отсутствует или корень изменился, выполняется начальная полная поставка. skip_build=true проверяет источники и все артефакты сохранённого полного publish, затем применяет тот же выбор изменённых файлов; старые квитанции для трёх файлов не принимаются.

CompareXKeenSets принимает `reference_root`, `reference_path`, `actual_root`, `actual_path`. По умолчанию используется доступный только для чтения корень `legacy_workspace` с путями `examples/xkeen_sets` и `examples/xkeen_sets_new`; для файлов внутри проекта указывать корень `project`. Внешние пути настраиваются в игнорируемом `toolchains.local.json`. Сравнение сохраняет локальный JSON-отчёт и возвращает ошибку при различиях.

RuntimeLog читает последнюю запись из `guiLogs` выбранного runtime-каталога; поддерживаются `last` (1–10000) и `pattern`. FindCustomChanges принимает необязательный `pattern` (до 512 символов). SyncMaster меняет ветку, если `fetch_only` не установлен в true, и требует отдельного соответствующего поручения.

## Замена прежних скриптов

| Прежний скрипт | Действие общего раннера |
| --- | --- |
| Git-Status.ps1 | GitStatus |
| Git-SaveToGithub.ps1 | Отдельно GitSave и GitPush |
| Edit-RepositoryFiles.ps1 | EditFiles |
| Codex-Inspect.ps1 | ReadText, FindText, GitStatus, RuntimeLog |
| Find-CustomChanges.ps1 | FindCustomChanges |
| Test-ServiceLib.ps1 | TestServiceLib |
| Build-ReplacementBins.ps1 | BuildReplacements |
| Compare-XKeenSets.ps1 | CompareXKeenSets |
| Sync-Master.ps1 | SyncMaster |

Прежние `edit_operations.json` и `git_task.json` не читаются. Резерв прежних файлов сохранён в `temp_fldr/<chat-id>.backups/workflow-migration`; Git хранит их историю.

Канонические модули перечислены в [WORKFLOW_RUNTIME.json](WORKFLOW_RUNTIME.json); Project-LockPolicy.ps1 и Git-PreCommitCheck.ps1 отмечены как проектные адаптации. Проверка Git сохраняет существующий подмодуль `v2rayN/GlobalHotKeys`, сверяя его с `.gitmodules`; другие gitlinks отклоняются. Project-Actions.ps1 и его helpers содержат только ограниченные обработчики. Их ресурсы и context_files описаны в Project-LockPolicy.ps1; неизвестные действия отклоняются. Ядро и политики изменяются под Infrastructure с причиной. Подробности восстановления своих lock/JSON и порядка ожиданий — в [CONCURRENCY.md](../project_rules/CONCURRENCY.md).
