-- init() is the only entry point the host calls at load. Everything it registers
-- is defined by the modules above; this file only wires them together.

-- Writes a JSON error body with a status code.
local function api_error(ctx, status, message, extra)
    ctx.status(status)
    local body = { ok = false, error = message }
    for k, v in pairs(extra or {}) do body[k] = v end
    ctx.json(body)
end

local function admin_only(ctx)
    if FH.core.is_admin(ctx) then return true end
    api_error(ctx, 403, "setting up Family hub requires an administrator")
    return false
end

-- Runs a setup-style function and answers with its result. A host that is too old
-- answers 409 with code "host_too_old"; an unexpected error answers 500 with its
-- message (the caller is an administrator).
local function respond(ctx, run)
    local ok, result = pcall(run)
    if not ok then
        mah.log("error", "family-hub setup failed", { error = tostring(result) })
        api_error(ctx, 500, "setup failed: " .. tostring(result))
        return
    end
    if result.code == "host_too_old" then
        ctx.status(409)
    end
    ctx.json(result)
end

local function request_flag(ctx, name)
    if ctx.body == nil or ctx.body == "" then return false end
    local ok, decoded = pcall(mah.json.decode, ctx.body)
    return ok and type(decoded) == "table" and decoded[name] == true
end

function init()
    -- GET api/status: what the hub needs to decide between the setup call to
    -- action, the working hub and the "update the host" notice. Any signed-in user.
    mah.api("GET", "api/status", function(ctx)
        FH.begin()
        local ok, result = pcall(FH.setup.status, ctx)
        if not ok then
            api_error(ctx, 500, "status failed: " .. tostring(result))
            return
        end
        ctx.json(result)
    end)

    -- POST api/setup: idempotent provisioning. Administrators only.
    mah.api("POST", "api/setup", function(ctx)
        FH.begin()
        if not admin_only(ctx) then return end
        respond(ctx, function() return FH.setup.run({ mode = "setup" }) end)
    end, { timeout = 120 })

    -- POST api/reset: rewrite the bundled templates over operator edits. The body
    -- {"include_schemas": true} also rewrites meta schemas and saved queries.
    mah.api("POST", "api/reset", function(ctx)
        FH.begin()
        if not admin_only(ctx) then return end
        local include = request_flag(ctx, "include_schemas")
        respond(ctx, function() return FH.setup.reset(include) end)
    end, { timeout = 120 })

    -- GET api/rules?today=YYYY-MM-DD: the MRQL every rule generates for that day.
    -- A diagnostic for administrators; the tests run each query on a real database.
    mah.api("GET", "api/rules", function(ctx)
        FH.begin()
        if not admin_only(ctx) then return end
        local today = ctx.query and ctx.query.today
        if type(today) == "table" then today = today[1] end
        if today == nil or today == "" then today = mah.util.today() end
        if not FH.dates.parse(today) then
            api_error(ctx, 400, "today must be YYYY-MM-DD")
            return
        end
        local report = FH.setup.rules_report(today)
        if not report then
            api_error(ctx, 409, "setup has not run")
            return
        end
        ctx.json(report)
    end)

    FH.templates.register()
    FH.editors.register()
    FH.actions.register()
    FH.hub.register()
    FH.week.register()
    FH.shopping.register()
    FH.memories.register()
    FH.kin.register()
    FH.read.register()
    FH.read.register_pages()
end
