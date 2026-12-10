-- Before Linux packages in OpiRelease: each distro from packaging.packageTypes must start.
-- CreateInstance can return HCS_E_CONNECTION_TIMEOUT while the VM is stuck.
-- One shutdown clears it. Shutdown also stops docker-desktop, so the stand is brought back.
local os_lua = os.getenv("OPI_OS_LUA")
if os_lua == nil or os_lua == "" then
    os_lua = "./ci/lib/os.lua"
end
local O = dofile(os_lua)

local ports = { 21, 389, 1433, 2121, 2222, 3306, 5432, 8123, 9000, 9001, 18080, 19090, 25575, 27017 }

local function plain(text)
    return tostring(text or ""):gsub("%z", "")
end

local function distros()
    local text = O.read("./ci/config_global.json")
    if not text then
        O.die("ci/config_global.json is missing")
    end
    local found, seen = {}, {}
    for block in text:gmatch('"wslDistro"%s*:%s*%b{}') do
        local name = block:match('"value"%s*:%s*"([^"]+)"')
        if name and name ~= "" and not seen[name] then
            seen[name] = true
            found[#found + 1] = name
        end
    end
    if #found == 0 then
        O.die("No wslDistro in ci/config_global.json")
    end
    return found
end

local function start_distro(name)
    if not tostring(name):match("^[%w._%-]+$") then
        O.die("Unexpected WSL distro name")
    end
    print("Starting WSL distro " .. name)
    io.stdout:flush()
    -- wsl.exe keeps the quotes around a distro name and then does not find it.
    local text, code = O.capture_line("wsl.exe -d " .. name .. " -e true")
    text = plain(text)
    if text ~= "" then
        io.stdout:write(text)
        if not text:match("\n$") then
            io.stdout:write("\n")
        end
        io.stdout:flush()
    end
    return code == 0, text
end

local function timed_out(text)
    return text:find("HCS_E_CONNECTION_TIMEOUT", 1, true) ~= nil
        or text:find("virtual machine or container", 1, true) ~= nil
end

local function closed_ports()
    local list = table.concat(ports, ",")
    local script = O.temp("wsl-ports"):gsub("%.txt$", ".ps1")
    O.write(script, table.concat({
        "$ports = @(" .. list .. ")",
        "$closed = @()",
        "foreach ($p in $ports) {",
        "  $client = New-Object System.Net.Sockets.TcpClient",
        "  $open = $false",
        "  try {",
        "    $wait = $client.BeginConnect('127.0.0.1', $p, $null, $null)",
        "    $open = $wait.AsyncWaitHandle.WaitOne(800, $false) -and $client.Connected",
        "  } catch { $open = $false }",
        "  $client.Close()",
        "  if (-not $open) { $closed += [string]$p }",
        "}",
        "Write-Output ('PORTS:' + ($closed -join ','))",
        "",
    }, "\r\n"))
    local text, code = O.capture_line("powershell -NoProfile -ExecutionPolicy Bypass -File " .. O.quote(script))
    os.remove(script)
    if code ~= 0 then
        O.die("Could not probe stand ports")
    end
    local line = text:match("PORTS:[%d,]*") or ""
    local found = {}
    for port in line:gmatch("%d+") do
        found[#found + 1] = tonumber(port)
    end
    return found
end

local function docker_exe()
    local roots = { O.env("ProgramFiles"), O.env("ProgramW6432") }
    for _, root in ipairs(roots) do
        if root ~= "" then
            local path = root .. "\\Docker\\Docker\\Docker Desktop.exe"
            if O.isfile(path) then return path end
        end
    end
    return nil
end

local function restart_docker()
    local exe = docker_exe()
    if not exe then
        O.die("Docker Desktop is not installed")
    end
    print("Stand ports are closed. Restarting Docker.")
    io.stdout:flush()
    local script = O.temp("wsl-docker"):gsub("%.txt$", ".ps1")
    O.write(script, table.concat({
        "$names = @('Docker Desktop', 'com.docker.backend', 'com.docker.build', 'docker-sandbox')",
        "Get-Process -Name $names -ErrorAction SilentlyContinue | Stop-Process -Force",
        "Start-Sleep -Seconds 5",
        "Start-Process -FilePath '" .. exe:gsub("'", "''") .. "'",
        "",
    }, "\r\n"))
    local _, code = O.capture_line("powershell -NoProfile -ExecutionPolicy Bypass -File " .. O.quote(script))
    os.remove(script)
    if code ~= 0 then
        O.die("Could not restart Docker")
    end
end

local function wait_stand(seconds)
    local deadline = os.time() + seconds
    local closed = closed_ports()
    while #closed >= 4 do
        if os.time() >= deadline then
            return false, closed
        end
        O.sleep(5)
        closed = closed_ports()
    end
    return true, closed
end

local function postgres_handshake()
    local script = O.temp("pg-hs"):gsub("%.txt$", ".ps1")
    O.write(script, table.concat({
        "$ErrorActionPreference = 'Stop'",
        "function Probe([System.Net.IPAddress]$addr) {",
        "  $client = New-Object System.Net.Sockets.TcpClient($addr.AddressFamily)",
        "  try {",
        "    $wait = $client.BeginConnect($addr, 5432, $null, $null)",
        "    if (-not $wait.AsyncWaitHandle.WaitOne(3000, $false)) { return 'timeout' }",
        "    $client.EndConnect($wait)",
        "    $stream = $client.GetStream()",
        "    $stream.ReadTimeout = 3000",
        "    $payload = [Text.Encoding]::ASCII.GetBytes(\"user`0postgres`0database`0postgres`0`0\")",
        "    $ver = [BitConverter]::GetBytes([int]196608)",
        "    [array]::Reverse($ver)",
        "    $len = [BitConverter]::GetBytes([int](8 + $payload.Length))",
        "    [array]::Reverse($len)",
        "    $stream.Write($len, 0, 4)",
        "    $stream.Write($ver, 0, 4)",
        "    $stream.Write($payload, 0, $payload.Length)",
        "    $stream.Flush()",
        "    $got = New-Object byte[] 80",
        "    $n = $stream.Read($got, 0, $got.Length)",
        "    $text = [Text.Encoding]::ASCII.GetString($got, 0, [Math]::Max(0, $n))",
        "    if ($text -like '*SCRAM*') { return 'scram' }",
        "    if ($text -like '*application_name*') { return 'ok' }",
        "    return 'other'",
        "  } catch { return 'fail' } finally { $client.Close() }",
        "}",
        "$v4 = Probe ([System.Net.IPAddress]::Parse('127.0.0.1'))",
        "$v6 = Probe ([System.Net.IPAddress]::IPv6Loopback)",
        "if ($v4 -eq 'ok' -and $v6 -eq 'ok') { Write-Output 'PGHS:ok' }",
        "elseif ($v4 -eq 'scram' -or $v6 -eq 'scram') { Write-Output 'PGHS:scram' }",
        "else { Write-Output ('PGHS:fail ' + $v4 + ' ' + $v6) }",
        "",
    }, "\r\n"))
    local text, code = O.capture_line("powershell -NoProfile -ExecutionPolicy Bypass -File " .. O.quote(script))
    os.remove(script)
    if code ~= 0 then
        return false, "fail"
    end
    local line = plain(text):match("PGHS:%S+") or "PGHS:fail"
    return line == "PGHS:ok", line
end

local function repair_database_port()
    -- 1C opens localhost, which tries IPv6 first. After Docker is recreated, that
    -- published port can be answered by another Postgres. The infobase container
    -- accepts the startup and reports application_name; the wrong one asks for SCRAM.
    local ok = postgres_handshake()
    if ok then
        print("Database port is served by the infobase container.")
        io.stdout:flush()
        return
    end
    print("Database port is served by the wrong server. Restarting the infobase container.")
    io.stdout:flush()
    local _, code = O.capture({ "docker", "restart", "postgres-plain" })
    if code ~= 0 then
        O.die("Could not restart the infobase container")
    end
    local attempt = 1
    while attempt <= 6 do
        O.sleep(5)
        ok = postgres_handshake()
        if ok then
            print("Database port is served by the infobase container.")
            io.stdout:flush()
            return
        end
        attempt = attempt + 1
    end
    O.die("Database port is still served by the wrong server")
end

local function restore_stand()
    local ready, closed = wait_stand(60)
    if not ready then
        restart_docker()
        ready, closed = wait_stand(180)
    end
    if not ready then
        O.die("Stand is still not accepting connections. Closed ports: " .. table.concat(closed, ", "))
    end
    if #closed == 0 then
        print("Stand ports are open.")
    else
        print("Stand is accepting connections. Closed ports: " .. table.concat(closed, ", "))
    end
    io.stdout:flush()
end

if not O.windows then
    print("WSL warmup runs on Windows.")
    os.exit(0)
end

local names = distros()
local failed_name, failed_text
for i = 1, #names do
    local ok, text = start_distro(names[i])
    if not ok then
        failed_name = names[i]
        failed_text = text
        break
    end
end

if not failed_name then
    repair_database_port()
    O.repair_reportportal_gateway()
    print("WSL distros are running.")
    os.exit(0)
end

if not timed_out(failed_text) then
    O.die("WSL distro " .. failed_name .. " did not start")
end

print("WSL instance did not start. Shutting down and retrying.")
io.stdout:flush()
local _, shutdown_code = O.capture_line("wsl.exe --shutdown")
if shutdown_code ~= 0 then
    O.die("wsl --shutdown failed")
end
O.sleep(5)

for i = 1, #names do
    local ok = start_distro(names[i])
    if not ok then
        print("WSL distro " .. names[i] .. " did not start after shutdown")
        io.stdout:flush()
        restore_stand()
        os.exit(1)
    end
end

restore_stand()
repair_database_port()
O.repair_reportportal_gateway()
print("WSL distros are running.")
