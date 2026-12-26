# Доработки сборки 7.25.6.alex

Документ описывает возможности нашей сборки относительно upstream 7.25.6 и уточняет их границы. Пользовательские примеры находятся в [README](../../../README.md), запуск TUN — в [TUN_STARTUP_FIX.md](TUN_STARTUP_FIX.md), сопровождение проекта — в [каталоге действий](../../../ps_scripts/README.md). Версия 8.x в эту сборку не переносилась.

## Карта реализации и документации

| Доработка | Реализация | Проверка или подробности |
| --- | --- | --- |
| Отложенное включение TUN в Windows WPF через -tundelay | [StartupArgumentHelper.cs](../../../v2rayN/ServiceLib/Common/StartupArgumentHelper.cs), [App.xaml.cs](../../../v2rayN/v2rayN/App.xaml.cs) | [StartupArgumentHelperTests.cs](../../../v2rayN/ServiceLib.Tests/Common/StartupArgumentHelperTests.cs) |
| Наблюдение, три попытки запуска, отмена и fallback TUN; сохранение Wintun | [CoreManager.cs](../../../v2rayN/ServiceLib/Manager/CoreManager.cs), [TunStartupSettings.cs](../../../v2rayN/ServiceLib/Common/TunStartupSettings.cs) | [Настройки и ограничения](TUN_STARTUP_FIX.md), [TunStartupSettingsTests.cs](../../../v2rayN/ServiceLib.Tests/Common/TunStartupSettingsTests.cs) |
| Очередь reload с отбрасыванием устаревшего выбора, журналы запуска и остановки процессов | [MainWindowViewModel.cs](../../../v2rayN/ServiceLib/ViewModels/MainWindowViewModel.cs), [ProcessService.cs](../../../v2rayN/ServiceLib/Services/ProcessService.cs) | [Диагностика TUN](TUN_STARTUP_FIX.md) |
| HWID и заголовки из hwid/agent_v, точный User-Agent в обоих загрузчиках | [AgentVSubscriptionService.cs](../../../v2rayN/ServiceLib/Services/AgentVSubscriptionService.cs), [DownloadService.cs](../../../v2rayN/ServiceLib/Services/DownloadService.cs) | [AgentVSubscriptionServiceTests.cs](../../../v2rayN/ServiceLib.Tests/Services/AgentVSubscriptionServiceTests.cs), [DownloadServiceHeadersTests.cs](../../../v2rayN/ServiceLib.Tests/Services/DownloadServiceHeadersTests.cs) |
| Импорт URL подписок из TXT и имена из домена | [SubscriptionFileImportService.cs](../../../v2rayN/ServiceLib/Services/SubscriptionFileImportService.cs), [SubSettingViewModel.cs](../../../v2rayN/ServiceLib/ViewModels/SubSettingViewModel.cs) | [SubscriptionFileImportServiceTests.cs](../../../v2rayN/ServiceLib.Tests/Services/SubscriptionFileImportServiceTests.cs) |
| Экспорт исходных и восстановленных VLESS-ссылок, JSON, сортировка по имени | [SubscriptionVlessExportService.cs](../../../v2rayN/ServiceLib/Services/SubscriptionVlessExportService.cs) | [SubscriptionVlessExportServiceTests.cs](../../../v2rayN/ServiceLib.Tests/Services/SubscriptionVlessExportServiceTests.cs) |
| SOCKS-порт полного Xray/HAPP JSON для TUN pre-core | [V2rayFmt.cs](../../../v2rayN/ServiceLib/Handler/Fmt/V2rayFmt.cs), [ConfigHandler.cs](../../../v2rayN/ServiceLib/Handler/ConfigHandler.cs) | [HappProfileImportTests.cs](../../../v2rayN/ServiceLib.Tests/Fmt/HappProfileImportTests.cs), [ConfigHandlerCustomSubscriptionTests.cs](../../../v2rayN/ServiceLib.Tests/Handler/ConfigHandlerCustomSubscriptionTests.cs) |
| Кнопка XKeen, селекторы, исходные ссылки, spiderX, папки, readme и ZIP | [XKeenExportService.cs](../../../v2rayN/ServiceLib/Services/XKeenExportService.cs) | [XKeenExportServiceTests.cs](../../../v2rayN/ServiceLib.Tests/Services/XKeenExportServiceTests.cs) |
| Выбор старого или нового settings для XKeen | [xkeen_sets.ini](../../../xkeen_sets.ini), [XKeenExportService.cs](../../../v2rayN/ServiceLib/Services/XKeenExportService.cs) | [XKeenFormatTests.cs](../../../v2rayN/ServiceLib.Tests/Services/XKeenFormatTests.cs) |
| Версия .alex и ручные Windows Light/Medium/Full | [Directory.Build.props](../../../v2rayN/Directory.Build.props), [workflow](../../../.github/workflows/build-windows-framework-dependent.yml) | [README](../../../README.md), [отчёт обновления](../reports/UPGRADE_7.25.6.md) |
| Новая структура и общий раннер с проектными действиями | [AGENTS.md](../../../AGENTS.md), [Project-Actions.ps1](../../../ps_scripts/Project-Actions.ps1) | [Миграция](../reports/WORKFLOW_MIGRATION.md), [каталог действий](../../../ps_scripts/README.md) |
| Полный publish приложения и AmazTool, выдача изменений в newbins, InspectRuntime | [Project-V2RayN.ps1](../../../ps_scripts/Project-V2RayN.ps1), [Project-RuntimeAudit.ps1](../../../ps_scripts/Project-RuntimeAudit.ps1) | [Проверка рабочего комплекта](../reports/RUNTIME_AUDIT_2026-12-26.md) |

