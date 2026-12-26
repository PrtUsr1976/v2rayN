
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

This repository contains a customized Windows build based on v2rayN 7.25.6, focused on subscription automation, XKeen export, more reliable TUN startup, custom subscription HTTP headers, improved diagnostics, and selectable Windows packages.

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
- the `7.25.6.alex` product/informational version shown in the window title and file properties;
- manual Windows x64 Light, Medium, and Full build workflows;
- repository maintenance, build, and comparison scripts in `ps_scripts`.

Detailed behavior, limits, source files and checks are indexed in [Custom features](project_items/v2rayn/docs/CUSTOM_FEATURES.md) (Russian).

### TUN startup reliability

This build addresses cases where v2rayN TUN mode does not start reliably after Windows logon or on the first application launch and begins working only after restarting v2rayN.

The Windows WPF application supports delayed TUN activation:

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

Valid values are 20–300 seconds; restart the application after changing this setting. These changes improve startup recovery but do not guarantee that every possible Windows, driver, network, Xray, or sing-box TUN problem is fixed.

Custom Xray JSON profiles, including HAPP configurations, retain the first valid SOCKS inbound port for the TUN pre-core connection. The application starts the main core, waits for its proxy port, then applies the same observation and retry policy to the TUN pre-core. Disabling TUN cancels pending observation or retry delays so the queued reload without TUN can proceed.

See [TUN startup fix and diagnostics](project_items/v2rayn/docs/TUN_STARTUP_FIX.md) for details.

### Core reloads and diagnostics

While a core reload is running, the application keeps only the latest pending request. Each request records the selected profile and TUN state; requests that no longer match the current selection are discarded before execution.

Logs identify the reload request number and source, core load number, main/pre-core type and PID, TUN attempts, cancellation and fallback. Process-stop messages include elapsed time, exit code when available, and termination timeouts. This helps distinguish startup failures from repeated reload requests.

### HWID and custom subscription HTTP headers

Subscription requests can use custom HTTP headers loaded from `hwid` or `agent_v` next to the application. The application checks `hwid` first and falls back to `agent_v`. The `SUBSCRIPTION REQUEST` diagnostic block records the server origin, selected User-Agent and file headers, masking recognized sensitive headers. It omits the URL path, user information and query; it is not a complete HTTP-request dump.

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

File headers override matching per-subscription headers without case sensitivity. User-Agent is selected from the file, then the subscription User-Agent, then the application version. An existing empty or unreadable `hwid` does not cause fallback to `agent_v`. Changes are read at the next subscription-update cycle.

`x-hwid`, device headers and User-Agent remain visible in this diagnostic block. Other log messages, including failed subscription imports, may contain private configuration data; review logs before sharing.

### Subscription import and VLESS export

In subscription settings, click **Import subscriptions from file** and select a UTF-8 text file with one absolute HTTP/HTTPS URL per line. Blank lines, comments and invalid URLs are skipped. This adds subscription entries; update them separately to download profiles.

Subscription names use the penultimate domain label; public suffixes are not analyzed. For example, `ent.xtls.win` produces `xtls`. If that name already exists, the next names are `xtls-2`, `xtls-3`, and so on; the suffix `-1` is not used.

After every successful subscription update, the application creates or refreshes:

```text
subs_links/<subscription-name>.txt
```

The exporter uses the first available source in this order:

1. Original VLESS links extracted from the downloaded content, preserving the exact query string, including an explicitly empty `spx=`.
2. A single Xray JSON configuration or an array of configurations. Each configuration contributes at most one link: the first usable server/user from its first VLESS outbound. The JSON `remarks` supplies the display name, falling back to the server address.
3. VLESS links rebuilt from the imported v2rayN profiles.

For Xray JSON link extraction, both legacy `settings.vnext` and flat `settings` are supported. A complete imported `Custom` JSON is passed to the core without automatic migration between these formats; its startup compatibility depends on the selected core. Supported link fields include TLS/Reality settings, TCP, WebSocket, xHTTP and gRPC transport options, `finalmask` exported as `fm`, and xHTTP `extra`. An explicitly empty Reality `spiderX` is preserved as `spx=`; gRPC `mode` or `multiMode` is mapped to `multi` or `gun`.

