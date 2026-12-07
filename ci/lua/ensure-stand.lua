-- Before Windows OneScript tests: if the Docker port proxy is down, bring it back.
-- A full parallel run can exhaust Windows resources and leave published ports closed.
local O = dofile("./ci/lib/os.lua")

local ports = { 21, 389, 1433, 2121, 2222, 3306, 5432, 8123, 9000, 9001, 18080, 19090, 25575, 27017 }

local function closed_ports()
    local list = table.concat(ports, ",")
    local script = O.temp("stand-ports"):gsub("%.txt$", ".ps1")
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
    local script = O.temp("stand-restart"):gsub("%.txt$", ".ps1")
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

local function engine_ready()
    local _, code = O.capture({ "docker", "info" })
    return code == 0
end

if not O.windows then
    print("Stand check runs on Windows.")
    os.exit(0)
end

local function proxy_down(closed)
    return #closed >= 4
end

local closed = closed_ports()
if not proxy_down(closed) then
    if #closed == 0 then
        print("Stand ports are open.")
    else
        print("Stand is accepting connections. Closed ports: " .. table.concat(closed, ", "))
    end
    os.exit(0)
end

print("Closed ports: " .. table.concat(closed, ", "))
restart_docker()

local deadline = os.time() + 180
repeat
    O.sleep(5)
    if engine_ready() then
        closed = closed_ports()
        if not proxy_down(closed) then
            if #closed == 0 then
                print("Stand ports are open.")
            else
                print("Stand is accepting connections. Closed ports: " .. table.concat(closed, ", "))
            end
            os.exit(0)
        end
    end
until os.time() >= deadline

O.die("Stand is still not accepting connections. Closed ports: " .. table.concat(closed, ", "))
