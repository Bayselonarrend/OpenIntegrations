-- Fixed, unauthenticated echo request. No caller-supplied target, headers or payload.
local here=debug.getinfo(1,"S").source:sub(2):gsub("\\","/"):match("^(.*)/")
local A=dofile(here.."/../../lib/alpaca.lua")
local url="https://bin.openintegrations.dev/get?param1=text&param2=10"
return {
    name="probe_http_echo",
    description="Полина, confirm. Проверяет схему URL и параметры ответа /get на стенде с Windows Runner. Только для внутренней задачи HTTP. Без аргументов.",
    inputSchema={type="object",properties={},additionalProperties=false},
    call=function(args)
        if next(args) then return nil,"Параметры не принимаются" end
        if A.read(A.out.."/triage.txt")~="team" then return nil,"Только внутренний разбор" end
        local allowed=false
        for i in ipairs(A.lines(A.read(A.out.."/report-refs.txt") or "")) do
            if i>4 then break end
            local report=A.read(A.out.."/report-"..i..".txt") or ""
            if report:find("_HTTP #%d+ failed [^\n]*HTTP_УстановитьПараметрыURL") then allowed=true;break end
        end
        if not allowed then return nil,"Нет соответствующего падения HTTP" end
        local file=A.out.."/sessions/"..A.session("ALPACA_RUN").."/echo.txt"
        local previous=A.read(file)
        if previous then return previous end
        local raw,exit=A.capture({"curl","-q","-s","--proto","=https","--max-time","12",
            "--max-filesize","65536","-w","|%{http_code}",url})
        local result="Проверка недоступна"
        if exit==0 then
            local body,status=raw:match("^(.*)|(%d%d%d)%s*$")
            local ok,obj=pcall(A.json.decode,body or "")
            if status then result="HTTP "..status end
            if status=="200" and ok and type(obj)=="table" then
                local same=type(obj.args)=="table" and obj.args.param1=="text" and obj.args.param2=="10"
                local scheme=obj.url==url and "совпадает" or obj.url=="https,"..url and "содержит повтор схемы https,https://" or "иной или отсутствует"
                result=result..", URL "..scheme..", параметры "..(same and "совпадают" or "не совпадают")
            end
        end
        A.atomic(file,result)
        return result
    end
}