Links are sorted by the complete decoded name after `#`, trimmed of surrounding whitespace, using ordinal comparison without case sensitivity. Leading flags and symbols remain part of the name; an absent or empty name uses the server host. Equal names are ordered by the complete link for deterministic output. Existing files are replaced. The `subs_links` directory and local subscription input/download files are runtime data and are not intended to be committed to Git.

### XKeen configuration export

The former **Promotion** command is replaced by **XKeen** in both supported user interfaces. In the Windows toolbar it uses a router icon.

XKeen reads `xkeen_sets.ini` from the application data directory: normally the EXE directory in portable mode, or `%LOCALAPPDATA%/v2rayN` when data is stored there. The tracked [xkeen_sets.ini](xkeen_sets.ini) file is an example:

```ini
[Params]
new_format=0

[set.1]
content = xtls(vk, de, es, nl, ch, fr, hk)
content = un1c4d3(sw3)
content = arza(se1)
content = arza(no1), spx=""
```

In `[Params]`, `new_format=0` keeps the previous nested `settings.vnext` format in `04_outbounds.json`. Missing `[Params]` or `new_format` also means `0`. Set `new_format=1` to export flat `settings` for Xray 26.12.22. The option applies to all XKeen sets and does not change the application's own core configuration. Numbered directories, readme files, ZIP archives and connection parameters are preserved.

Each `[set.N]` section creates `set_N`. Each server selector in parentheses creates the next numbered directory in declaration order. A reference such as `xtls(de)` first selects subscription `xtls` and a profile whose server address starts with `de.`.

If no address matches, the selector is checked against the profile display name. Conditions separated by `&&` must all match as whole terms, ignoring case. For example, `content = arza(Sweden&&RU)` selects the first profile in `arza` whose display name contains both `Sweden` and `RU`, such as `Sweden | RU`. An address-prefix match takes priority over a display-name match; when several profiles match, the first is used.

The optional suffix `, spx="value"` applies an explicit `spiderX` override to every server listed on that `content` line; `spx=""` deliberately writes an empty value. If a subscription or server is not found, its numbered directory remains empty and the problem is included in the final report.

The export deletes previous results and recreates `xkeen_sets` in the same data directory after reading the INI and finding at least one set. Save any results you need before exporting again:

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

The application uses `7.25.6.alex` as its informational/product version. This value is visible in the main window title and in Windows file properties. The numeric file and assembly version remains `7.25.6.0` for compatibility.

### Windows packages