Проверки в таблице относятся к перечисленным аспектам. Например, тест настроек TUN не подтверждает создание интерфейса и передачу реального трафика. Поле RequestHeaders отдельной подписки и новые возможности протоколов upstream 7.25.6 не следует целиком относить к нашим доработкам.

## TUN и полные JSON-профили

-tundelay поддерживает формы `-tundelay 20` и `-tundelay=20`. Без параметра действует обычная настройка запуска. Ноль, пропущенное или неверное значение при наличии параметра отключают автоматическое включение TUN. Командная опция подключена в Windows WPF.

finetunes.ini читается при создании CoreManager. Для изменения периода наблюдения перезапустите приложение. Значение TunStartObservationSeconds вне 20–300, отсутствующий параметр или отсутствующий файл приводят к использованию 20; файл создаётся или исправляется, если запись доступна.

Под «HAPP» здесь понимается полный Xray JSON, например полученный для такого клиента. Доработка находит первый inbound протокола socks с портом 1–65535. Значение PreSocksPort подписки имеет приоритет перед обнаруженным портом. Это не отдельная интеграция с приложением HAPP.

| Материал | Поведение |
| --- | --- |
| Обычный профиль VLESS в v2rayN | Штатный генератор 7.25.6 создаёт плоский settings для нового Xray. |
| Исходный VLESS URI | При прямом извлечении из текста сохраняется строка ссылки с её параметрами. |
| Извлечение VLESS URI из Xray JSON | Поддерживаются settings.vnext и плоский settings; берётся не более одной ссылки на конфигурацию. |
| Полный профиль Custom с готовым JSON | JSON сохраняется и копируется ядру без автоматической миграции vnext в плоский settings. Совместимость запуска зависит от содержимого и версии ядра. |
| 04_outbounds.json для XKeen | 0 или отсутствие new_format сохраняет старый формат; 1 включает плоский settings. Параметр не меняет полный Custom JSON и конфигурацию ядра приложения. |

Сохранение полного Custom JSON без миграции подтверждается [CoreConfigHandler.cs](../../../v2rayN/ServiceLib/Handler/CoreConfigHandler.cs). Поддержка двух форматов при извлечении ссылок не означает, что любой старый полный JSON запустится с новым Xray.

## HWID и диагностика запросов

Приложение читает идентификатор из файла; собственного генератора HWID в этой доработке нет. По умолчанию выбирается hwid рядом с EXE, а agent_v используется только при отсутствии hwid. Пустой, некорректный или недоступный существующий hwid не переключает чтение на agent_v. Переменная V2RAYN_AGENT_V_PATH может указать файл либо папку; относительный путь считается от папки EXE, переменные окружения в пути раскрываются.

Значения читаются один раз в начале цикла обновления подписок и применяются также к дополнительным URL. После изменения файла запустите новое обновление подписок.

Заголовки отдельной подписки служат основой; заголовки файла заменяют совпадающие имена без учёта регистра. User-Agent выбирается отдельно: непустое значение файла, затем User-Agent подписки, затем версия v2rayN. Поле User-Agent внутри JSON RequestHeaders отдельной подписки этот выбор не переопределяет.

