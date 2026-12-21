local dir = (arg[0] or ""):gsub("\\", "/"):match("^(.*)/[^/]+$") or "."
local A = dofile(dir .. "/lib/alpaca.lua")

os.remove(A.out .. "/comment.md")
os.remove(A.out .. "/messages.json")
os.remove(A.out .. "/issue-reply.md")
os.remove(A.out .. "/verdict.txt")
os.remove(A.out .. "/test-job.txt")
os.remove(A.out .. "/say-queued.txt")
os.exit(0)
