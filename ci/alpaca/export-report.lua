-- Runs only on the trusted Jenkins controller, with the job's own main checkout.
local A = dofile("ci/alpaca/lib/alpaca.lua")
local reports = dofile(A.lib .. "/reports.lua")(A)
local job, number = A.env("REPORT_JOB"), A.env("REPORT_NUMBER")
assert(reports.valid(job,number), "Unsupported report")
local home = assert(A.jenkins_home(), "Jenkins home unavailable")
local path = home .. "/jobs/" .. job:gsub("/", "/jobs/") .. "/builds/" .. number .. "/log"
local f = io.open(path, "rb")
local summary = "Numbered console log unavailable"
if f then
    summary = reports.summary(f:lines())
    f:close()
end
A.mkdirs(A.out)
A.write(A.out .. "/report.txt", job .. "#" .. number .. "\n" .. summary)
