# build_addin: обрыв до release.bat

MCP build_addin возвращает exit 1, ci/alpaca/out/release-<name>.log не создан, в release-<name>.cmd.log одна строка: The filename, directory name, or volume label syntax is incorrect.

Причина в ci/alpaca/lib/alpaca.lua, spawn_windows: каждый элемент argv берётся в кавычки, строка выходит `call "cmd" "/d" "/c" "<команда>"`. Cmd такую форму не принимает: `call "cmd" "/d" "/c" "cd"` падает так же, а `call cmd /d /c "<команда>"` выполняется. До release.bat дело не доходит, кода компоненты в ошибке нет. Чинить Никите.

Задание собирает компоненту через rebuild-changed.lua: там A.exec("pushd ... && call release.bat"), этот путь рабочий, публикация не блокируется.

Проверить компоненту без release.bat можно отдельной программой в gitignored каталоге: cargo-крейт с path-зависимостью на common-tcp и на подготовленный target/suppaftp-<версия>, #[path] на ftps_session.rs. Так проверен повтор сессии на TLS 1.2 и TLS 1.3, пока build_addin не работал.
