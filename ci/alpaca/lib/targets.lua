-- GitHub comments, reviews and reactions used by Watch and the eye step.
-- The issue text and the pull request text are stamps too, with the same fields
-- as a comment. stamps() reads a whole thread for the job that is already running.
-- tail() is the Watch read: newest page first, then older pages only until the
-- newest alpaca mention is inside the window. Six pages is the cap. The main
-- text is always included, it is not part of that page walk.
return function(A)
    local json = A.json
    local M = {}

    local function gql(query, variables)
        A.mkdirs(A.out)
        local file = A.out .. "/gql.json"
        A.write(file, json.encode({ query = query, variables = variables }))
        local text, code = A.capture({ "gh", "api", "graphql", "--input", file })
        if code ~= 0 then A.die("gh api graphql failed with " .. tostring(code)) end
        local obj = A.decode(text, "gh api graphql")
        if type(obj.errors) == "table" and obj.errors ~= json.null and obj.errors[1] ~= nil then
            A.die("graphql: " .. json.encode(obj.errors))
        end
        return obj.data
    end

    local function eyes_of(groups)
        local logins = {}
        if type(groups) ~= "table" or groups == json.null then return logins end
        for _, group in ipairs(groups) do
            if type(group) == "table" and group.content == "EYES"
                and type(group.users) == "table" and type(group.users.nodes) == "table" then
                for _, user in ipairs(group.users.nodes) do
                    if type(user) == "table" and type(user.login) == "string" then
                        logins[#logins + 1] = user.login
                    end
                end
            end
        end
        return logins
    end

    local function add(bag, node, prop)
        if type(node) ~= "table" or node == json.null then return end
        if type(node.body) ~= "string" or node.body == "" then return end
        if type(node[prop]) ~= "string" or node[prop] == "" then return end
        local login = ""
        if type(node.author) == "table" and type(node.author.login) == "string" then
            login = node.author.login
        end
        local kind = "human"
        if node.body:find("<!-- alpaca-start -->", 1, true) then
            kind = "start"
        elseif node.body:find("<!-- alpaca -->", 1, true) then
            kind = "job"
        end
        bag[#bag + 1] = {
            at = node[prop],
            kind = kind,
            login = login,
            ownerId = type(node.author) == "table" and node.author.databaseId or nil,
            unedited = node.lastEditedAt == json.null,
            id = tostring(node.id or ""),
            body = node.body,
            eyes = eyes_of(node.reactionGroups),
        }
    end

    local function pages(query, variables, pick, what)
        local cursor = json.null
        local all = {}
        local more = true
        while more do
            local vars = {}
            for k, v in pairs(variables) do vars[k] = v end
            vars.cursor = cursor
            local data = gql(query, vars)
            local page = pick(data)
            if type(page) ~= "table" or page == json.null then
                A.die(what .. " not found")
            end
            if type(page.nodes) == "table" and page.nodes ~= json.null then
                for _, node in ipairs(page.nodes) do all[#all + 1] = node end
            end
            more = false
            cursor = json.null
            if type(page.pageInfo) == "table" and page.pageInfo.hasNextPage == true then
                more = true
                cursor = page.pageInfo.endCursor
            end
        end
        return all
    end

    local issueBodyQuery = [[
query($owner:String!, $name:String!, $number:Int!) {
  repository(owner:$owner, name:$name) {
    issue(number:$number) {
      id author { login } body createdAt
      reactionGroups { content users(first: 10) { nodes { login } } }
    }
  }
}
]]

    local prBodyQuery = [[
query($owner:String!, $name:String!, $number:Int!) {
  repository(owner:$owner, name:$name) {
    pullRequest(number:$number) {
      id author { login } body createdAt
      reactionGroups { content users(first: 10) { nodes { login } } }
    }
  }
}
]]

    local issueQuery = [[
query($owner:String!, $name:String!, $number:Int!, $cursor:String) {
  repository(owner:$owner, name:$name) {
    issue(number:$number) {
      comments(first:100, after:$cursor) {
        pageInfo { hasNextPage endCursor }
        nodes { id lastEditedAt author { login ... on User { databaseId } } body createdAt reactionGroups { content users(first: 10) { nodes { login } } } }
      }
    }
  }
}
]]

    local prQuery = [[
query($owner:String!, $name:String!, $number:Int!, $cursor:String) {
  repository(owner:$owner, name:$name) {
    pullRequest(number:$number) {
      comments(first:100, after:$cursor) {
        pageInfo { hasNextPage endCursor }
        nodes { id author { login } body createdAt reactionGroups { content users(first: 10) { nodes { login } } } }
      }
    }
  }
}
]]

    local reviewQuery = [[
query($owner:String!, $name:String!, $number:Int!, $cursor:String) {
  repository(owner:$owner, name:$name) {
    pullRequest(number:$number) {
      reviews(first:100, after:$cursor) {
        pageInfo { hasNextPage endCursor }
        nodes { id author { login } body submittedAt reactionGroups { content users(first: 10) { nodes { login } } } }
      }
    }
  }
}
]]

    local threadQuery = [[
query($owner:String!, $name:String!, $number:Int!, $cursor:String) {
  repository(owner:$owner, name:$name) {
    pullRequest(number:$number) {
      reviewThreads(first:100, after:$cursor) {
        pageInfo { hasNextPage endCursor }
        nodes {
          comments(first:100) {
            nodes { id author { login } body createdAt reactionGroups { content users(first: 10) { nodes { login } } } }
          }
        }
      }
    }
  }
}
]]

    function M.stamps(issueNumber, pullNumber)
        local owner, name = A.repo:match("^([^/]+)/([^/]+)$")
        local bag = {}
        local issueData = gql(issueBodyQuery, { owner = owner, name = name, number = issueNumber })
        if type(issueData.repository) == "table" and type(issueData.repository.issue) == "table" then
            add(bag, issueData.repository.issue, "createdAt")
        end
        local base = { owner = owner, name = name, number = issueNumber }
        local issueNodes = pages(issueQuery, base, function(data)
            return data.repository.issue.comments
        end, "issue")
        for _, node in ipairs(issueNodes) do add(bag, node, "createdAt") end
        if not pullNumber or pullNumber <= 0 then return bag end
        base = { owner = owner, name = name, number = pullNumber }
        local prData = gql(prBodyQuery, base)
        if type(prData.repository) == "table" and type(prData.repository.pullRequest) == "table" then
            add(bag, prData.repository.pullRequest, "createdAt")
        end
        local prNodes = pages(prQuery, base, function(data)
            return data.repository.pullRequest.comments
        end, "pull request")
        for _, node in ipairs(prNodes) do add(bag, node, "createdAt") end
        local reviews = pages(reviewQuery, base, function(data)
            return data.repository.pullRequest.reviews
        end, "pull request")
        for _, node in ipairs(reviews) do add(bag, node, "submittedAt") end
        local threads = pages(threadQuery, base, function(data)
            return data.repository.pullRequest.reviewThreads
        end, "pull request")
        for _, thread in ipairs(threads) do
            if type(thread) == "table" and type(thread.comments) == "table"
                and type(thread.comments.nodes) == "table" then
                for _, node in ipairs(thread.comments.nodes) do add(bag, node, "createdAt") end
            end
        end
        return bag
    end

    local function gql_data(query, variables)
        A.mkdirs(A.out)
        local file = A.out .. "/gql-tail.json"
        A.write(file, json.encode({ query = query, variables = variables }))
        local text, code = A.capture({ "gh", "api", "graphql", "--input", file })
        if code ~= 0 or A.trim(text) == "" then return nil end
        local ok, obj = pcall(json.decode, text)
        if not ok or type(obj) ~= "table" then return nil end
        if type(obj.errors) == "table" and obj.errors ~= json.null and obj.errors[1] ~= nil then
            return nil
        end
        return obj.data
    end

    local function is_start(body)
        return type(body) == "string" and body:find("<!-- alpaca-start -->", 1, true) ~= nil
    end

    local commentTail = [[
query($owner:String!, $name:String!, $number:Int!, $cursor:String) {
  repository(owner:$owner, name:$name) {
    issue(number:$number) {
      comments(last:100, before:$cursor) {
        pageInfo { hasPreviousPage startCursor }
        nodes { id lastEditedAt author { login ... on User { databaseId } } body createdAt reactionGroups { content users(first: 10) { nodes { login } } } }
      }
    }
  }
}
]]

    local prTail = [[
query($owner:String!, $name:String!, $number:Int!, $cursor:String) {
  repository(owner:$owner, name:$name) {
    pullRequest(number:$number) {
      comments(last:100, before:$cursor) {
        pageInfo { hasPreviousPage startCursor }
        nodes { id author { login } body createdAt reactionGroups { content users(first: 10) { nodes { login } } } }
      }
    }
  }
}
]]

    local reviewTail = [[
query($owner:String!, $name:String!, $number:Int!, $cursor:String) {
  repository(owner:$owner, name:$name) {
    pullRequest(number:$number) {
      reviews(last:40, before:$cursor) {
        pageInfo { hasPreviousPage startCursor }
        nodes { id author { login } body submittedAt reactionGroups { content users(first: 10) { nodes { login } } } }
      }
    }
  }
}
]]

    local threadTail = [[
query($owner:String!, $name:String!, $number:Int!, $cursor:String) {
  repository(owner:$owner, name:$name) {
    pullRequest(number:$number) {
      reviewThreads(last:30, before:$cursor) {
        pageInfo { hasPreviousPage startCursor }
        nodes {
          comments(last:40) {
            nodes { id author { login } body createdAt reactionGroups { content users(first: 10) { nodes { login } } } }
          }
        }
      }
    }
  }
}
]]

    function M.tail(issueNumber, pullNumber)
        local owner, name = A.repo:match("^([^/]+)/([^/]+)$")
        local bag = {}
        local known = nil

        local function note(body, at)
            if is_start(body) or not A.mentions_agent(body) then return end
            local key = A.timekey(at)
            if key ~= "" and (not known or key > known) then known = key end
        end

        local function take(node, field)
            add(bag, node, field)
            if type(node) == "table" and node ~= json.null then
                if type(node.author) == "table" and A.trusted(node.author.login) then note(node.body, node[field]) end
            end
        end

        local function covered(nodes, field)
            if not known then return false end
            local oldest = nil
            local count = 0
            if type(nodes) ~= "table" or nodes == json.null then return true end
            for _, node in ipairs(nodes) do
                if type(node) == "table" and node ~= json.null then
                    local key = A.timekey(node[field] or "")
                    if key ~= "" then
                        count = count + 1
                        if not oldest or key < oldest then oldest = key end
                    end
                end
            end
            if count == 0 then return true end
            return oldest <= known
        end

        local function backward(query, number, pick, absorb, field)
            local cursor = json.null
            local pageNo = 0
            while pageNo < 6 do
                pageNo = pageNo + 1
                local data = gql_data(query, {
                    owner = owner,
                    name = name,
                    number = number,
                    cursor = cursor,
                })
                if type(data) ~= "table" then return end
                local page = pick(data)
                if type(page) ~= "table" or page == json.null then return end
                local nodes = page.nodes
                if type(nodes) ~= "table" or nodes == json.null then nodes = {} end
                local measured = absorb(nodes)
                if type(measured) ~= "table" then measured = nodes end
                local info = type(page.pageInfo) == "table" and page.pageInfo or {}
                if info.hasPreviousPage ~= true then return end
                if covered(measured, field) then return end
                if type(info.startCursor) ~= "string" or info.startCursor == "" then return end
                cursor = info.startCursor
            end
        end

        local issueData = gql_data(issueBodyQuery, {
            owner = owner, name = name, number = issueNumber,
        })
        if type(issueData) == "table" and type(issueData.repository) == "table"
            and type(issueData.repository.issue) == "table" then
            take(issueData.repository.issue, "createdAt")
        end

        backward(commentTail, issueNumber, function(data)
            if type(data.repository) ~= "table" or type(data.repository.issue) ~= "table" then return nil end
            return data.repository.issue.comments
        end, function(nodes)
            for _, node in ipairs(nodes) do take(node, "createdAt") end
        end, "createdAt")

        if not pullNumber or pullNumber <= 0 then return bag end

        local prData = gql_data(prBodyQuery, {
            owner = owner, name = name, number = pullNumber,
        })
        if type(prData) == "table" and type(prData.repository) == "table"
            and type(prData.repository.pullRequest) == "table" then
            take(prData.repository.pullRequest, "createdAt")
        end

        backward(prTail, pullNumber, function(data)
            if type(data.repository) ~= "table" or type(data.repository.pullRequest) ~= "table" then
                return nil
            end
            return data.repository.pullRequest.comments
        end, function(nodes)
            for _, node in ipairs(nodes) do take(node, "createdAt") end
        end, "createdAt")

        backward(reviewTail, pullNumber, function(data)
            if type(data.repository) ~= "table" or type(data.repository.pullRequest) ~= "table" then
                return nil
            end
            return data.repository.pullRequest.reviews
        end, function(nodes)
            for _, node in ipairs(nodes) do take(node, "submittedAt") end
        end, "submittedAt")

        backward(threadTail, pullNumber, function(data)
            if type(data.repository) ~= "table" or type(data.repository.pullRequest) ~= "table" then
                return nil
            end
            return data.repository.pullRequest.reviewThreads
        end, function(nodes)
            local flat = {}
            for _, thread in ipairs(nodes) do
                if type(thread) == "table" and type(thread.comments) == "table"
                    and type(thread.comments.nodes) == "table" then
                    for _, node in ipairs(thread.comments.nodes) do
                        take(node, "createdAt")
                        flat[#flat + 1] = node
                    end
                end
            end
            return flat
        end, "createdAt")

        return bag
    end

    function M.eyes(subjectId)
        gql("mutation($id:ID!){ addReaction(input:{subjectId:$id, content:EYES}) { reaction { content } } }", {
            id = subjectId,
        })
    end

    return M
end
