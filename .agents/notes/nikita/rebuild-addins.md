# Пересборка компонент

Задание `OpiBuild/RebuildAddins`, Jenkinsfile `ci/pipelines/rebuild_addins.jenkinsfile`. Флажок на каждую компоненту с `release.bat`, по умолчанию включены. `BRANCH` — ветка кода, `ADDINS_BRANCH` — куда публиковать zip: `addins` или `addins-alpaca-<номер>`.

Сначала подтягиваются уже опубликованные zip, затем собираются только отмеченные, затем `publish-addins.lua` публикует весь набор. Частичная пересборка не стирает остальные компоненты.

`BigFloppa` запускает это задание только при `REBUILD_ADDINS`. Флаг выключен по умолчанию и передаёт свои `BRANCH` и `ADDINS_BRANCH`. Флажки при таком запуске остаются включёнными.

Сборка идёт через junction `C:\j\RebuildAddins` на каталог задания. У Strawberry Perl нет long-path aware, поэтому путь длиннее 260 символов для него не существует. Vendored OpenSSL в `ssh` как раз такой: Configure пишет, что исходники cipher отсутствуют, хотя файлы на диске есть. Короткий корень нужен и `release.bat`, и cargo, и Docker: `build.bat` сам ставит `CARGO_TARGET_DIR` в `%CD%\target` и считает корень репозитория от своего каталога. Тот же приём в `ci/alpaca/rebuild-changed.lua`, junction `C:\j\alpaca-addins`.

Публикация идёт в ветку `addins` из GitLab job `RebuildAddins`. Полная пересборка с нуля длиннее часа, поэтому у задания предел 4 часа. Каталог `$CI_BUILDS_DIR/opi-addins-build` сохраняется между прогонами, `git clean` не трогает ignored `target/`, и cargo пересобирает только изменившиеся crate. Docker-том `opi-cargo-registry` хранит скачанные crate. Если `release.bat` падает, задание один раз ждёт и повторяет сборку: свежий DLL иногда ещё нельзя прочитать, `copy` пишет `Access is denied`.

x64 `opi_wsclient.dll` антивирус агента после линковки делает нечитаемым и затем удаляет, `copy` пишет `Access is denied`. i686 того же модуля при этом копируется. Исключение каталога сборки через `avp.com` без пароля продукта не ставится. Исключение уже добавлено: частичная пересборка `ws_client`, `ws_server` и `zeromq` упаковала DLL и опубликовала zip. Без исключения падение `ws_client` не пускает `ws_server` и `zeromq` в том же прогоне.
