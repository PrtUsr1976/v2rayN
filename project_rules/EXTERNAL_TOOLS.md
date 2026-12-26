# Подключение направления

Прочитать актуальный каталог из external_tools_root и нужные навыки, включая оформление и кодировки файлов. Создавать папки только для текущей задачи.

ProjectExtend получает directories, paths, skills и scripts. Выбранные навыки копируются полными комплектами, кроме общего russian-technical-writing: его читать непосредственно во внешней папке; SDK и установленные программы задаются отдельно по точным путям. Не переносить .git и результаты старых запусков. Существующую папку ProjectExtend проверяет по external_tools/IMPORTS.json; пропуски, местные изменения и отсутствие записи об импорте требуют разбора. plan_only=true показывает skill_checks и state_sha256 без записи. Обновление выполнять отдельной operation=UpdateSkills с expected_package_state по каждому имени; оно создаёт проверенный резерв. Местные правки заменять только с явным overwrite_local_changes=true, добавленные локальные файлы сохраняются.

Скрипты брать из assets/SCRIPT_LIBRARY.json навыка new-project. Статические зависимости копируются автоматически; динамические ветви необходимо прочитать и выбрать. Тематические образцы находятся в assets/template-library; единственный общий раннер — assets/runtime/Invoke-CodexWorkflow.ps1.

После копирования зарегистрировать только нужные именованные actions, обновить ps_scripts/README.md и профили. ready=true ставить после реальной настройки. Копирование не включает запуск программы.

Настройки Codex указывать через CODEX_HOME, идентификатор чата — через CODEX_THREAD_ID. Генерация не зависит от внешней папки project-template.

Базовый Invoke-CodexWorkflow.ps1 сохраняется копией из навыка. Дополнительные действия проекта реализуются ограниченным switch в ps_scripts/Project-Actions.ps1 с параметрами Action и Request; default отклоняет неизвестные действия. Каталог проверки учитывает оба файла.

## Русский технический текст

Единственный источник правил — russian-technical-writing/SKILL.md в каталоге external_tools_root из toolchains.local.json. Перед подготовкой или редактурой русского технического текста читать его и нужные связанные материалы на месте. Навык не копировать в шаблон, project_rules или локальный комплект проекта; сокращённую замену его правил не создавать. Изменения общего источника становятся доступны всем проектам при следующем чтении.

Для доступа используется file_roots.external_tools: toolchain_key=external_tools_root, writable=false. В создаваемом проекте этот корень включён; в примере профиля с ещё не заданным каталогом ready=false. При переносе проекта настроить external_tools_root один раз и включить корень только для реально предоставленной папки. Если файл недоступен, сообщить путь и причину и уточнить корень; копией другой даты его не заменять.

Пример запроса после инициализации чата, с подстановкой своего CODEX_THREAD_ID и нового id:

```json
{"id":"read-writing-unique-id","chat_id":"VALUE_FROM_CODEX_THREAD_ID","action":"ReadText","root":"external_tools","paths":["russian-technical-writing/SKILL.md"]}
```

Запись полного JSON и его выполнение — отдельные вызовы общего раннера. Книги и их каталог открывать только по прямому поручению, как указано в самом навыке.

## Доступные внешние папки

FileRoots перечисляет включённые корни. project означает текущий проект. Другие имена разрешаются по file_roots в toolchains.local.json. Добавлять только папки, предоставленные этой рабочей области пользователем. Пример для уже настроенного каталога инструментов:

```json
{
  "file_roots": {
    "external_tools": {
      "ready": true,
      "toolchain_key": "external_tools_root",
      "writable": false
    }
  }
}
```

Вместо toolchain_key можно указать абсолютный path в локальном профиле. writable=false разрешает только чтение. В запросах используются имя root и точный относительный путь:

```json
{"id":"hash-unique-id","chat_id":"VALUE_FROM_CODEX_THREAD_ID","action":"FileHashes","root":"external_tools","paths":["some-tool/README.md"]}
```

root поддерживают ReadText, FileHashes и EditFiles. При отсутствии root они работают в проекте. Остальные действия с внешним root отклоняются. Перед заменой внешнего файла прочитать его, получить FileHashes и указать expected_sha256; backup хранится в temp_fldr/<chat-id>.backups/roots/<root>/ основного проекта. Правки канонического new-project в сопровождающем проекте выполнять через SkillPackage.

Запрос не задаёт произвольный абсолютный корень. Выход через .., ссылки и .git запрещён. Запись в .codex, .agents и .aws закрыта. Внешнее удаление этим механизмом не предоставляется.

## Симуляторы и внешние инструменты

RunExternalTool запускает именованную программу из toolkit-profiles.json/external_programs/tools. Исполняемый файл задаётся ключом в toolchains.local.json. Перед настройкой прочитать навык и руководство конкретного инструмента; выбрать его рабочую папку, CLI-флаги, кодировку, допустимые коды возврата и timeout.

Пример профиля программы, которая принимает путь входного файла одним аргументом:

```json
{
  "external_programs": {
    "ready": true,
    "tools": {
      "simulator": {
        "ready": false,
        "executable_key": "simulator",
        "resources": {"read": [], "write": [], "shared": [], "exclusive": []},
        "arguments": ["{input}"],
        "parameters": {
          "input": {"kind": "file", "root": "project", "extensions": [".cir"]}
        },
        "timeout_seconds": 600,
        "allowed_exit_codes": [0],
        "stdout_encoding": "Utf8"
      }
    }
  }
}
```

В toolchains.local.json ключ simulator должен содержать точный путь установленной программы. Включать ready после настройки фактического CLI. В новом нейтральном проекте tools пуст.

Запрос передаёт только имя профиля и значения его параметров:

```json
{"id":"simulate-unique-id","chat_id":"VALUE_FROM_CODEX_THREAD_ID","action":"RunExternalTool","tool":"simulator","parameters":{"input":"project_items/main/simulation/model.cir"}}
```

Профиль фиксирует аргументы; {name} подставляется буквально в отдельные аргументы ProcessStartInfo.ArgumentList. Виды параметров: file, directory и output с настроенным root; enum с values; text с обязательным pattern. Имена, форматы и расширения проверяются. Запрос не принимает executable, arguments, environment, working_directory или timeout_seconds.

По умолчанию рабочая папка — собственная temp_fldr/<chat-id>.scratch/tools/<tool>/. В профиле можно задать working_directory и working_root из доступных для записи корней. Журналы сохраняются с префиксом чата; реальная ошибка процесса или timeout дают status=error. При timeout останавливается только дерево своего процесса.

Поле resources обязательно: read/write содержат проверенные root/path, shared/exclusive — именованные ресурсы. Типизированные входы, выходы, каталог EXE и рабочий каталог добавляются автоматически. Пустое описание допустимо лишь для инструмента без побочных эффектов вне этих путей. Зависимости и изменяемый каталог установщика описывать явно; не использовать Legacy по умолчанию. Наличие профиля не заменяет поручение запустить конкретную симуляцию, GUI или аппаратную операцию.

RunExternalTool принимает timeout_seconds только из настроенного профиля; допустимый диапазон — 1…3600 секунд, как у CaptureTool. Текстовые входы EditFiles content_path, old_text_path и new_text_path всегда разрешаются от корня проекта, даже если root выбирает внешнюю папку назначения. Поставляемые шаблоны temp_fldr внутри assets/base и assets/template-library входят в полный импорт и архив; рабочие временные каталоги и working_data исключаются.
