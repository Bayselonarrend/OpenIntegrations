-- Before Linux packages in OpiRelease: packaging images must exist and start.
local os_lua = os.getenv("OPI_OS_LUA")
if os_lua == nil or os_lua == "" then
    os_lua = "./ci/lib/os.lua"
end
local O = dofile(os_lua)

local dist_for = {
    ["opi-pack-deb"] = "deb",
    ["opi-pack-rpm"] = "rpm",
}

local function plain(text)
    return tostring(text or ""):gsub("%z", "")
end

local function images()
    local text = O.read("./ci/config_global.json")
    if not text then
        O.die("ci/config_global.json is missing")
    end
    local found, seen = {}, {}
    for block in text:gmatch('"dockerImage"%s*:%s*%b{}') do
        local name = block:match('"value"%s*:%s*"([^"]+)"')
        if name and name ~= "" and not seen[name] then
            seen[name] = true
            found[#found + 1] = name
        end
    end
    if #found == 0 then
        O.die("No dockerImage in ci/config_global.json")
    end
    return found
end

local function image_exists(name)
    local text, code = O.capture({"docker", "image", "inspect", name})
    return code == 0, plain(text)
end

local function build_image(name)
    local dist = dist_for[name]
    if not dist then
        O.die("Unexpected packaging image " .. name)
    end
    print("Building packaging image " .. name)
    io.stdout:flush()
    local code = O.run({"docker", "build", "--build-arg", "DIST=" .. dist, "-t", name, "ci/docker/packaging"})
    if code ~= 0 then
        O.die("Cannot build packaging image " .. name)
    end
end

local function start_image(name)
    if not tostring(name):match("^[%w._%-]+$") then
        O.die("Unexpected packaging image name")
    end
    print("Starting packaging image " .. name)
    io.stdout:flush()
    local text, code = O.capture({"docker", "run", "--rm", name, "true"})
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

if not O.windows then
    print("Docker packaging warmup runs on Windows.")
    os.exit(0)
end

local docker_text, docker_code = O.capture({"docker", "version", "--format", "{{.Server.Version}}"})
if docker_code ~= 0 then
    O.die("Docker is not available on the build host.\n" .. plain(docker_text))
end

for _, name in ipairs(images()) do
    if not dist_for[name] then
        O.die("Unexpected packaging image " .. name)
    end
    local exists = image_exists(name)
    if not exists then
        build_image(name)
    end
    local ok, text = start_image(name)
    if not ok then
        print("Packaging image " .. name .. " did not start. Retrying in 5 seconds.")
        O.sleep(5)
        ok, text = start_image(name)
    end
    if not ok then
        O.die("Packaging image " .. name .. " did not start. Check Docker on the build host.\n" .. tostring(text or ""))
    end
end

print("Packaging images are running.")
