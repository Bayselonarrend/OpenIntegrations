---
name: rebuild-addins
description: >-
  Пересобирает нативные компоненты OpenIntegrations через release.bat или
  build_all.bat и публикует бинарники через publish-addins.lua. Использовать,
  когда менялся Rust-код add-in, пользователь просит пересобрать компоненту,
  или Jenkins должен увидеть новые zip.
---

# Пересборка компонент

Каждая компонента собирается отдельно. Корневого Cargo workspace нет.

- Одна компонента: `src/addins/<name>/release.bat`
- Все сразу: `src/addins/build_all.bat` (пропускает `commons` и `special`)

`release.bat` кросс-компилирует бинарники и кладёт zip в `src/ru/OInt/addins`, `src/en/OInt/addins` и `Template.addin` в ru/en `CommonTemplates`. `Template.addin` в git не коммитится.

После сборки Jenkins увидит бинарники только когда они попадут в ветку компонент. Для main это `origin/addins`, её и обновляет `src/addins/publish-addins.lua` без аргумента. Аргумент или переменная `ADDINS_BRANCH` публикует в другую ветку: Alpaca использует `addins-alpaca-<номер>`.

## publish-addins затирает незакоммиченные правки

Так и есть. Скрипт:

1. Запоминает текущую ветку и уходит во временную orphan-ветку `addins-publish-tmp`.
2. Коммитит только zip и `Template.addin`.
3. Делает `git push --force` в выбранную ветку компонент (`addins`, если аргумент не передан).
4. Возвращается через `git checkout -f <сохранённая ветка>`.
5. Вызывает `sync-addins.bat` на Windows или `sync-addins.sh` на Linux для той же ветки: в worktree снова zip и `Template.addin` из неё.

`git checkout -f` отбрасывает незакоммиченные изменения отслеживаемых файлов. Уже сделанные коммиты и неотслеживаемые файлы остаются. Если текущая ветка совпадает с целевой веткой компонент, скрипт сразу выходит и ничего не публикует.

Запускать `publish-addins.lua` только когда `git status --porcelain` пустой. Если дерево грязное — не запускать, сказать, что локальная сборка уже лежит в zip, а публикация сотрёт незакоммиченные правки.

В задании Alpaca Cursor не вызывает ни `publish-addins.lua`, ни `release.bat`. Если в ветке менялся Rust, задание само запускает `release.bat` перед публикацией и кладёт свежий zip в ветку компонент. Чужие zip к этому моменту уже лежат в дереве: их подтянули в начале, и повторный sync перед публикацией затёр бы свежую сборку.
