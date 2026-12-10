# Jenkins

Справочник заданий и параметров. Правила, которые действуют в каждом сеансе, остаются в `AGENTS.md`.

## Jenkins

Имя `https://jenkins.openintegrations.dev` резолвится только DNS-сервером самого Jenkins (`jenkinsHost` в `ci/config_global.json`). С этой машины оно недоступно. Отсюда открывать и вызывать HTTP по Tailscale: `http://100.74.74.9:8080/`. Путь задания тот же: `http://100.74.74.9:8080/job/OPITest/job/OpiFullTest/job/OpiOsWinRu/`. Если MCP вернул ссылку на `jenkins.openintegrations.dev`, для браузера и curl с этого ПК подставлять хост Tailscale, схему `http` и порт `8080`. Задания читать и запускать через MCP namespace `user-jenkins`.

`fullName` пишется через `/` (`OPITest/OpiFullTest/OpiOsWinRu`). Каталог `...\Jenkins\.jenkins\workspace\OPITest\OpiFullTest\OpiOsWinRu` — это тот же `fullName` с `\` вместо `/`.

Поиск и чтение:

- `getJobs` с `parentFullName` и `tree=jobs[name,fullName,url]`. `limit` не больше 10. Без `tree` ответ огромный и обрывается по таймауту. `getJob` по имени папки (`OPITest`, `OpiBuild`) ничего не возвращает — дочерние задания смотреть через `getJobs`.
- У корневого `WorkflowJob` в ответе `getJobs` часто есть только `_class`, без `name`. Имя такого задания проверять точечным `getJob`.
- Лог и тесты упавшего прогона: `getBuild`, `getBuildLog`, `searchBuildLog`, `getTestResults`. Очередь: `getQueueItem`, статус сервера: `getStatus`.
- `triggerBuild` и `rebuildBuild` вызывать, только когда пользователь прямо просит запустить прогон. Цикл Alpaca запускает сборку и тесты сам; из чата его не повторять.
- У `BigFloppa`, заданий `OpiBuild`/`OpiDocs` из его цепочки и тестовых пайплайнов есть параметр `BRANCH` (по умолчанию `main`) и `ADDINS_BRANCH` (по умолчанию `addins`). Jenkins читает Jenkinsfile из `main`, затем пайплайн делает checkout `BRANCH` и пушит коммит тестовых данных в эту ветку от Полины (`gitpolina`). Пока этих параметров нет в конфигурации задания, Jenkins отбрасывает переданные значения и прогон остаётся на `main` и ветке `addins`. `UPLOAD_ARTIFACTS` у `BigFloppa` по умолчанию `true`; для проверки изменений передавать `false`. Пока в Jenkinsfile на `main` параметра нет, в `triggerBuild` его не передавать. То же с `SKIP_DB_UPDATE` у `BigFloppa`: пока определение из Jenkinsfile не попало на `main` и задание с ним не запускалось, параметр не передавать. То же с `REBUILD_ADDINS`: пока Jenkinsfile с этим флагом не на `main` и `BigFloppa` с ним не запускался, параметр не передавать. `OpiBuild/RebuildAddins` читает Jenkinsfile с `main`, до этого пуша его не стартовать.

Jenkinsfile лежат в `ci/pipelines` (`paths.jenkinsSrc` в `ci/config.json`). Почти каждый пайплайн сначала вызывает `src/addins/sync-addins.bat` (на Linux — `sync-addins.sh`): в прогон попадают уже собранные zip компонент.

Lua-скрипт из Jenkinsfile запускает функция `lua(scriptPath)` в начале файла. Второй именованный аргумент `args` дописывается после пути, `returnStatus: true` возвращает код вместо падения шага. На агенте Windows она вызывает `bat`, на Linux и macOS — `sh`. Задания из `service/templates/jenkins` получают ту же функцию при следующей генерации, и она уже в записанных Jenkinsfile. Lightweight checkout забирает только сам Jenkinsfile, поэтому функция лежит в файле, а не в отдельном groovy. `OpiMain` Rust не компилирует. Пока `release.bat` нужного add-in не собран, Jenkins этого исправления не увидит.

### Сборка и публикация — папка `OpiBuild`

| fullName | Jenkinsfile | Что делает |
|----------|-------------|------------|
| `OpiBuild/OpiMain` | `main.jenkinsfile` | `MainProcessingScript.os`: зеркала OInt/en, CLI, `OPItc_*`, документация, индексы. Коммит `Main build (Jenkins)` и push в ветку сборки от Никиты (`gitnikita`, `Альпака Никита`) |
| `OpiBuild/OpiCliCheck` | `cli_check.jenkinsfile` | `CLIOutputInspector.os` |
| `OpiBuild/OpiBaseUpdate` | `edt_build.jenkinsfile` | `IBUpdater.os` — обновление тестовых баз 1С |
| `OpiBuild/OpiRelease` | `release.jenkinsfile` | `ReleaseFactory.os`, архив каталога версии. Параметр `UPLOAD_ARTIFACTS`. Перед пакетами `ci/lua/wsl-warmup.lua` с `origin/main` запускает дистрибутивы `packaging.packageTypes`. При `HCS_E_CONNECTION_TIMEOUT` один раз выполняет `wsl --shutdown`, поднимает их снова и возвращает Docker: остановка WSL гасит `docker-desktop`. После этого скрипт проверяет опубликованный порт базы: контейнер информационных баз принимает запуск сессии, чужой сервер просит SCRAM. Если отвечает чужой, скрипт перезапускает контейнер `postgres-plain`. Тот же прогрев и `ci/lua/ensure-stand.lua` смотрят опубликованный порт шлюза ReportPortal: если он принимает TCP, но не отдаёт тело health, перезапускается контейнер `reportportal-gateway-1` |
| `OpiBuild/Publish` | `publish.jenkinsfile` | `ReleasePublisher.os` — публикация релиза |
| `OpiBuild/OpiOpmPush` | `opm_push.jenkinsfile` | `opm push` пакетов `oint` и `oint-cli` в stable |
| `OpiBuild/OpiSonar` | `sonar.jenkinsfile` | SonarQube |
| `OpiBuild/OpiSourceForge` | `sourceforge.jenkinsfile` | выгрузка на SourceForge |
| `OpiBuild/RebuildAddins` | `rebuild_addins.jenkinsfile` | Пересобирает отмеченные нативные компоненты через `release.bat` и публикует zip в `ADDINS_BRANCH`. Флажок на каждую компоненту, по умолчанию все включены. `BRANCH` — ветка кода. Агент `windows`. Сборка идёт из junction `C:\j\RebuildAddins`: Strawberry Perl не видит пути длиннее 260 символов, и vendored OpenSSL в `ssh` иначе падает на Configure |

### Документация — папка `OpiDocs`

`DocsDeployScript.os <контур> <язык>`:

| fullName | Jenkinsfile | Аргументы |
|----------|-------------|-----------|
| `OpiDocs/OpiDocsRu` | `docs_ru.jenkinsfile` | `release ru` |
| `OpiDocs/OpiDocsEn` | `docs_en.jenkinsfile` | `release en` |
| `OpiDocs/OpiDocsTestRu` | `docs_test_ru.jenkinsfile` | `test ru`. После сборки перезапускает MCP справочника на порту `docs.testMcpPort.ru` |
| `OpiDocs/OpiDocsTestEn` | `docs_test_en.jenkinsfile` | `test en`. То же для `docs.testMcpPort.en` |

### Оркестраторы (корень сервера)

| fullName | Jenkinsfile | Что делает |
|----------|-------------|------------|
| `BigFloppa` | `big_floppa.jenkinsfile` | По очереди: при `REBUILD_ADDINS` (по умолчанию false) сначала `OpiBuild/RebuildAddins`, затем синхронизация компонент, `OpiMain`, `OpiCliCheck` (не ждёт), `OpiBaseUpdate`, `OpiRelease`, затем тестовые доки ru/en. `UPLOAD_ARTIFACTS` прокидывается в релиз. `SKIP_DB_UPDATE` (по умолчанию false) пропускает `OpiBaseUpdate`. `REBUILD_ADDINS` передаёт в пересборку `BRANCH` и `ADDINS_BRANCH`; флажки компонент остаются включёнными |
| корневое WorkflowJob рядом с `BigFloppa` | `publish_all.jenkinsfile` | `CONFIRM_RUN=true`, иначе пайплайн сам прерывается. Дальше боевые доки ru/en, `OpiBuild/Publish`, `OpiOpmPush`, `OpiSourceForge`. Имя на сервере перед запуском снять точечным `getJob`: в списке корня оно не приходит |

### Тесты — папка `OPITest`

Полный прогон всех библиотек: `OPITest/OpiFullTest/<задание>`, jenkinsfile в `ci/pipelines/tests_full/`. Прогон одной библиотеки: `OPITest/OpiSplitTests/<Библиотека>/<задание>`, jenkinsfile в `ci/pipelines/tests_split/<Библиотека>/`. Имя папки библиотеки совпадает с ключом секции (`FTP`, `GRPC`, `Telegram`, …). Список папок: `getJobs` с `parentFullName=OPITest/OpiSplitTests`. Задания внутри папки библиотеки называются так же, как в полном прогоне. Пример: `OPITest/OpiSplitTests/FTP/OpiOsWinRu`. Если библиотека изменения известна, по умолчанию запускать её `OpiOsWinRu` (OneScript, RU), а не полный прогон. Полный `OPITest/OpiFullTest/OpiOsWinRu` — когда библиотека неизвестна или затронуто несколько.

Имена заданий создаёт `ci/os/internal/Classes/JenkinsTestsMethods.os`. Суффикс `Ru`/`En` — язык. У каждого задания boolean-параметр на библиотеку (`Core`, `FTP`, …); в split-пайплайне включены только библиотеки этой папки.

| Задание | Jenkinsfile | Где исполняется | Что гоняет |
|---------|-------------|-----------------|------------|
| `OpiOsWinRu` / `OpiOsWinEn` | `os_test_<lang>.jenkinsfile` | `windows` | `1testrunner` по `src/<lang>/OInt/tests` |
| `OpiOsDebRu` / `OpiOsDebEn` | `os_deb_test_<lang>.jenkinsfile` | `Deb-Agent` | OneScript, DEB |
| `OpiOsRpmRu` / `OpiOsRpmEn` | `os_rpm_test_<lang>.jenkinsfile` | `Rpm-Agent` | OneScript, RPM |
| `OpiCliWinRu` / `OpiCliWinEn` | `cli_test_<lang>.jenkinsfile` | `windows` | CLI |
| `OpiCliDebRu` / `OpiCliDebEn` | `cli_deb_test_<lang>.jenkinsfile` | `Deb-Agent` | CLI, DEB |
| `OpiCliRpmRu` / `OpiCliRpmEn` | `cli_rpm_test_<lang>.jenkinsfile` | `Rpm-Agent` | CLI, RPM |
| `Opi1cWinRu` / `Opi1cWinEn` | `1c_test_<lang>.jenkinsfile` | `windows` | 1С, серверная база, vrunner |
| `Opi1cfWinRu` / `Opi1cfWinEn` | `1cf_test_<lang>.jenkinsfile` | `windows` | 1С, файловая база |

Лог `1testrunner -run "./src/ru/OInt/tests/Modules/OPIt_FTP.os" "FT_РаботаСФайлами"` из workspace `OpiFullTest\OpiOsWinRu` — это задание `OPITest/OpiFullTest/OpiOsWinRu`. Тот же модуль из папки `OpiSplitTests\FTP` — `OPITest/OpiSplitTests/FTP/OpiOsWinRu`.

### Alpaca

Папка `Alpaca`, заголовок `Alpaca | Агентская разработка` (`|` в имени задания Jenkins запрещает). В ней `AlpacaWatch` (`ci/pipelines/alpaca_watch.jenkinsfile`) и `AlpacaAddins` (`ci/pipelines/alpaca_addins.jenkinsfile`). Watcher — общая точка входа: раз в пять минут смотрит агентов из `ci/alpaca/agents` и запускает нужное задание, не дожидаясь его. Пустой просмотр из истории Jenkins убирается. Цикл Виталия — `Alpaca/Vitaly/AlpacaWork` (`ci/pipelines/alpaca_work.jenkinsfile`), заголовок папки `Alpaca | Виталий`: ветка `alpaca/<номер>`, черновик PR, компоненты в `addins-alpaca-<номер>`, `BigFloppa` с `ADDINS_BRANCH` этой ветки, `UPLOAD_ARTIFACTS=false` и `SKIP_DB_UPDATE=true`. Цикл Руслана — `Alpaca/Ruslan/AlpacaReview` (`ci/pipelines/alpaca_review.jenkinsfile`), заголовок `Alpaca | Руслан`: ревью PR без коммита. Цикл Ксении — `Alpaca/Ksenia/AlpacaAnalyze` (`ci/pipelines/alpaca_analyze.jenkinsfile`), заголовок `Alpaca | Ксения`: техническое задание, пояснения и приёмка с заметками релиза. Релиз — `Alpaca/Ksenia/AlpacaRelease` (`ci/pipelines/alpaca_release.jenkinsfile`): кнопка с параметром `VERSION` открывает два черновика, в `main` и в `addins`, и идёт по `service/release-checklist.json`. Пустой запуск и расписание продолжают уже открытый релиз. Публикацию релиза это задание не запускает. Цикл Никиты — `Alpaca/Nikita/AlpacaPipelines` (`ci/pipelines/alpaca_pipelines.jenkinsfile`), заголовок `Alpaca | Никита`: только каталог `ci`, пуш в `main`. Его зовут из комментария, когда проблема в пайплайне или на тестовом стенде, и из статического сообщения задания, которое собрано без Cursor. `AlpacaAddins` раз в сутки удаляет ветку компонент, если `alpaca/<номер>` уже нет. Подробности: `.agents/knowledge/alpaca.md`.
