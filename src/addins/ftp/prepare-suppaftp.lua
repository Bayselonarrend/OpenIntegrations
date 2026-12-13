-- Готовит suppaftp для сборки FTP: берёт исходники crates.io и заменяет только
-- изменённые файлы из suppaftp-patch. Каталог target/suppaftp-<версия> лежит в
-- [patch.crates-io], поэтому он должен существовать до запуска cargo.
-- Вызывается из release.bat до ../build.bat. Один скрипт для Windows и Linux.

local VERSION = "8.0.2"
local URL = "https://static.crates.io/crates/suppaftp/suppaftp-" .. VERSION .. ".crate"

local windows = package.config:sub(1, 1) == "\\"
local sep = windows and "\\" or "/"

local function quote(s)
  return '"' .. tostring(s) .. '"'
end

local function native(path)
  return (path:gsub("/", sep))
end

local function run(cmd)
  return os.execute(cmd) == 0
end

local function capture(cmd)
  local p = io.popen(cmd, "r")
  if not p then return "" end
  local text = p:read("*a") or ""
  p:close()
  return text
end

local function isfile(path)
  local f = io.open(native(path), "rb")
  if not f then return false end
  f:close()
  return true
end

local function mkdirs(path)
  if windows then
    return run("mkdir " .. quote(native(path)) .. " >nul 2>&1")
  end
  return run("mkdir -p " .. quote(native(path)))
end

local function rmtree(path)
  if windows then
    return run("rmdir /s /q " .. quote(native(path)) .. " >nul 2>&1")
  end
  return run("rm -rf " .. quote(native(path)))
end

local function copyfile(from, to)
  if windows then
    return run("copy /y " .. quote(native(from)) .. " " .. quote(native(to)) .. " >nul")
  end
  return run("cp -f " .. quote(native(from)) .. " " .. quote(native(to)))
end

local function entries(path)
  local cmd
  if windows then
    cmd = "dir /b " .. quote(native(path)) .. " 2>nul"
  else
    cmd = "ls -1 " .. quote(native(path)) .. " 2>/dev/null"
  end
  local out = {}
  for line in capture(cmd):gmatch("[^\r\n]+") do
    if line ~= "" then out[#out + 1] = line end
  end
  return out
end

-- Пути файлов внутри каталога, относительно него, всегда через "/".
local function files(path)
  local cmd
  if windows then
    cmd = "dir /b /s /a-d " .. quote(native(path)) .. " 2>nul"
  else
    cmd = "find " .. quote(native(path)) .. " -type f 2>/dev/null"
  end
  local out = {}
  local prefix = path .. "/"
  for line in capture(cmd):gmatch("[^\r\n]+") do
    local norm = line:gsub("\\", "/")
    if norm:sub(1, #prefix) == prefix then
      out[#out + 1] = norm:sub(#prefix + 1)
    end
  end
  return out
end

local function copytree(from, to)
  for _, rel in ipairs(files(from)) do
    local target = to .. "/" .. rel
    local dir = target:match("^(.*)/[^/]+$")
    if dir then mkdirs(dir) end
    if not copyfile(from .. "/" .. rel, target) then
      return nil, "не скопирован " .. rel
    end
  end
  return true
end

local function script_dir()
  local src = debug.getinfo(1, "S").source
  if src:sub(1, 1) == "@" then src = src:sub(2) end
  src = src:gsub("\\", "/")
  local dir = src:match("^(.*)/[^/]+$") or "."
  if dir == "" then dir = "." end
  local absolute = dir:match("^%a:/") or dir:sub(1, 1) == "/"
  if absolute then return dir end
  local cwd = (capture(windows and "cd" or "pwd"):match("([^\r\n]+)") or "."):gsub("\\", "/")
  if dir == "." then return cwd end
  return cwd .. "/" .. dir
end

local function cargo_home()
  local home = os.getenv("CARGO_HOME")
  if home and home ~= "" then return (home:gsub("\\", "/")) end
  home = os.getenv("HOME") or os.getenv("USERPROFILE")
  if not home or home == "" then return nil end
  return (home:gsub("\\", "/")) .. "/.cargo"
end

local function registry_path(cargo, kind, name)
  if not cargo then return nil end
  local base = cargo .. "/registry/" .. kind
  for _, index in ipairs(entries(base)) do
    local path = base .. "/" .. index .. "/" .. name
    if isfile(path .. "/Cargo.toml") or isfile(path) then
      return path
    end
  end
  return nil
end

local function fetch_crate(target)
  local cargo = cargo_home()
  local name = "suppaftp-" .. VERSION

  local unpacked = registry_path(cargo, "src", name)
  if unpacked then
    print("suppaftp " .. VERSION .. ": кэш cargo registry/src")
    return copytree(unpacked, target)
  end

  local packed = registry_path(cargo, "cache", name .. ".crate")
  if packed then
    print("suppaftp " .. VERSION .. ": кэш cargo registry/cache")
    if not copyfile(packed, target .. ".crate") then
      return nil, "не скопирован .crate из кэша cargo"
    end
  else
    print("suppaftp " .. VERSION .. ": загрузка " .. URL)
    if not run("curl -fsSL --retry 3 -o " .. quote(native(target .. ".crate")) .. " " .. quote(URL)) then
      return nil, "не скачан " .. URL
    end
  end

  local extract = "tar -xzf " .. quote(native(target .. ".crate"))
    .. " -C " .. quote(native(target)) .. " --strip-components=1"
  if not run(extract) then
    return nil, "не распакован suppaftp-" .. VERSION .. ".crate"
  end
  os.remove(native(target .. ".crate"))
  return true
end

local function main()
  local here = script_dir()
  local patch = here .. "/suppaftp-patch"
  local changed = files(patch)
  if #changed == 0 then return nil, "suppaftp-patch пуст" end

  local target = here .. "/target/suppaftp-" .. VERSION
  mkdirs(here .. "/target")

  if not isfile(target .. "/Cargo.toml") then
    rmtree(target)
    mkdirs(target)
    local ok, err = fetch_crate(target)
    if not ok then return nil, err end
  end

  local manifest = io.open(native(target .. "/Cargo.toml"), "rb")
  if not manifest then return nil, "нет Cargo.toml у suppaftp" end
  local text = manifest:read("*a") or ""
  manifest:close()
  if not text:find('name%s*=%s*"suppaftp"') or not text:find('version%s*=%s*"' .. VERSION .. '"') then
    return nil, "в target/suppaftp-" .. VERSION .. " не suppaftp " .. VERSION
  end

  for _, rel in ipairs(changed) do
    local to = target .. "/" .. rel
    local dir = to:match("^(.*)/[^/]+$")
    if dir then mkdirs(dir) end
    if not copyfile(patch .. "/" .. rel, to) then
      return nil, "не наложен " .. rel
    end
  end

  print("suppaftp " .. VERSION .. ": заменено файлов " .. #changed .. " -> target/suppaftp-" .. VERSION)
  return true
end

local ok, err = main()
if not ok then
  io.stderr:write("prepare-suppaftp: " .. tostring(err) .. "\n")
  os.exit(1)
end
