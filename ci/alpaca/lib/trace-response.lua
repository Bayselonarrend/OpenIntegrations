-- Only approved enum values and field paths can leave the raw trace reader.
return function(A)
    local policy=A.json.decode(assert(A.read(A.lib.."/response-fields.json")))
    local function safe(lib,key,value)
        for _,scope in ipairs({"*",lib}) do
            for _,allowed in ipairs((policy[scope] or {})[key] or {}) do
                if value==allowed then return allowed end
            end
        end
        return "<hidden>"
    end
    local function describe(obj,lib)
        local parts={}
        local function visit(node,path,depth)
            local copy={}
            for _,key in ipairs({"state","code"}) do
                if node[key]~=nil then
                    copy[key]=safe(lib,key,node[key])
                    parts[#parts+1]=path..key.."="..copy[key]
                end
            end
            if depth<3 then
                for _,key in ipairs({"requests","errors"}) do
                    local list=node[key]
                    if type(list)=="table" and type(list[1])=="table" then
                        copy[key]={visit(list[1],path..key.."[0].",depth+1)}
                    end
                end
            end
            return copy
        end
        local copy=visit(obj,"",0)
        if #parts>0 then return table.concat(parts,", "),copy end
    end
    -- Return summaries indexed by method and a minimal anonymized replay.
    -- Preserve timestamps, delimiters and multiline formatting of the failing blocks.
    return function(trace,lib)
        local answers,samples={},{}
        local method,header,sep,block,bytes
        for raw in trace:gmatch("[^\r\n]+") do
            local line=raw:gsub("\27%[[%d;]*[%a]",""):gsub("^%d%d%d%d%-%d%d%-%d%dT[%d:%.]+Z%s+%d%d%a%s+","")
            local date,name=line:match("^([%d%.%-/: ]+[AP]?M? )|%s*([%w_\128-\255]+)%s*$")
            if name and #name<=160 and #date<=48 and date:find("%d") then
                method,header,sep,block=name,line,nil,nil
                answers[name],samples[name]=nil,nil
            elseif method and line:match("^%-%-%-%-+%s*$") then
                if not sep then
                    sep,block,bytes=line,{},0
                else
                    local ok,obj=pcall(A.json.decode,table.concat(block,"\n"))
                    if ok and type(obj)=="table" then
                        local summary,copy=describe(obj,lib)
                        if summary then
                            answers[method]=summary
                            local json=A.json.encode(copy):gsub("([{},])","%1\n")
                            samples[method]=table.concat({header,sep,json,line},"\n")
                        end
                    end
                    method,block=nil,nil
                end
            elseif block then
                bytes=bytes+#line+1
                if bytes>262144 then method,block=nil,nil else block[#block+1]=line end
            end
        end
        return answers,samples
    end
end
