# Пересборка компонент

Задание `OpiBuild/RebuildAddins`, Jenkinsfile `ci/pipelines/rebuild_addins.jenkinsfile`. Флажок на каждую компоненту с `release.bat`, по умолчанию включены. `BRANCH` — ветка кода, `ADDINS_BRANCH` — куда публиковать zip: `addins` или `addins-alpaca-<номер>`.

Сначала подтягиваются уже опубликованные zip, затем собираются только отмеченные, затем `publish-addins.lua` публикует весь набор. Частичная пересборка не стирает остальные компоненты.

`BigFloppa` запускает это задание только при `REBUILD_ADDINS`. Флаг выключен по умолчанию и передаёт свои `BRANCH` и `ADDINS_BRANCH`. Флажки при таком запуске остаются включёнными.

Сборка идёт через junction `C:\j\RebuildAddins` на каталог задания. У Strawberry Perl нет long-path aware, поэтому путь длиннее 260 символов для него не существует. Vendored OpenSSL в `ssh` как раз такой: Configure пишет, что исходники cipher отсутствуют, хотя файлы на диске есть. Короткий корень нужен и `release.bat`, и cargo, и Docker: `build.bat` сам ставит `CARGO_TARGET_DIR` в `%CD%\target` и считает корень репозитория от своего каталога. Тот же приём в `ci/alpaca/rebuild-changed.lua`, junction `C:\j\alpaca-addins`.

Публикация идёт credential `gitalpaca`. Полная пересборка долгая: в Jenkinsfile предел 12 часов. Если `release.bat` падает, задание один раз ждёт и повторяет сборку: свежий DLL иногда ещё нельзя прочитать, `copy` пишет `Access is denied`.

x64 `opi_wsclient.dll` антивирус агента после линковки делает нечитаемым и затем удаляет. i686 того же модуля копируется. Исключение каталога сборки через `avp.com` (EXPORT, STOP File_Monitoring) без пароля продукта не ставится. Пока исключения нет, `ws_client` не упаковывается, `ws_server` и `zeromq` в том же прогоне не стартуют.
