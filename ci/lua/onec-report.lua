-- Convert dumpjson to bounded identifiers. Never copy payloads, stack text or credentials to CI.
local json=dofile("ci/lib/json.lua")
return function(raw,methods,lib)
    local rows,allowed,seen={},{},{}
    for _,method in ipairs(methods) do allowed[method]=true end
    if not raw then return rows end
    local valid,modules=pcall(json.decode,(raw:gsub("^\239\187\191","")))
    if not valid or type(modules)~="table" then return rows end
    for _,module in ipairs(modules) do
        for _,suite in ipairs(module["НаборыТестов"] or {}) do
            for _,test in ipairs(suite["Тесты"] or {}) do
                local method=test["Метод"]
                if allowed[method] then
                    seen[method]=true
                    local mode=test["Режим"]=="Сервер" and "server" or "client"
                    local err=(test["Ошибки"] or {})[1]
                    local reason="YAxUnit failure"
                    if err then
                        local component=(err["Сообщение"] or ""):match("Stale native component (OPI_[%w_]+)")
                        if component then reason="Stale native component "..component end
                        local line=tostring(err["Стек"]):match("OPIt_"..lib.."%.Модуль%((%d+)")
                        if line then reason=reason.." line "..line end
                    end
                    rows[#rows+1]={name=mode.."."..method,ok=test["Статус"]=="Успешно" and not err,reason=reason}
                end
            end
        end
    end
    for _,name in ipairs(methods) do
        if not seen[name] then rows[#rows+1]={name=name,ok=false,reason="Missing YAxUnit case"} end
    end
    return rows
end
