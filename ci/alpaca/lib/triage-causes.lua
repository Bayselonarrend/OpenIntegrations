-- Traces are untrusted and can contain secrets. Only fixed labels leave this module.
local causes={
    EdgeHTTPS={title="HTTPS стенда",detail="Отказ соединения с HTTPS-входом стенда на порту 443.",stand=true},
    LinuxLoopback={title="Локальные сервисы Linux CI",detail="Из тестового контейнера недоступны локальные сервисы. Проверь адреса loopback и маршрутизацию к хосту.",stand=true},
    GoogleServiceJSON={title="Google Service Account",detail="Авторизация сервисного аккаунта получила невалидный JSON. Проверь загрузку файла стенда, HTTPS и HTTP-статус без публикации содержимого. Не делай вывод о refresh_token по обмену одноразового кода.",stand=true},
    GoogleOAuth={title="Google OAuth",detail="Google вернул invalid_grant при обновлении токена. Проверь, общие ли учётные данные. Если требуется согласие владельца, запроси его без передачи секретов."},
    OneCFile={title="Файловая 1С",detail="Массовые падения без детализации методов. Общая причина не установлена. Проверь связь с другими средами до передачи."},
    OneCServer={title="Серверная 1С",detail="Массовые падения без детализации методов. Общая причина не установлена. Проверь связь с другими средами до передачи."}
}
local google={GoogleSheets=true,GoogleDrive=true,GoogleWorkspace=true,GoogleCalendar=true}
local localPort={LDAP=389,RCON=25575,MySQL=3306,PostgreSQL=5432}
local function classify(G,lib,j)
    local suite=j.name:match("^([%w_]+)_[a-z][a-z]_[%w_]+$")
    if not suite then return end
    if suite=="1cf" then return "OneCFile" end
    if suite=="1c" then return "OneCServer" end
    local ok,text=pcall(G.api,"/jobs/"..j.id.."/trace","GET",nil,true,true)
    if not ok or type(text)~="string" then return end
    if google[lib] then
        if text:find("service account data is not valid JSON",1,true)
            or text:find("данные service аккаунта не являются валидным JSON",1,true) then
            return "GoogleServiceJSON"
        end
        -- Invalid authorization codes are expected. Inspect only the refresh step.
        local refresh=false
        for line in text:gmatch("[^\r\n]+") do
            local method=line:match(" | ([^%s]+)%s*$")
            if method then refresh=method=="RefreshToken" or method=="ОбновитьТокен" end
            if refresh and line:find('"access_token"%s*:') then refresh=false end
            if refresh and line:find('"error"%s*:%s*"invalid_grant"') then return "GoogleOAuth" end
        end
    end
    for _,ip in ipairs({"192.168.65.254","172.34.0.55","127.0.0.1"}) do
        local addr=ip:gsub("%.","%%.")
        if text:find("Connection refused %[%:%:ffff:"..addr.."%]:443%f[%D]")
            or text:find("Connection refused "..addr..":443%f[%D]") then return "EdgeHTTPS" end
    end
    if suite:match("_deb$") or suite:match("_rpm$") then
        local port=localPort[lib]
        if port and text:find("127%.0%.0%.1:"..port.."%f[%D]") and
            (text:find("Connection refused",1,true) or text:find("error connecting to server",1,true)) then
            return "LinuxLoopback"
        end
    end
end

return function(G,rows)
    local buckets,result={},{}
    for _,row in ipairs(rows) do
        for _,job in ipairs(row.jobs) do
            local key=classify(G,row.lib,job)
            if key then
                local b=buckets[key] or {lib=key,cause=causes[key],jobs={},libs={},count=0}
                buckets[key]=b
                if not b.libs[row.lib] then b.libs[row.lib]=true; b.count=b.count+1 end
                job.bucket=key
                b.jobs[#b.jobs+1]=job
            end
        end
    end
    for _,b in pairs(buckets) do
        if b.count>=(b.lib:match("^OneC") and 5 or 2) then
            b.grouped=true
            result[#result+1]=b
        end
    end
    for _,row in ipairs(rows) do
        local keep={}
        for _,job in ipairs(row.jobs) do
            if not job.bucket or not buckets[job.bucket].grouped then keep[#keep+1]=job end
        end
        if #keep>0 then result[#result+1]={lib=row.lib,jobs=keep} end
    end
    return result
end
