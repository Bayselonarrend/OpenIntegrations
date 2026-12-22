-- Env merge requests live in a second project. Review uses that IID, never the library MR.
return function(A)
    local S={}
    function S.client()
        return dofile(A.lib.."/gitlab.lua")(A,true)
    end
    function S.id()
        local text=A.trim(A.read(A.out.."/env-mr.txt") or "")
        return text:match("^%d+$") and text or nil
    end
    function S.reviewing()
        return A.trim(A.read(A.out.."/stand-review.txt") or "")=="yes"
    end
    function S.head()
        local dest=A.abspath("../openintegrations-env")
        local sha,code=A.capture({"git","-C",dest,"rev-parse","HEAD"})
        assert(code==0 and #A.trim(sha)==40,"Missing Env review revision")
        return A.trim(sha)
    end
    function S.lookup()
        local E=S.client()
        local branch=A.branch()
        for _,mr in ipairs(E.open(true)) do
            if mr.headRefName==branch and mr.baseRefName=="main" then
                A.write(A.out.."/env-mr.txt",tostring(mr.number))
                return tostring(mr.number),mr,E
            end
        end
        A.write(A.out.."/env-mr.txt","")
        return nil
    end
    function S.choose(directive,libraryMR)
        local envMR=S.id()
        if not envMR then
            A.write(A.out.."/stand-review.txt","")
            return false
        end
        local body=directive and directive.body or ""
        local stand=not libraryMR or (directive and tostring(directive.id):match("^e"..envMR.."_%d+$"))
            or body:find("Env !"..envMR,1,true)
            or body:find("openintegrations-env/-/merge_requests/"..envMR,1,true)
        A.write(A.out.."/stand-review.txt",stand and "yes" or "")
        return stand
    end
    return S
end
