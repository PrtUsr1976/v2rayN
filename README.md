# v2rayN — custom Windows build

<p align="center">
  <a href="#custom-windows-build">English</a> ·
  <a href="#русский">Русский</a>
</p>

<p align="center">
  <a href="https://github.com/PrtUsr1976/v2rayN/actions/workflows/build-windows-framework-dependent.yml"><img src="https://github.com/PrtUsr1976/v2rayN/actions/workflows/build-windows-framework-dependent.yml/badge.svg" alt="Windows Light build"></a>
  <a href="https://github.com/PrtUsr1976/v2rayN/actions/workflows/build-windows-self-contained.yml"><img src="https://github.com/PrtUsr1976/v2rayN/actions/workflows/build-windows-self-contained.yml/badge.svg" alt="Windows Medium build"></a>
  <a href="https://github.com/PrtUsr1976/v2rayN/actions/workflows/build-windows-full.yml"><img src="https://github.com/PrtUsr1976/v2rayN/actions/workflows/build-windows-full.yml/badge.svg" alt="Windows Full build"></a>
</p>

> [!NOTE]
> This is an unofficial customized build based on [2dust/v2rayN](https://github.com/2dust/v2rayN). It is not the official upstream repository.

## Custom Windows build

This repository contains a customized Windows build based on v2rayN 7.24.1, focused on subscription automation, XKeen export, more reliable TUN startup, custom subscription HTTP headers, improved diagnostics, and selectable Windows packages.

### Differences from upstream

Compared with the upstream `2dust/v2rayN` project, this repository adds:

- subscription URL import from a plain-text file;
- deterministic subscription names derived from domains;
- automatic VLESS link export after subscription updates, including Xray JSON subscriptions;
- XKeen configuration-set export, including ZIP archives;
- subscription HTTP headers loaded from `hwid` or `agent_v` and diagnostic request logging;
- delayed, observed, and retried Windows TUN startup with fallback to a normal connection;
- SOCKS-port detection and TUN pre-core recovery for custom Xray/HAPP JSON profiles;
- core reload queue handling that discards requests for an outdated server or TUN state;
- the `7.24.1.alex` product/informational version shown in the window title and file properties;
- manual Windows x64 Light, Medium, and Full build workflows;
- repository maintenance, build, and comparison scripts in `ps_scripts`.

### TUN startup reliability

This build addresses cases where v2rayN TUN mode does not start reliably after Windows logon or on the first application launch and begins working only after restarting v2rayN.

The custom startup flow supports delayed TUN activation:

```text
v2rayN.exe -tundelay <seconds>
```

A positive delay starts v2rayN with TUN disabled and enables TUN after the specified number of seconds. With `-tundelay 0`, TUN is not enabled automatically.

For Windows TUN sessions using Xray or sing-box, the custom startup logic also:

- observes the newly started core for a configurable period;
- retries startup up to three times when the core exits during that period;
- waits five seconds between attempts;
- disables TUN and starts the selected server without TUN if every attempt fails.

The observation period is stored in `finetunes.ini`:

```ini
TunStartObservationSeconds=20
```

Valid values are 20–300 seconds. These changes improve startup recovery but do not guarantee that every possible Windows, driver, network, Xray, or sing-box TUN problem is fixed.

Custom Xray JSON profiles, including HAPP configurations, retain the first valid SOCKS inbound port for the TUN pre-core connection. The application starts the main core, waits for its proxy port, then applies the same observation and retry policy to the TUN pre-core. Disabling TUN cancels pending observation or retry delays so the queued reload without TUN can proceed.

See [TUN startup fix and diagnostics](docs/TUN_STARTUP_FIX.md) for details.

### Core reloads and diagnostics

While a core reload is running, the application keeps only the latest pending request. Each request records the selected profile and TUN state; requests that no longer match the current selection are discarded before execution.

Logs identify the reload request number and source, core load number, main/pre-core type and PID, TUN attempts, cancellation and fallback. Process-stop messages include elapsed time, exit code when available, and termination timeouts. This helps distinguish startup failures from repeated reload requests.

### HWID and custom subscription HTTP headers

Subscription requests can use custom HTTP headers loaded from `hwid` or `agent_v` next to the application. The application checks `hwid` first and falls back to `agent_v`. It logs the safe server address and effective request headers for diagnostics; credentials and URL query parameters are not logged.

The `x_hwid` or `x-hwid` entry supplies the device identifier sent in the `x-hwid` request header. The same file can supply the User-Agent, operating system and device model headers.

Example `hwid` (the same format is accepted in `agent_v`; the identifier below is a placeholder):

```ini
user_agent=Throne/1.1.6
x_hwid=00000000-0000-0000-0000-000000000000
x_device_os=Windows
x_ver_os=10.0.17763
x_device_model=VirtualBox
```

| `hwid` / `agent_v` key | HTTP header |
|---|---|
| `user_agent` | `User-Agent` |
| `x_hwid` | `x-hwid` |
| `x_device_os` | `x-device-os` |
| `x_ver_os` | `x-ver-os` |
| `x_device_model` | `x-device-model` |

By default, the application looks for `hwid` in its directory and reads `agent_v` only when `hwid` is absent. A different file or directory can be supplied through the legacy `V2RAYN_AGENT_V_PATH` environment variable; when it names a directory, the same `hwid`-first priority is used.

Both files accept either `key=value` or the preferred `key value` format. One or more spaces or TAB characters may separate a key and value. The parser accepts UTF-8, blank lines, comments beginning with `;` or `#`, underscore or hyphen header names, and duplicate keys where the last value wins. The request starts with the normal v2rayN `User-Agent`; values from the selected file then replace existing headers case-insensitively or add new headers.

Custom User-Agent values are passed unchanged through both HTTP download paths, including values outside the standard User-Agent product format. The HttpClient download path also automatically decompresses HTTP responses.

### Subscription import and VLESS export

The subscription settings window can import subscription URLs from a plain-text file. Put one URL on each line. Blank lines and comments are skipped.

Subscription names are derived from the main domain label. For example, `ent.xtls.win` produces `xtls`. If that name already exists, the next names are `xtls-2`, `xtls-3`, and so on; the suffix `-1` is not used.

After every successful subscription update, the application creates or refreshes:

```text
subs_links/<subscription-name>.txt
```

The exporter uses the first available source in this order:

1. Original VLESS links extracted from the downloaded content, preserving the exact query string, including an explicitly empty `spx=`.
2. A single Xray JSON configuration or an array of configurations. Each configuration contributes at most one link: the first usable server/user from its first VLESS outbound. The JSON `remarks` supplies the display name, falling back to the server address.
3. VLESS links rebuilt from the imported v2rayN profiles.

For Xray JSON input, supported fields include TLS/Reality settings, TCP, WebSocket, xHTTP and gRPC transport options, `finalmask` exported as `fm`, and xHTTP `extra`. An explicitly empty Reality `spiderX` is preserved as `spx=`; gRPC `mode` or `multiMode` is mapped to `multi` or `gun`.

Links are sorted by the complete decoded name after `#`, trimmed of surrounding whitespace, using ordinal comparison without case sensitivity. Leading flags and symbols remain part of the name; an absent or empty name uses the server host. Equal names are ordered by the complete link for deterministic output. Existing files are replaced. The `subs_links` directory and local subscription input/download files are runtime data and are not intended to be committed to Git.

### XKeen configuration export

The former **Promotion** command is replaced by **XKeen** in both supported user interfaces. In the Windows toolbar it uses a router icon.

The application reads `xkeen_sets.ini` strictly from the directory containing `v2rayN.exe`. The tracked [xkeen_sets.ini](xkeen_sets.ini) file is an example:

```ini
[set.1]
content = xtls(vk, de, es, nl, ch, fr, hk)
content = un1c4d3(sw3)
content = arza(se1)
content = arza(no1), spx=""
```

Each section creates `set_N`. Each server selector in parentheses creates the next numbered directory in declaration order. A reference such as `xtls(de)` first selects subscription `xtls` and a profile whose server address starts with `de.`.

If no address matches, the selector is checked against the profile display name. Conditions separated by `&&` must all match as whole terms, ignoring case. For example, `content = arza(Sweden&&RU)` selects the first profile in `arza` whose display name contains both `Sweden` and `RU`, such as `Sweden | RU`. An address-prefix match takes priority over a display-name match; when several profiles match, the first is used.

The optional suffix `, spx="value"` applies an explicit `spiderX` override to every server listed on that `content` line; `spx=""` deliberately writes an empty value. If a subscription or server is not found, its numbered directory remains empty and the problem is included in the final report.

The export recreates the `xkeen_sets` directory next to the application:

```text
xkeen_sets/
├── set_1/
│   ├── 1/04_outbounds.json
│   ├── 2/04_outbounds.json
│   └── readme.txt
├── set_1.zip
├── set_2/
└── set_2.zip
```

Each set's `readme.txt` lists numbered server names with their subscription names, two entries per line. After a blank line, it lists the available VLESS links, preferring saved source links from `subs_links`.

Every `04_outbounds.json` is generated from the current v2rayN profile through the Xray configuration generator. The output contains the proxy outbound tagged `vless-reality`, plus `direct` and `block` outbounds. For `spiderX`, the exporter uses this priority: an explicit `spx` override in `xkeen_sets.ini`; the exact VLESS link saved in `subs_links`; then the v2rayN profile when no saved source link can be matched. In a matched source link, `spx=%2F` becomes `/`, an explicit `spx=` remains empty, and a missing `spx` parameter defaults to `/`. Each ZIP contains the numbered directories, including empty ones, and the set's `readme.txt`. When all entries are exported without errors, the application reports `Экспорт конфигов успешно завершен!`; otherwise it displays a combined error report after processing the available entries.

### Custom version

The application uses `7.24.1.alex` as its informational/product version. This value is visible in the main window title and in Windows file properties. The numeric file and assembly version remains `7.24.1.0` for compatibility.

### Windows packages

A lightweight Windows x64 package is available in [GitHub Releases](https://github.com/PrtUsr1976/v2rayN/releases). It does not bundle .NET or proxy cores, so the required .NET Desktop Runtime and cores must be installed or added separately.

The following manual GitHub Actions workflows are also available:

| Build | Contents | Requirements |
|---|---|---|
| [Light](https://github.com/PrtUsr1976/v2rayN/actions/workflows/build-windows-framework-dependent.yml) | Application and libraries; no bundled .NET; no proxy cores | Install .NET Desktop Runtime and add the required cores |
| [Medium](https://github.com/PrtUsr1976/v2rayN/actions/workflows/build-windows-self-contained.yml) | Application and bundled .NET; no proxy cores | Add the required cores |
| [Full](https://github.com/PrtUsr1976/v2rayN/actions/workflows/build-windows-full.yml) | Application, bundled .NET, and proxy cores | Ready-to-use package |

All three custom workflows target Windows x64 and include `agent_v` next to `v2rayN.exe`.

### Maintenance scripts and tests

Run the PowerShell scripts from the repository root. The [PowerShell script rules](SCRIPTS_RULES.md) describe the fixed commands and local task files.

| Script in `ps_scripts/` | Behavior |
|---|---|
| [Git-Status.ps1](ps_scripts/Git-Status.ps1) | Shows the repository, remotes, current branch, working-tree status and recent commits. |
| [Find-CustomChanges.ps1](ps_scripts/Find-CustomChanges.ps1) | Searches custom implementation areas and matching Git history. |
| [Codex-Inspect.ps1](ps_scripts/Codex-Inspect.ps1) | Provides status, source search, file-range reading and runtime-log inspection modes. |
| [Test-ServiceLib.ps1](ps_scripts/Test-ServiceLib.ps1) | Runs ServiceLib tests in Release by default. |
| [Build-ReplacementBins.ps1](ps_scripts/Build-ReplacementBins.ps1) | Builds Release and recreates `../newbins` with `v2rayN.exe`, `v2rayN.dll` and `ServiceLib.dll`; copies a local repository `hwid` file when present. |
| [Compare-XKeenSets.ps1](ps_scripts/Compare-XKeenSets.ps1) | Compares reference and generated sets, ignoring JSON object-key order; defaults to `../examples/xkeen_sets` and `../examples/xkeen_sets_new`. |
| [Edit-RepositoryFiles.ps1](ps_scripts/Edit-RepositoryFiles.ps1) | Applies replacements from the ignored `ps_scripts/edit_operations.json`, checking paths and expected match counts before writing. |
| [Git-SaveToGithub.ps1](ps_scripts/Git-SaveToGithub.ps1) | Stages explicitly listed paths, creates a commit and pushes the current branch to `origin`; rejects configured private/generated paths and unrelated staged files. |
| [Sync-Master.ps1](ps_scripts/Sync-Master.ps1) | Requires a clean working tree, fetches `origin/master`, switches to `master` and pulls with `--ff-only`. |

`Git-SaveToGithub.ps1` reads `message` and `paths` from the ignored `ps_scripts/git_task.json` (or prompts for the JSON if it is absent). It deletes the task file after a successful push. Task-file formats and handling rules are documented in [SCRIPTS_RULES.md](SCRIPTS_RULES.md).

Added unit tests cover TUN startup arguments/settings, subscription headers and nonstandard User-Agent values, TXT subscription import, original/JSON VLESS export, custom JSON SOCKS-port detection, and XKeen selectors, output normalization, readme formatting and ZIP contents.

### Search terms

`v2rayN TUN does not start`, `v2rayN TUN startup problem`, `v2rayN TUN first launch`, `v2rayN TUN hangs`, `v2rayN TUN freeze`, `v2rayN agent_v`, `v2rayN custom HTTP headers`.

---

<a id="русский"></a>

## Русский

### Отличия от оригинального v2rayN

По сравнению с исходным проектом [2dust/v2rayN](https://github.com/2dust/v2rayN) версии 7.24.1 в этой сборке добавлены:

- импорт адресов подписок из текстового файла;
- формирование имён подписок из доменов;
- автоматический экспорт VLESS-ссылок после обновления подписок, включая подписки в формате Xray JSON;
- экспорт наборов конфигураций для XKeen вместе с ZIP-архивами;
- пользовательские HTTP-заголовки подписок из `hwid` или `agent_v` и диагностическое журналирование запросов;
- отложенный и контролируемый запуск TUN с повторными попытками и резервным обычным подключением;
- определение SOCKS-порта и восстановление запуска вспомогательного TUN-ядра для пользовательских JSON-профилей Xray/HAPP;
- очередь перезапусков ядра с отбрасыванием запросов для устаревшего сервера или состояния TUN;
- версия `7.24.1.alex` в заголовке программы и свойствах файлов;
- ручные варианты сборки Windows x64 Light, Medium и Full;
- PowerShell-скрипты обслуживания, сборки и сравнения в `ps_scripts`.

### Исправление запуска TUN

Эта модификация предназначена для случаев, когда режим TUN в v2rayN не запускается после входа в Windows, не работает при первом запуске или начинает работать только после повторного запуска программы.

Параметр:

```text
v2rayN.exe -tundelay <секунды>
```

позволяет сначала запустить программу без TUN, а затем включить TUN с заданной задержкой. При `-tundelay 0` автоматическое включение TUN отключено.

Для Xray и sing-box в Windows также добавлены наблюдение за запуском TUN, до трёх попыток с паузой пять секунд и переход к запуску выбранного сервера без TUN, если все попытки завершились неудачно. Время наблюдения задаётся параметром `TunStartObservationSeconds` в файле `finetunes.ini`.

Изменения повышают надёжность запуска и упрощают диагностику, но не гарантируют устранение всех возможных проблем TUN, драйверов или сети.

При импорте пользовательских JSON-конфигураций Xray, в том числе HAPP, сохраняется первый корректный входящий SOCKS-порт для подключения вспомогательного TUN-ядра. Сначала запускается основное ядро и ожидается его прокси-порт, затем для вспомогательного TUN-ядра выполняются наблюдение и повторные попытки. Ручное отключение TUN отменяет наблюдение или ожидание следующей попытки, позволяя продолжить ожидающий перезапуск без TUN.

Подробности: [docs/TUN_STARTUP_FIX.md](docs/TUN_STARTUP_FIX.md).

### Перезапуски ядра и диагностика

Пока выполняется перезапуск ядра, в очереди сохраняется только последний поступивший запрос. В запросе фиксируются выбранный профиль и состояние TUN; если они уже не соответствуют текущему выбору, запрос отбрасывается до выполнения.

В журнале указываются номер и источник запроса перезапуска, номер загрузки ядра, тип и PID основного и вспомогательного процессов, попытки TUN, отмена и резервный запуск. При остановке процесса записываются затраченное время, код завершения при его наличии и тайм-ауты остановки. Это помогает отличать сбои запуска от повторных запросов перезапуска.

### HWID и пользовательские заголовки подписки

Добавлена загрузка HWID и произвольных пользовательских HTTP-заголовков запросов подписки из файлов `hwid` и `agent_v`. Программа сначала ищет файл `hwid` рядом с `v2rayN.exe`, а при его отсутствии использует `agent_v`. Значение `x_hwid` или `x-hwid` из выбранного файла передаётся серверу в заголовке `x-hwid`; в том же файле можно указать User-Agent, ОС и модель устройства. В журнал записываются безопасный адрес сервера и итоговые заголовки; данные авторизации и параметры URL не раскрываются.

Пример файла `hwid` (в `agent_v` используется тот же формат; идентификатор ниже условный):

```ini
user_agent Throne/1.1.6
x_hwid 00000000-0000-0000-0000-000000000000
x_device_os Windows
x_ver_os 10.0.17763
x_device_model VirtualBox
```

Оба файла поддерживают форматы `ключ=значение` и предпочтительный `ключ значение`. Разделителем могут быть один или несколько пробелов либо символов TAB. Поддерживаются UTF-8, пустые строки, комментарии `;` и `#`, имена с подчёркиваниями или дефисами и повторяющиеся ключи; используется последнее значение. Сначала формируется штатный `User-Agent` v2rayN, затем значения выбранного файла без учёта регистра заменяют существующие заголовки или добавляют новые. Переменная окружения `V2RAYN_AGENT_V_PATH` по-прежнему может задавать отдельный файл или папку; для папки сохраняется приоритет `hwid` → `agent_v`.

Нестандартные значения User-Agent передаются без преобразования обоими способами HTTP-загрузки. При загрузке через HttpClient также включена автоматическая распаковка HTTP-ответов.

### Импорт и экспорт подписок

В окне настройки подписок можно импортировать текстовый файл, содержащий по одному URL в строке. Пустые строки и комментарии пропускаются.

Имя подписки создаётся из основной части домена. Например, для `ent.xtls.win` используется имя `xtls`. При совпадении имён создаются `xtls-2`, `xtls-3` и далее; имя `xtls-1` не используется.

После каждого успешного обновления подписки рядом с программой создаётся или обновляется:

```text
subs_links/<имя-подписки>.txt
```

Экспортёр выбирает первый доступный источник в следующем порядке:

1. Исходные VLESS-ссылки из загруженного содержимого. Строка параметров сохраняется без пересборки, в том числе явно пустое значение `spx=`.
2. Одна конфигурация Xray JSON или массив конфигураций. Для каждой берётся не более одной ссылки: первый пригодный сервер/пользователь из первого VLESS-outbound. Имя берётся из `remarks`, а при его отсутствии — из адреса сервера.
3. VLESS-ссылки, сформированные из импортированных профилей v2rayN.

Для Xray JSON поддерживаются поля TLS/Reality, параметры транспортов TCP, WebSocket, xHTTP и gRPC, `finalmask` с экспортом в `fm` и xHTTP `extra`. Явно пустой Reality `spiderX` сохраняется как `spx=`; gRPC `mode` или `multiMode` преобразуется в `multi` либо `gun`.

Ссылки сортируются по полному декодированному имени после `#` без окружающих пробелов, с порядковым сравнением без учёта регистра. Начальные флаги и значки участвуют в сортировке; при отсутствии или пустом имени используется адрес хоста. При одинаковых именах порядок определяется полной ссылкой. Старое содержимое файла перезаписывается. Папка `subs_links`, входные файлы подписок и загруженные конфигурации являются локальными данными и не предназначены для Git.

### Экспорт для XKeen

Команда «Продвижение» заменена кнопкой **XKeen**. Функция доступна в WPF и Avalonia; в панели Windows используется значок роутера.

Программа ищет `xkeen_sets.ini` строго рядом с `v2rayN.exe`. Корневой файл [xkeen_sets.ini](xkeen_sets.ini) служит примером формата:

```ini
[set.1]
content = xtls(vk, de, es, nl, ch, fr, hk)
content = un1c4d3(sw3)
content = arza(se1)
content = arza(no1), spx=""
```

Каждая секция создаёт набор `set_N`. Для каждого селектора сервера в скобках последовательно создаётся отдельная нумерованная папка. Запись `xtls(de)` сначала ищет подписку `xtls` и профиль, адрес сервера которого начинается с `de.`.

Если совпадения по адресу нет, селектор проверяется по отображаемому имени профиля. Все условия, разделённые `&&`, должны встречаться в имени как отдельные слова или фразы; регистр не учитывается. Например, `content = arza(Sweden&&RU)` выбирает первый профиль подписки `arza`, имя которого содержит и `Sweden`, и `RU`, например `Sweden | RU`. Совпадение по префиксу адреса имеет приоритет перед поиском по имени; при нескольких совпадениях используется первый профиль.

Необязательное окончание `, spx="значение"` явно переопределяет `spiderX` для всех серверов в этой строке `content`; запись `spx=""` намеренно задаёт пустое значение.

Перед экспортом старая папка `xkeen_sets` полностью очищается. В найденных позициях создаётся `04_outbounds.json` на основе актуального профиля и штатного генератора Xray. Результат содержит прокси-outbound с тегом `vless-reality`, а также outbounds `direct` и `block`. Для `spiderX` действует приоритет: явное значение `spx` из `xkeen_sets.ini`; точная исходная VLESS-ссылка из `subs_links`; профиль v2rayN, если сохранённая ссылка не найдена. В найденной исходной ссылке `spx=%2F` преобразуется в `/`, явно указанный `spx=` остаётся пустым, а при отсутствии параметра `spx` используется значение по умолчанию `/`. Если подписка или сервер не найдены, соответствующая папка остаётся пустой, а ошибка добавляется в итоговый отчёт.

В корне каждого `set_N` создаётся `readme.txt`: сначала нумерованный список имён серверов с именами подписок, по две записи в строке, затем через пустую строку — доступные VLESS-ссылки. Приоритет у исходных ссылок из `subs_links`. Рядом создаётся архив `set_N.zip`, содержащий `readme.txt` и все нумерованные папки, включая пустые.

Если ошибок нет, программа выводит:

```text
Экспорт конфигов успешно завершен!
```

При ошибках обработка остальных записей продолжается, после чего показывается общий отчёт.

### Версия сборки

Информационная и продуктовая версия изменена на `7.24.1.alex`. Она отображается в заголовке главного окна и свойствах EXE/DLL. Числовая версия файлов и сборок сохранена как `7.24.1.0` для совместимости.

### Сборки Windows

В [GitHub Releases](https://github.com/PrtUsr1976/v2rayN/releases) опубликована лёгкая Windows x64-сборка без встроенного .NET и без прокси-ядер. Ручные workflow в [GitHub Actions](https://github.com/PrtUsr1976/v2rayN/actions) позволяют также собрать варианты Medium и Full.

Во все три варианта Windows x64 включается `agent_v` рядом с `v2rayN.exe`. Light содержит приложение и библиотеки и требует установленного .NET 10 Desktop Runtime и отдельно добавленных прокси-ядер; Medium включает .NET, но требует ядер; Full включает и .NET, и ядра.

### Скрипты сопровождения и тесты

PowerShell-скрипты запускаются из корня репозитория. Правила фиксированных команд и локальных файлов заданий описаны в [SCRIPTS_RULES.md](SCRIPTS_RULES.md).

| Скрипт в `ps_scripts/` | Действие |
|---|---|
| [Git-Status.ps1](ps_scripts/Git-Status.ps1) | Показывает репозиторий, удалённые адреса, текущую ветку, состояние файлов и последние коммиты. |
| [Find-CustomChanges.ps1](ps_scripts/Find-CustomChanges.ps1) | Ищет собственные доработки в исходниках и соответствующей истории Git. |
| [Codex-Inspect.ps1](ps_scripts/Codex-Inspect.ps1) | Предоставляет режимы проверки состояния, поиска, чтения диапазона строк и просмотра журналов программы. |
| [Test-ServiceLib.ps1](ps_scripts/Test-ServiceLib.ps1) | Запускает тесты ServiceLib, по умолчанию в Release. |
| [Build-ReplacementBins.ps1](ps_scripts/Build-ReplacementBins.ps1) | Собирает Release и пересоздаёт `../newbins` с `v2rayN.exe`, `v2rayN.dll`, `ServiceLib.dll`; при наличии копирует локальный файл `hwid` из репозитория. |
| [Compare-XKeenSets.ps1](ps_scripts/Compare-XKeenSets.ps1) | Сравнивает эталонные и созданные наборы без учёта порядка ключей JSON; по умолчанию — `../examples/xkeen_sets` и `../examples/xkeen_sets_new`. |
| [Edit-RepositoryFiles.ps1](ps_scripts/Edit-RepositoryFiles.ps1) | Выполняет замены из игнорируемого `ps_scripts/edit_operations.json`, проверяя пути и число совпадений до записи. |
| [Git-SaveToGithub.ps1](ps_scripts/Git-SaveToGithub.ps1) | Добавляет явно перечисленные пути, создаёт коммит и отправляет текущую ветку в `origin`; отклоняет заданные приватные/генерируемые пути и посторонние файлы в индексе. |
| [Sync-Master.ps1](ps_scripts/Sync-Master.ps1) | Требует чистого рабочего дерева, получает `origin/master`, переключается на `master` и выполняет обновление с `--ff-only`. |

`Git-SaveToGithub.ps1` читает поля `message` и `paths` из игнорируемого `ps_scripts/git_task.json` либо запрашивает JSON, если файла нет. После успешной отправки файл задания удаляется. Форматы и правила работы с заданиями описаны в [SCRIPTS_RULES.md](SCRIPTS_RULES.md).

Добавлены модульные тесты параметров и настроек запуска TUN, заголовков подписки и нестандартного User-Agent, импорта TXT, экспорта исходных/JSON VLESS-ссылок, определения SOCKS-порта пользовательских JSON-конфигураций, а также селекторов XKeen, нормализации конфигов, оформления readme и содержимого ZIP.

**Ключевые слова:** `v2rayN TUN не запускается`, `v2rayN зависает TUN`, `v2rayN TUN запускается только со второго раза`, `v2rayN agent_v`, `v2rayN пользовательские HTTP-заголовки`.

## Upstream project, license, and credits

- Upstream project: [2dust/v2rayN](https://github.com/2dust/v2rayN)
- Upstream documentation: [v2rayN Wiki](https://github.com/2dust/v2rayN/wiki)
- Proxy cores: [Xray-core](https://github.com/XTLS/Xray-core) and [sing-box](https://github.com/SagerNet/sing-box)
- License: [GNU General Public License v3.0](LICENSE)

Thanks to the upstream v2rayN maintainers, contributors, translators, and the developers of the supported proxy cores.
