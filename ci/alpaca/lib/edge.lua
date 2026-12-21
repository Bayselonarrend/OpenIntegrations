-- Only the edge configuration and accompanying knowledge notes can be deployed.
return function(A)
    local sites="edge/nginx/conf.d/sites.conf"
    local function require_ok(value,message)
        if not value then error({reason=message},0) end
        return value
    end
    local function capture(args,message)
        local out,code=A.capture(args)
        require_ok(code==0,message)
        return A.trim(out)
    end
    local function checkout()
        local mounts=A.json.decode(capture({"docker","inspect","--format","{{json .Mounts}}","opi-edge"},
            "Не удалось проверить контейнер opi-edge"))
        for _,mount in ipairs(mounts) do
            if mount.Type=="bind" and mount.Destination=="/etc/nginx/conf.d" and mount.RW==false then
                local root=mount.Source:gsub("\\","/"):match("^(.-)/edge/nginx/conf%.d$")
                if root and not root:find('[%%!"%c]') then return root end
            end
        end
        require_ok(false,"Не найден каталог конфигурации opi-edge")
    end
    local function workers()
        local pids={}
        local out=capture({"docker","top","opi-edge","-eo","pid,args"},"Не удалось проверить процессы nginx")
        for pid in out:gmatch("(%d+)%s+nginx: worker process") do pids[pid]=true end
        require_ok(next(pids),"У nginx нет рабочих процессов")
        return pids
    end
    local function reload()
        require_ok(A.run({"docker","exec","opi-edge","nginx","-t"})==0,"Конфигурация не прошла nginx -t")
        local old=workers()
        require_ok(A.run({"docker","exec","opi-edge","nginx","-s","reload"})==0,"Ошибка перезагрузки nginx")
        for _=1,10 do
            A.run(A.windows and {"ping","-n","2","127.0.0.1"} or {"sleep","1"})
            for pid in pairs(workers()) do if not old[pid] then return end end
        end
        require_ok(false,"nginx не запустил новые рабочие процессы")
    end
    local function probe(host,path)
        host=host..".openintegrations.dev"
        return capture({"curl","-q","-fsS","--max-time","10","--noproxy","*","--resolve",
            host..":443:127.0.0.1","https://"..host..path},"Сервис "..host.." недоступен")
    end
    local function health()
        probe("s3","/minio/health/live")
        local ok,body=pcall(A.json.decode,probe("bin","/get"))
        require_ok(ok and type(body)=="table" and type(body.url)=="string","Некорректный ответ HTTP-эхо")
        return body.url
    end

    return function(sha)
        local root=checkout()
        local url,command=dofile(A.lib.."/env-git.lua")(A)
        local function git(...)
            return capture(command(root,...),"Ошибка Git в рабочей копии Env")
        end
        local function clean()
            require_ok(git("rev-parse","--show-prefix")=="" and git("branch","--show-current")=="main"
                and git("status","--porcelain","--untracked-files=all")=="","Нужна чистая рабочая копия Env на main")
            return git("rev-parse","HEAD")
        end
        local before=clean()
        git("fetch","--no-tags",url,"refs/heads/main")
        require_ok(A.run(command(root,"merge-base","--is-ancestor",sha,"FETCH_HEAD"))==0
            and git("rev-parse",sha.."^1")==before,"Рабочая копия Env не совпадает с базой слияния")
        local changed=false
        for path in git("diff","--name-only","--no-renames",before,sha):gmatch("[^\r\n]+") do
            if path==sites then changed=true
            else require_ok(path:match("^%.agents/knowledge/[%w_.%-]+%.md$"),"MR содержит изменения вне конфигурации edge") end
        end
        require_ok(changed and git("ls-tree",sha,"--",sites):match("^100644 blob "),"Ожидалось изменение обычного файла sites.conf")
        local echo=health()
        local fixesEcho=git("diff","-U0",before,sha,"--",sites):find("\n%-%s*proxy_set_header X%-Forwarded%-Proto https;")
        require_ok(clean()==before,"Рабочая копия изменилась перед применением")
        local ok,err=pcall(function()
            git("merge","--ff-only",sha)
            require_ok(clean()==sha,"Не удалось обновить рабочую копию Env")
            reload()
            local actual=health()
            require_ok(actual=="https://bin.openintegrations.dev/get" or (not fixesEcho and actual==echo),
                "HTTP-эхо вернуло неверный URL")
        end)
        if not ok then
            local restored=pcall(function()
                local head=clean()
                if head==before then return end
                require_ok(head==sha,"Изменился HEAD")
                git("reset","--keep",before)
                require_ok(clean()==before,"Ошибка возврата к исходной версии")
                reload()
                require_ok(health()==echo,"Ошибка проверки после отката")
            end)
            local why=type(err)=="table" and err.reason or "Ошибка применения"
            require_ok(false,why..(restored and ". Сохранена исходная версия "..before:sub(1,8)
                or ". Откат не подтверждён, срочно проверь стенд"))
        end
    end
end
