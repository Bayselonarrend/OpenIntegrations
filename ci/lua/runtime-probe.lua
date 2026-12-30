local O = dofile("ci/lib/os.lua")
assert(not O.windows and O.run({"test", "!", "-e", "/var/run/docker.sock"}) == 0)
for _, tool in ipairs({"ibcmd", "oscript", "cargo"}) do
    assert(O.run({tool, tool == "oscript" and "-version" or "--version"}) == 0, tool)
end

local id = assert(O.env("CI_JOB_ID"):match("^%d+$"))
local function ftp(path, upload)
    local args = {"curl", "-fsS", "--max-time", "10", "--retry", "3",
        "--retry-connrefused", "-u", "probe:fixture", "ftp://ftp/" .. path}
    if upload then
        table.insert(args, "-T")
        table.insert(args, upload)
    end
    local output, code = O.capture(args)
    assert(code == 0, output)
    return O.trim(output)
end

assert(ftp("Dir1/Dir3/Git-2.50.0-64-bit.exe") == "OPI listing fixture")
local marker = O.temp("marker")
local file = assert(io.open(marker, "w"))
file:write(id)
file:close()
ftp("job.txt", marker)
os.remove(marker)
O.sleep(3)
assert(ftp("job.txt") == id, "FTP marker overwritten by another job")
print("OpiLinux FTP probe passed for job " .. id)
