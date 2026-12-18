-- Before Linux packages in OpiRelease: each distro from packaging.packageTypes must start.
-- CreateInstance can return HCS_E_CONNECTION_TIMEOUT while the VM is stuck.
local os_lua = os.getenv("OPI_OS_LUA")
if os_lua == nil or os_lua == "" then
    os_lua = "./ci/lib/os.lua"
end
local O = dofile(os_lua)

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

if not O.windows then
    print("WSL warmup runs on Windows.")
    os.exit(0)
end

-- Other workloads share WSL. Retry only the failed probe, never stop the VM.
for _, name in ipairs(distros()) do
    local ok, text = start_distro(name)
    if not ok and timed_out(text) then
        print("WSL startup timed out for " .. name .. ". Retrying in 5 seconds.")
        O.sleep(5)
        ok = start_distro(name)
    end
    if not ok then
        O.die("WSL distro " .. name .. " did not start. Check WSL on the build host.")
    end
end

print("WSL distros are running.")
