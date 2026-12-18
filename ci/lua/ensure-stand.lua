-- Before Windows OneScript tests: wait for the shared Docker port proxy without restarting Docker.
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

if not O.windows then
    print("Stand check runs on Windows.")
    os.exit(0)
end

local function proxy_down(closed)
    return #closed >= 4
end

local closed = closed_ports()
local function finish(closed_now)
    if #closed_now == 0 then
        print("Stand ports are open.")
    else
        print("Stand is accepting connections. Closed ports: " .. table.concat(closed_now, ", "))
    end
    io.stdout:flush()
    os.exit(0)
end

if not proxy_down(closed) then
    finish(closed)
end

print("Closed ports: " .. table.concat(closed, ", "))
print("Waiting up to 180 seconds for the stand to recover.")
io.stdout:flush()
local deadline = os.time() + 180
repeat
    O.sleep(5)
    closed = closed_ports()
    if not proxy_down(closed) then
        finish(closed)
    end
until os.time() >= deadline

O.die("Check Docker Desktop on the build host. Closed ports: " .. table.concat(closed, ", "))