Build `7.25.6.alex` using the manual workflows below and select branch `v7_25_6`. [GitHub Releases](https://github.com/PrtUsr1976/v2rayN/releases) contains previously published builds; check their version before installing. The Light package requires a separately installed .NET Desktop Runtime and proxy cores.

The following manual GitHub Actions workflows are also available:

| Build | Contents | Requirements |
|---|---|---|
| [Light](https://github.com/PrtUsr1976/v2rayN/actions/workflows/build-windows-framework-dependent.yml) | Application and libraries; no bundled .NET; no proxy cores | Install .NET Desktop Runtime and add the required cores |
| [Medium](https://github.com/PrtUsr1976/v2rayN/actions/workflows/build-windows-self-contained.yml) | Application and bundled .NET; no proxy cores | Add the required cores |
| [Full](https://github.com/PrtUsr1976/v2rayN/actions/workflows/build-windows-full.yml) | Application, bundled .NET, and proxy cores | Ready-to-use package |

All three custom workflows target Windows x64 and include the AmazTool updater and `agent_v` next to `v2rayN.exe`. Their contents are described here; GitHub Actions were not run during the documentation audit.

### Project structure and workflow

The source tree remains in `v2rayN/` so upstream project references, the submodule path and existing GitHub Actions continue to use their original paths. Component documents, requirements and reports are stored in `project_items/v2rayn`; current rules are in `project_rules`. Reproducible data and logs use the ignored `working_data/` and `temp_fldr/` directories.

Local work uses the shared `new-project` runner. Start a chat from the repository root with:

```powershell
pwsh -File .\ps_scripts\Invoke-CodexWorkflow.ps1 -InitializeChat
```

Register each complete request and execute it in a separate runner invocation, using the current CODEX_THREAD_ID and a fresh request ID. Check the actual exit code and the saved result. See [AGENTS.md](AGENTS.md), the [workflow rules](project_rules/EDIT_RULES.md) and the [action catalog](ps_scripts/README.md).

Project actions include TestServiceLib, BuildReplacements, CompareXKeenSets, InspectRuntime, FindCustomChanges and RuntimeLog. GitStatus/GitDiff inspect the repository; GitSave creates an explicitly requested commit, and GitPush publishes it separately. The former standalone scripts and their shared task JSON files have been replaced.

BuildReplacements publishes the complete framework-dependent Windows x64 application and AmazTool updater into a fresh `working_data/v2rayn/replacement_bins/<request-id>` directory, including dependencies, native libraries, translations, deps.json and runtimeconfig.json.

When the writable `replacement_bins` file root is configured in the ignored `toolchains.local.json`, BuildReplacements delivers only files added or changed since the last verified delivery, using SHA-256. The complete baseline is stored in `working_data/v2rayn/build/replacement-receipt.json`, independently of the delivery directory. An unchanged build copies nothing; missing baseline means an initial full delivery. `toolchains.example.json` documents the fields. User HWID files and runtime settings are preserved. `replacement-manifest.json` records the delivered file set. Canonical runtime checksums and project adaptations are recorded in `ps_scripts/WORKFLOW_RUNTIME.json`.

Unit tests cover TUN startup arguments/settings, subscription headers and nonstandard User-Agent values, TXT subscription import, original/JSON VLESS export, custom JSON SOCKS-port detection, and XKeen selectors, output normalization, readme formatting and ZIP contents.

### Search terms

`v2rayN TUN does not start`, `v2rayN TUN startup problem`, `v2rayN TUN first launch`, `v2rayN TUN hangs`, `v2rayN TUN freeze`, `v2rayN agent_v`, `v2rayN custom HTTP headers`.

---

<a id="русский"></a>

## Русский

### Отличия от оригинального v2rayN

По сравнению с исходным проектом [2dust/v2rayN](https://github.com/2dust/v2rayN) версии 7.25.6 в этой сборке добавлены:

- импорт адресов подписок из текстового файла;
- формирование имён подписок из доменов;
- автоматический экспорт VLESS-ссылок после обновления подписок, включая подписки в формате Xray JSON;
- экспорт наборов конфигураций для XKeen вместе с ZIP-архивами;
- пользовательские HTTP-заголовки подписок из `hwid` или `agent_v` и диагностическое журналирование запросов;
- отложенный и контролируемый запуск TUN с повторными попытками и резервным обычным подключением;
- определение SOCKS-порта и восстановление запуска вспомогательного TUN-ядра для пользовательских JSON-профилей Xray/HAPP;
- очередь перезапусков ядра с отбрасыванием запросов для устаревшего сервера или состояния TUN;
- версия `7.25.6.alex` в заголовке программы и свойствах файлов;
- ручные варианты сборки Windows x64 Light, Medium и Full;
- PowerShell-скрипты обслуживания, сборки и сравнения в `ps_scripts`.

Полная карта доработок, их ограничений, исходников и проверок — в [CUSTOM_FEATURES.md](project_items/v2rayn/docs/CUSTOM_FEATURES.md).

### Исправление запуска TUN

Эта модификация предназначена для случаев, когда режим TUN в v2rayN не запускается после входа в Windows, не работает при первом запуске или начинает работать только после повторного запуска программы.

В Windows WPF параметр:

```text
v2rayN.exe -tundelay <секунды>
```

позволяет сначала запустить программу без TUN, а затем включить TUN с заданной задержкой. При `-tundelay 0` автоматическое включение TUN отключено.

Для Xray и sing-box в Windows также добавлены наблюдение за запуском TUN, до трёх попыток с паузой пять секунд и переход к запуску выбранного сервера без TUN, если все попытки завершились неудачно. Время наблюдения задаётся параметром `TunStartObservationSeconds` в файле `finetunes.ini`: допустимы 20–300 секунд, по умолчанию 20. После изменения перезапустите приложение.

Изменения повышают надёжность запуска и упрощают диагностику, но не гарантируют устранение всех возможных проблем TUN, драйверов или сети.

При импорте пользовательских JSON-конфигураций Xray, в том числе HAPP, сохраняется первый корректный входящий SOCKS-порт для подключения вспомогательного TUN-ядра. Сначала запускается основное ядро и ожидается его прокси-порт, затем для вспомогательного TUN-ядра выполняются наблюдение и повторные попытки. Ручное отключение TUN отменяет наблюдение или ожидание следующей попытки, позволяя продолжить ожидающий перезапуск без TUN.

Подробности: [описание запуска TUN](project_items/v2rayn/docs/TUN_STARTUP_FIX.md).

### Перезапуски ядра и диагностика

Пока выполняется перезапуск ядра, в очереди сохраняется только последний поступивший запрос. В запросе фиксируются выбранный профиль и состояние TUN; если они уже не соответствуют текущему выбору, запрос отбрасывается до выполнения.

В журнале указываются номер и источник запроса перезапуска, номер загрузки ядра, тип и PID основного и вспомогательного процессов, попытки TUN, отмена и резервный запуск. При остановке процесса записываются затраченное время, код завершения при его наличии и тайм-ауты остановки. Это помогает отличать сбои запуска от повторных запросов перезапуска.

### HWID и пользовательские заголовки подписки

Добавлена загрузка HWID и произвольных пользовательских HTTP-заголовков запросов подписки из файлов `hwid` и `agent_v`. Программа сначала ищет файл `hwid` рядом с `v2rayN.exe`, а при его отсутствии использует `agent_v`. Значение `x_hwid` или `x-hwid` из выбранного файла передаётся серверу в заголовке `x-hwid`; в том же файле можно указать User-Agent, ОС и модель устройства. Блок `SUBSCRIPTION REQUEST` содержит адрес сервера без пути, userinfo и query, выбранный User-Agent и заголовки файла. Распознаваемые чувствительные заголовки маскируются; этот блок не является полным дампом HTTP-запроса.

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

Заголовки файла имеют приоритет над одноимёнными заголовками отдельной подписки без учёта регистра. User-Agent выбирается из файла, затем из настройки User-Agent подписки, затем используется версия приложения. Существующий пустой или недоступный `hwid` не переключает чтение на `agent_v`. Изменения файла читаются при следующем цикле обновления подписок.

Значения `x-hwid`, заголовков устройства и User-Agent в этом блоке не маскируются. Другие сообщения журнала, включая ошибки импорта подписок, могут содержать приватные конфигурации; проверяйте журнал перед передачей.

### Импорт и экспорт подписок

В окне настройки подписок нажмите **Import subscriptions from file** и выберите UTF-8 TXT: один абсолютный HTTP/HTTPS URL в строке. Пустые строки, комментарии и неверные URL пропускаются. Импорт добавляет записи подписок; для скачивания профилей затем выполните их обновление.

Имя подписки создаётся из предпоследней части домена без анализа публичных суффиксов. Например, для `ent.xtls.win` используется имя `xtls`. При совпадении имён создаются `xtls-2`, `xtls-3` и далее; имя `xtls-1` не используется.

После каждого успешного обновления подписки рядом с программой создаётся или обновляется:

```text
subs_links/<имя-подписки>.txt
```

Экспортёр выбирает первый доступный источник в следующем порядке:

1. Исходные VLESS-ссылки из загруженного содержимого. Строка параметров сохраняется без пересборки, в том числе явно пустое значение `spx=`.
2. Одна конфигурация Xray JSON или массив конфигураций. Для каждой берётся не более одной ссылки: первый пригодный сервер/пользователь из первого VLESS-outbound. Имя берётся из `remarks`, а при его отсутствии — из адреса сервера.
3. VLESS-ссылки, сформированные из импортированных профилей v2rayN.

При извлечении VLESS-ссылок из Xray JSON поддерживаются старый `settings.vnext` и плоский `settings`. Полный импортированный `Custom` JSON передаётся ядру без автоматической миграции между форматами; совместимость его запуска зависит от выбранного ядра. Для ссылок поддерживаются поля TLS/Reality, параметры транспортов TCP, WebSocket, xHTTP и gRPC, `finalmask` с экспортом в `fm` и xHTTP `extra`. Явно пустой Reality `spiderX` сохраняется как `spx=`; gRPC `mode` или `multiMode` преобразуется в `multi` либо `gun`.

Ссылки сортируются по полному декодированному имени после `#` без окружающих пробелов, с порядковым сравнением без учёта регистра. Начальные флаги и значки участвуют в сортировке; при отсутствии или пустом имени используется адрес хоста. При одинаковых именах порядок определяется полной ссылкой. Старое содержимое файла перезаписывается. Папка `subs_links`, входные файлы подписок и загруженные конфигурации являются локальными данными и не предназначены для Git.

### Экспорт для XKeen

Команда «Продвижение» заменена кнопкой **XKeen**. Функция доступна в WPF и Avalonia; в панели Windows используется значок роутера.

XKeen читает `xkeen_sets.ini` из рабочей папки приложения: в портативном режиме это папка EXE, при хранении данных в AppData — `%LOCALAPPDATA%/v2rayN`. Корневой файл [xkeen_sets.ini](xkeen_sets.ini) служит примером формата:

```ini
[Params]
new_format=0

[set.1]
content = xtls(vk, de, es, nl, ch, fr, hk)
content = un1c4d3(sw3)
content = arza(se1)
content = arza(no1), spx=""
```

В `[Params]` параметр `new_format=0` сохраняет прежний вложенный `settings.vnext` в `04_outbounds.json`. Если секции или параметра нет, также используется `0`. Для плоского `settings`, который требуется Xray 26.12.22, задайте `new_format=1`. Параметр общий для всех наборов XKeen и не меняет конфигурацию ядра самого приложения. Нумерация папок, readme, ZIP и параметры подключения сохраняются.

Каждая секция `[set.N]` создаёт набор `set_N`. Для каждого селектора сервера в скобках последовательно создаётся отдельная нумерованная папка. Запись `xtls(de)` сначала ищет подписку `xtls` и профиль, адрес сервера которого начинается с `de.`.

Если совпадения по адресу нет, селектор проверяется по отображаемому имени профиля. Все условия, разделённые `&&`, должны встречаться в имени как отдельные слова или фразы; регистр не учитывается. Например, `content = arza(Sweden&&RU)` выбирает первый профиль подписки `arza`, имя которого содержит и `Sweden`, и `RU`, например `Sweden | RU`. Совпадение по префиксу адреса имеет приоритет перед поиском по имени; при нескольких совпадениях используется первый профиль.

Необязательное окончание `, spx="значение"` явно переопределяет `spiderX` для всех серверов в этой строке `content`; запись `spx=""` намеренно задаёт пустое значение.

После чтения INI и обнаружения хотя бы одного набора старая папка `xkeen_sets` в той же рабочей папке полностью очищается. Сохраните нужные результаты до повторного экспорта. В найденных позициях создаётся `04_outbounds.json` на основе актуального профиля и штатного генератора Xray. Результат содержит прокси-outbound с тегом `vless-reality`, а также outbounds `direct` и `block`. Для `spiderX` действует приоритет: явное значение `spx` из `xkeen_sets.ini`; точная исходная VLESS-ссылка из `subs_links`; профиль v2rayN, если сохранённая ссылка не найдена. В найденной исходной ссылке `spx=%2F` преобразуется в `/`, явно указанный `spx=` остаётся пустым, а при отсутствии параметра `spx` используется значение по умолчанию `/`. Если подписка или сервер не найдены, соответствующая папка остаётся пустой, а ошибка добавляется в итоговый отчёт.

В корне каждого `set_N` создаётся `readme.txt`: сначала нумерованный список имён серверов с именами подписок, по две записи в строке, затем через пустую строку — доступные VLESS-ссылки. Приоритет у исходных ссылок из `subs_links`. Рядом создаётся архив `set_N.zip`, содержащий `readme.txt` и все нумерованные папки, включая пустые.

Если ошибок нет, программа выводит:

```text
Экспорт конфигов успешно завершен!
```

При ошибках обработка остальных записей продолжается, после чего показывается общий отчёт.

### Версия сборки

Информационная и продуктовая версия изменена на `7.25.6.alex`. Она отображается в заголовке главного окна и свойствах EXE/DLL. Числовая версия файлов и сборок сохранена как `7.25.6.0` для совместимости.

### Сборки Windows

Для сборки `7.25.6.alex` запустите нужный ручной workflow в [GitHub Actions](https://github.com/PrtUsr1976/v2rayN/actions), выбрав ветку `v7_25_6`. В [GitHub Releases](https://github.com/PrtUsr1976/v2rayN/releases) размещены ранее опубликованные сборки; перед установкой проверьте их версию.

Во все три варианта Windows x64 включаются помощник обновления AmazTool и `agent_v` рядом с `v2rayN.exe`. Здесь описан состав workflow; при проверке документации GitHub Actions не запускались. Light содержит приложение и библиотеки и требует установленного .NET 10 Desktop Runtime и отдельно добавленных прокси-ядер; Medium включает .NET, но требует ядер; Full включает и .NET, и ядра.

### Структура проекта и общий раннер

Исходники остаются в `v2rayN/`, сохраняя пути проектов upstream, подмодуля и GitHub Actions. Документация, требования и существенные отчёты компонента находятся в `project_items/v2rayn`, действующие правила — в `project_rules`. Воспроизводимые данные и журналы размещаются в полностью исключённых из Git папках `working_data/` и `temp_fldr/`.

Работа выполняется через общий раннер `new-project`. Начало работы чата из корня репозитория:

```powershell
pwsh -File .\ps_scripts\Invoke-CodexWorkflow.ps1 -InitializeChat
```

Полный запрос с текущим CODEX_THREAD_ID и новым id отдельно регистрируется и отдельно исполняется. После завершения проверяются фактический код возврата и сохранённый result. Порядок — в [AGENTS.md](AGENTS.md), [правилах запуска](project_rules/EDIT_RULES.md) и [каталоге действий](ps_scripts/README.md).

Для проекта доступны TestServiceLib, BuildReplacements, CompareXKeenSets, InspectRuntime, FindCustomChanges и RuntimeLog. Состояние и diff читаются через GitStatus/GitDiff. GitSave создаёт коммит по явному поручению, а GitPush выполняет отдельную отправку. Прежние самостоятельные скрипты и общие JSON-задания заменены именованными действиями.

BuildReplacements формирует полный framework-dependent Windows x64 publish приложения и помощника обновления AmazTool в новой папке `working_data/v2rayn/replacement_bins/<request-id>`. В комплект входят зависимости, нативные библиотеки, переводы, deps.json и runtimeconfig.json.

Если в игнорируемом `toolchains.local.json` настроен корень записи `replacement_bins`, BuildReplacements копирует туда только новые и изменённые с последней подтверждённой поставки файлы, сравнивая SHA-256. Полный эталон хранится в `working_data/v2rayn/build/replacement-receipt.json` отдельно от папки доставки. При отсутствии изменений ничего не копируется; при отсутствии эталона выполняется начальная полная поставка. Поля показаны в `toolchains.example.json`. Пользовательские HWID и рабочие настройки сохраняются; состав комплекта записывается в `replacement-manifest.json`. Канонические SHA runtime и проектные адаптации перечислены в `ps_scripts/WORKFLOW_RUNTIME.json`.

Модульные тесты проверяют параметры и настройки запуска TUN, заголовки подписки и нестандартный User-Agent, импорт TXT, экспорт исходных/JSON VLESS-ссылок, определение SOCKS-порта пользовательских JSON-конфигураций, селекторы XKeen, нормализацию конфигов, оформление readme и содержимое ZIP.

**Ключевые слова:** `v2rayN TUN не запускается`, `v2rayN зависает TUN`, `v2rayN TUN запускается только со второго раза`, `v2rayN agent_v`, `v2rayN пользовательские HTTP-заголовки`.

## Upstream project, license, and credits

- Upstream project: [2dust/v2rayN](https://github.com/2dust/v2rayN)
- Upstream documentation: [v2rayN Wiki](https://github.com/2dust/v2rayN/wiki)
- Proxy cores: [Xray-core](https://github.com/XTLS/Xray-core) and [sing-box](https://github.com/SagerNet/sing-box)
- License: [GNU General Public License v3.0](LICENSE)

Thanks to the upstream v2rayN maintainers, contributors, translators, and the developers of the supported proxy cores.
