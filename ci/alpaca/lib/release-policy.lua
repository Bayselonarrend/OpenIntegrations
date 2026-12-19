return function(A)
    local P = {}

    function P.command(state, step, action)
        return "@" .. state.replyTo .. " /release " .. action .. " " .. state.version .. " " .. step.id
            .. (state.phase=="approval" and " "..assert(state.approvalPipeline) or "")
    end

    local function timestamp(value)
        return (tostring(value or ""):gsub("(%d%d:%d%d:%d%d)Z$","%1.000Z"))
    end

    function P.reply(state, step, comments)
        local latest, result
        for _, item in ipairs(comments) do
            local at = timestamp(item.createdAt)
            if type(item.author) == "table" and item.author.login == state.waitFor
                and at > timestamp(state.askedAt) and (not latest or at > latest) then
                local body = A.trim(item.body)
                local action = state.phase == "blocked" and "retry" or "approve"
                if body == P.command(state, step, "stop") then
                    latest, result = at, "stop"
                elseif body == P.command(state, step, action) then
                    latest, result = at, true
                elseif body:find("@" .. state.replyTo, 1, true) then
                    latest, result = at, false
                end
            end
        end
        return result or false
    end

    -- Compare trees, not commit IDs. Test jobs commit results, and OpiMain
    -- regenerates docs and mirrors between the test run and the release.
    function P.verify(state, head)
        local tested = tostring(state.testedSha or "")
        if #tested ~= 40 or not tested:match("^%x+$") then A.die("Missing tested revision") end
        if A.run({ "git", "cat-file", "-e", tested .. "^{commit}" }) ~= 0 then
            if A.run({ "git", "fetch", "--depth=1", "origin", tested }) ~= 0 then
                A.die("Cannot fetch tested revision")
            end
        end
        local args = { "git", "diff", "--quiet", tested, head, "--", "." }
        for _, path in ipairs({
            "data.sqlite.gpg", "docs", "README.md", "README_ENG.md", "service/releases.json",
            "src/en", "src/ru/OInt", "src/ru/cli/data/Classes/index/*.json",
            "ci/installer_set/share/oint/.versionhash", "service/last_build_hash.txt",
            "src/ru/BSL/OpenIntegrations/src/CommonModules/OPI_BuildHash/Module.bsl",
        }) do args[#args + 1] = ":(exclude)" .. path end
        -- lib.json is hand-maintained even though the other index files are generated.
        if A.run(args) ~= 0 or A.run({ "git", "diff", "--quiet", tested, head, "--",
            "src/ru/cli/data/Classes/index/lib.json" }) ~= 0 then
            A.die("Release inputs differ from tested revision " .. tested .. ". Run the full tests again.")
        end
    end

    return P
end
