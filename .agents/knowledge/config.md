# Конфигурация CI

Справочник `ci/config.json` и `ci/config_global.json`. Правила, которые действуют в каждом сеансе, остаются в `AGENTS.md`.

Оба файла читает `ProjectData.ПолучитьЗначениеНастройки` (`ci/os/internal/Classes/internal/Classes/internal/Classes/ProjectData.os`). Сначала `./ci/config.json`, затем `./ci/config_global.json`. Имя настройки — путь через точку, например `local.onecConfig` или `paths.templatesSrc`. На каждом шаге берётся поле `value`. Первый файл, в котором путь находится целиком, и есть ответ. Если один и тот же путь есть в обоих, побеждает `config.json`.

Узел везде один и тот же: `description` и `value`. В `value` строка, массив или снова такие же узлы. В dotted-имени нет ни `description`, ни `value`.

Секретов в этих файлах нет. Файл учётных данных — `paths.secretDataSrc` (`./data.sqlite`), рядом лежит `data.sqlite.gpg`. В JSON только имена полей (`ai.tokenField`, `sonar.tokenField` и остальные `*tokenField`). Расшифровка, правка таблицы `test_params` и обратное шифрование — `lua ci/secret-data.lua`, описание в `.agents/skills/secret-data/SKILL.md`.

`config_global.json` описывает этот стенд: абсолютные пути, версии библиотеки, адреса сервисов. Поведение библиотеки под эти пути не подстраивать.

## `ci/config.json`

Настройки репозитория.

| Раздел | Что внутри |
| --- | --- |
| `primary` | `version`, `repoUrl` |
| `paths` | каталоги репозитория: исходники, словари, шаблоны (`paths.templatesSrc`), `secretDataSrc` |
| `docs` | каталоги Docusaurus |
| `tests` | каталог YAxUnit, каталог тестовых баз |
| `localization.langsVars` | имена EDT-проекта, баз и прочие данные языка |
| `packaging` | `postinst` / `postrm` |
| `ai`, `sonar`, `sourceforge` | имена полей секретов и имя проекта SourceForge |
| `github`, `sourcecraft` | имена полей токенов и базовые URL контента |
| `oscript`, `sbsl`, `release` | зависимости OPM и параметры выпуска |

## `ci/config_global.json`

Настройки этой машины.

| Раздел | Что внутри |
| --- | --- |
| `primary` | `ointCurrentVersion`, `ointPreviousVersion`. Их пишет `Versioning.os` |
| `local` | платформа 1С (`onecConfig`, `onecClient`, `1cVersion`), OneScript, vrunner, ibsrv, gh, Inno Setup, каталоги движков и артефактов, каталоги тестовой документации `docsTestPublish` для nginx стенда |
| `localization` | `mainLang`, список `langs`, короткие `langsVars` |
| `packaging` | maintainer и WSL-дистрибутивы deb/rpm/appimage |
| `ai` | `useAi`, `openAiUrl`, `textModel`, блок `mcp` |
| `sonar` | URL сервера и ключ проекта |
| `sourceforge` | логин, хост, пути к ключам |
| `replacements` | замены при конвертации 1С → OneScript |

`local.vrunnerPath` должен указывать на vanessa-runner 2.x (проверена 2.6.1). 3.x не подходит: в ней удалён `--nocacheuse`, а `run enterprise` открывает клиент без запуска тестов. Если vrunner на стенде отсутствует, ставить строго `opm install vanessa-runner@2.6.1`, а не последнюю версию.

После установки 2.6.1 в `D:/OneScript/lib/vanessa-runner/src/oscript.cfg` оставить только строку `lib.additional=../oscript_modules`, убрав `lib.system=../oscript_modules`: с заменой системного каталога на OneScript 2.1.0 vrunner падает с `Type is not defined (НастройкиЛогирования)` в logos. Другие пакеты из hub на стенде (`1testrunner`) используют такой же `oscript.cfg`. Переустановка vrunner возвращает исходный файл — правку повторить.

## MCP документации

Справочник методов для сайта собирает `DocsGenerator.os` в `docs/<язык>/mcp/methods.json`. `DocsDeployScript.os` копирует его в статику сборки (`/mcp/methods.json`) и выкладывает исходники сервера из `docs.mcpServerSrc` в `docs.remoteMcpSrc` (`www/mcp-server`).

На хостинге процесс запускается из этого каталога: `npm install` один раз, затем `node server.mjs`. Индекс — файл опубликованного сайта, путь в `MCP_INDEX`. Адрес — `MCP_HOST` (по умолчанию `127.0.0.1`), порт — `PORT` (по умолчанию `8787`). Веб-сервер сайта направляет `https://openintegrations.dev/mcp` на этот порт. Инструменты: `list_libraries`, `list_library_methods`, `search_methods`, `get_method`. После новой выкладки сервер перечитывает индекс по времени файла.

Задания тестовой документации (`DocsDeployScript.os test ru|en`) после успешной сборки сами перезапускают отдельный процесс. Индекс — `mcp/methods.json` собранного сайта в workspace задания. Порт языка — `docs.testMcpPort` (`8787` ru, `8788` en). Адрес и разрешённые `Host` — `local.docsMcpTestBind` и `local.docsMcpTestAllowedHosts`. Процесс стартует через `Win32_Process.Create`, поэтому он остаётся после окончания задания. Следующая тестовая сборка того же языка останавливает слушателя порта и поднимает процесс заново. Если индекса в сборке нет, выкладка документации продолжается без сервера.

## MCP справки платформы

`ai.mcp` в `config_global.json`:

- `cachePath` — каталог скачанных файлов MCP. Сейчас `./.agents/mcp/cache`.
- `downloads` — URL файлов, которые надо положить в этот каталог перед агентом. Имя файла берётся из URL.

Каталог `cachePath` в `.gitignore`. Какой сервер подключать, написано в `ci/alpaca/agents/<id>/mcp.json`: задание сохраняет эти серверы для проекта этого каталога в настройках T3 Code. Имя сервера — латиница с маленькой буквы, как требует T3 Code.

Перед каждым агентским режимом `runAgent` вызывает `ci/alpaca/prepare-mcp.lua` под блокировкой T3. Запись `environment: true` включает уже настроенный в T3 сервер по имени. Скрипт читает рабочее дерево. Если блока `ai.mcp` в нём нет, берёт `ci/config_global.json` с `origin/main`. Уже скачанный непустой файл повторно не качается. Платформа в `mcp.json` агента — каталог той же установки, что `local.onecConfig`.