Блок SUBSCRIPTION REQUEST выводит выбранный User-Agent, заголовки файла и адрес сервера без пути, userinfo и query. Он не является полным дампом HTTP-запроса и не перечисляет все RequestHeaders отдельной подписки. Authorization, Proxy-Authorization, Cookie, Set-Cookie и имена, содержащие api-key, token или secret, маскируются. x-hwid, сведения об устройстве и User-Agent не маскируются.

Это правило относится к указанному блоку. Другие журналы, в частности запись ответа при неудачном импорте подписки, могут содержать конфигурации и личные данные. Перед передачей журнала проверяйте его содержимое.

## Импорт подписок и VLESS-ссылки

В настройках подписок нажмите **Import subscriptions from file**, выберите UTF-8 TXT и затем обновите добавленные подписки. Импорт добавляет записи URL, но сам их не скачивает. Принимаются только абсолютные HTTP/HTTPS URL. Пустые строки, строки с # или ; и неверные URL пропускаются.

Имя берётся из предпоследней части домена без анализа публичных суффиксов; для ent.xtls.win получается xtls, для a.example.co.uk — co. При совпадении имени без учёта регистра используются суффиксы -2, -3 и далее. Повторный URL сам по себе не исключается.

VLESS-экспорт выполняется после успешного импорта содержимого подписки. Он сначала ищет видимые vless:// ссылки в полученном тексте, затем разбирает JSON, затем формирует ссылки только из обычных VLESS-профилей. Сам экспортёр Base64 не декодирует. Поэтому сохранение точных исходных параметров зависит от представления, полученного экспортёром; резервное восстановление из профиля не сохраняет неизвестные ему параметры.

Файл subs_links использует имя подписки с заменой недопустимых символов на _. Пустое имя заменяется на subscription. При отсутствии подходящих VLESS-ссылок создаётся пустой файл, прежнее содержимое заменяется. Данные записываются в UTF-8 без BOM через временный файл.

## XKeen и расположение файлов

XKeen доступен в WPF и Avalonia. При экспорте используется рабочая папка Utils.StartupPath(): в портативном режиме это папка EXE, при хранении данных в AppData — %LOCALAPPDATA%/v2rayN. Здесь читается xkeen_sets.ini и пересоздаётся xkeen_sets.

До очистки проверяются чтение INI и наличие хотя бы одного набора. После этого старые результаты целиком удаляются, даже если далее найдутся ошибки отдельных записей. Сохраните нужные результаты перед новым экспортом. Номера следуют порядку content и селекторов; отсутствующий сервер оставляет пустую папку и отметку в отчёте/readme.

В [Params] допустимы только new_format=0 и new_format=1. Имена секции и ключа нечувствительны к регистру. Неверная строка добавляется в ошибки; сохраняется последнее принятое значение, исходно 0. При преобразовании старого массива в плоский settings требуется ровно один endpoint и, при наличии users, ровно один пользователь; иначе выдаётся ошибка без молчаливого отбрасывания объектов.

Нормализация XKeen удаляет mux, служебные email/security пользователя VLESS/VMess, выставляет level=0, убирает Reality show и пустой mldsa65Verify, заменяет raw на tcp. Параметры Reality, включая spiderX и непустой mldsa65Verify, сохраняются. Тег прокси — vless-reality; добавляются direct и block.

hwid, agent_v, finetunes.ini и автоматический subs_links используют папку EXE независимо от рабочей папки. При раздельном хранении в AppData XKeen ищет subs_links в своей рабочей папке; если исходная ссылка не найдена, используется профиль. Автоматического переноса этих файлов между папками нет.

## Сборка и проверка полноты

Варианты Windows Light/Medium/Full включают AmazTool и agent_v; различия по .NET и ядрам описаны в README. Локальный BuildReplacements также публикует AmazTool, но не переносит персональные hwid/agent_v. В newbins выдаётся разница по SHA с последней подтверждённой поставкой; полный эталон остаётся в working_data отдельно от newbins. При очистке working_data эталон может быть утрачен, и следующая выдача будет полной.

Сверка документации выполнена 26.12.2026 по текущему коду, UI, INI, тестам и скриптам ветки v7_25_6. Ранее были выполнены 200 тестов приложения и успешные Windows build/publish. При этой сверке изменялась документация; приложение, TUN и GitHub Actions повторно не запускались. Текущее состояние проверок хранится в [CURRENT_STATE.md](CURRENT_STATE.md).
