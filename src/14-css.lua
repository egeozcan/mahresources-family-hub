-- The Family Hub stylesheet.
--
-- One stylesheet, generated here and written into every provisioned carrier's
-- custom_css. The host emits a category's CSS once per page with no plugin VM
-- call, and the CSS survives a disabled plugin. The hub and the upcoming page
-- inline the same text. Shareable note types additionally carry a copy scoped
-- under `.fh-share` in custom_header_css, because a share page applies only the
-- header and its CSS.
--
-- Class vocabulary (templates and the hub use these, nothing else):
--   fh-card            a soft card; add fh-family-people|household|admin|plans
--                      for the accent stripe
--   fh-crumb           breadcrumb line above a header
--   fh-title-row       avatar + title/line row inside a header
--   fh-avatar          round avatar (emoji or initials)
--   fh-facts           definition list grid; each fh-fact holds
--                      fh-fact__label (dt) and fh-fact__value (dd)
--   fh-pill            status pill; add fh-pill--ok|warn|bad|info|neutral
--   fh-due             countdown badge; add fh-due--soon|overdue|ok|none
--   fh-chip            small category chip
--   fh-muted           secondary text
--   fh-actions         row of links; fh-btn is a link styled as a button, fh-btn--tap one of 44 px
--   fh-notice          a boxed note; add fh-notice--warn for cautions
--   fh-list            plain list of fh-item rows (fh-item__main, fh-item__meta)
--   fh-kin             who belongs to somebody, one flowing line: a word (span) and names
--   fh-grid            responsive grid of fh-tile blocks
--   fh-hub             hub page root; fh-section is one section, fh-section__title
--   fh-month           month grid table of the hub; fh-month__day, --today, --other
--   fh-sr-only         visually hidden text
-- Colors are CSS custom properties on :root (or on .fh-share when scoped). The
-- host UI is light-only, so there is no prefers-color-scheme block; forced-colors
-- gets real borders so nothing depends on a background tint. Color is never the
-- only signal: pills and badges carry text.

FH.css = FH.css or {}

local VARS = [[
--fh-ink:#1c1917;--fh-muted:#57534e;--fh-line:#d6d3d1;--fh-surface:#ffffff;--fh-soft:#f5f5f4;
--fh-accent:#57534e;--fh-link:#1d4ed8;
--fh-people:#be185d;--fh-household:#0f766e;--fh-admin:#1d4ed8;--fh-plans:#b45309;
--fh-ok-bg:#dcfce7;--fh-ok-ink:#14532d;--fh-warn-bg:#fef3c7;--fh-warn-ink:#78350f;
--fh-bad-bg:#fee2e2;--fh-bad-ink:#7f1d1d;--fh-info-bg:#dbeafe;--fh-info-ink:#1e3a8a;
--fh-neutral-bg:#e7e5e4;--fh-neutral-ink:#292524;]]

-- {selector, declarations}. One simple selector per entry so scoping is mechanical.
local RULES = {
    { ".fh-card", "background:var(--fh-surface);color:var(--fh-ink);border:1px solid var(--fh-line);border-left:4px solid var(--fh-accent);border-radius:.5rem;padding:.75rem 1rem;margin:0 0 1rem" },
    { ".fh-family-people", "--fh-accent:var(--fh-people)" },
    { ".fh-family-household", "--fh-accent:var(--fh-household)" },
    { ".fh-family-admin", "--fh-accent:var(--fh-admin)" },
    { ".fh-family-plans", "--fh-accent:var(--fh-plans)" },
    { ".fh-crumb", "font-size:.8125rem;color:var(--fh-muted);margin:0 0 .5rem" },
    { ".fh-crumb a", "color:var(--fh-link);text-decoration:underline" },
    { ".fh-title-row", "display:flex;align-items:center;gap:.75rem;flex-wrap:wrap" },
    { ".fh-done-once", "display:flex;align-items:center;gap:.35rem .75rem;flex-wrap:wrap" },
    { ".fh-avatar", "display:inline-flex;align-items:center;justify-content:center;width:2.5rem;height:2.5rem;border-radius:9999px;background:var(--fh-soft);border:1px solid var(--fh-line);font-size:1.25rem;line-height:1;flex:none" },
    { ".fh-facts", "display:grid;grid-template-columns:repeat(auto-fit,minmax(10rem,1fr));gap:.5rem 1rem;margin:.5rem 0 0" },
    { ".fh-fact", "min-width:0" },
    { ".fh-fact__label", "font-size:.8125rem;color:var(--fh-muted);text-transform:none;margin:0" },
    { ".fh-fact__value", "font-size:.9375rem;color:var(--fh-ink);margin:0;overflow-wrap:anywhere" },
    { ".fh-pill", "display:inline-block;border-radius:9999px;padding:.05rem .6rem;font-size:.75rem;font-weight:600;background:var(--fh-neutral-bg);color:var(--fh-neutral-ink);border:1px solid transparent" },
    { ".fh-pill--ok", "background:var(--fh-ok-bg);color:var(--fh-ok-ink)" },
    { ".fh-pill--warn", "background:var(--fh-warn-bg);color:var(--fh-warn-ink)" },
    { ".fh-pill--bad", "background:var(--fh-bad-bg);color:var(--fh-bad-ink)" },
    { ".fh-pill--info", "background:var(--fh-info-bg);color:var(--fh-info-ink)" },
    { ".fh-pill--neutral", "background:var(--fh-neutral-bg);color:var(--fh-neutral-ink)" },
    { ".fh-due", "display:inline-block;border-radius:.375rem;padding:.05rem .5rem;font-size:.75rem;font-weight:600;background:var(--fh-neutral-bg);color:var(--fh-neutral-ink);border:1px solid transparent" },
    { ".fh-due--ok", "background:var(--fh-info-bg);color:var(--fh-info-ink)" },
    { ".fh-due--soon", "background:var(--fh-warn-bg);color:var(--fh-warn-ink)" },
    { ".fh-due--overdue", "background:var(--fh-bad-bg);color:var(--fh-bad-ink)" },
    { ".fh-due--none", "background:var(--fh-neutral-bg);color:var(--fh-neutral-ink)" },
    { ".fh-chip", "display:inline-block;border:1px solid var(--fh-line);border-radius:.375rem;padding:0 .4rem;font-size:.75rem;color:var(--fh-muted);background:var(--fh-soft)" },
    { ".fh-muted", "color:var(--fh-muted)" },
    { ".fh-actions", "display:flex;flex-wrap:wrap;gap:.5rem;align-items:center;margin:.5rem 0 0" },
    { ".fh-btn", "display:inline-block;border:1px solid var(--fh-line);border-radius:.375rem;padding:.25rem .75rem;font-size:.875rem;color:var(--fh-link);background:var(--fh-surface);text-decoration:none" },
    { ".fh-btn--tap", "display:inline-flex;align-items:center;min-height:2.75rem" },
    { ".fh-btn:hover", "background:var(--fh-soft)" },
    { ".fh-notice", "border:1px solid var(--fh-line);border-left:4px solid var(--fh-admin);border-radius:.375rem;background:var(--fh-soft);color:var(--fh-ink);padding:.5rem .75rem;margin:.5rem 0;font-size:.875rem" },
    { ".fh-notice--warn", "border-left-color:var(--fh-plans);background:var(--fh-warn-bg);color:var(--fh-warn-ink)" },
    { ".fh-list", "list-style:none;margin:0;padding:0" },
    { ".fh-item", "display:flex;flex-wrap:wrap;align-items:baseline;gap:.25rem .75rem;padding:.35rem 0;border-top:1px solid var(--fh-line)" },
    { ".fh-item:first-child", "border-top:0" },
    { ".fh-item__main", "flex:1 1 7rem;min-width:0;overflow-wrap:anywhere" },
    { ".fh-item__meta", "display:flex;flex-wrap:wrap;gap:.25rem .5rem;align-items:center;font-size:.8125rem;color:var(--fh-muted)" },
    { ".fh-grid", "display:grid;grid-template-columns:repeat(auto-fill,minmax(10rem,1fr));gap:.5rem" },
    { ".fh-tile", "display:block;border:1px solid var(--fh-line);border-left:4px solid var(--fh-accent);border-radius:.5rem;padding:.5rem .75rem;background:var(--fh-surface);color:var(--fh-ink);text-decoration:none" },
    { ".fh-tile:hover", "background:var(--fh-soft)" },
    { ".fh-hub", "color:var(--fh-ink)" },
    { ".fh-section", "margin:0 0 1.5rem" },
    { ".fh-section__title", "font-size:1.125rem;font-weight:700;margin:0 0 .5rem" },
    { ".fh-month", "width:100%;border-collapse:collapse;table-layout:fixed" },
    { ".fh-month__day", "border:1px solid var(--fh-line);vertical-align:top;padding:.25rem;height:4rem;font-size:.8125rem;overflow:hidden;min-width:0" },
    { ".fh-month__day--today", "background:var(--fh-info-bg);color:var(--fh-info-ink);font-weight:700" },
    { ".fh-month__day--other", "background:var(--fh-soft);color:var(--fh-muted)" },
    { ":where(.fh-hub) a", "color:var(--fh-link);text-decoration:underline" },
    { ".fh-section__sub", "font-size:1rem;font-weight:600;margin:.75rem 0 .25rem" },
    { ".fh-btn[aria-current=\"true\"]", "background:var(--fh-info-bg);color:var(--fh-info-ink);border-color:var(--fh-info-ink);font-weight:700" },
    { ".fh-month__day a", "display:block;overflow:hidden;text-overflow:ellipsis;white-space:nowrap" },
    { ".fh-month__day ul", "list-style:none;margin:0;padding:0" },
    { ".fh-fact__value .fh-muted", "white-space:nowrap" },
    { ".fh-fact__value .fh-due__note", "white-space:normal" },
    { ".fh-due__note a", "color:var(--fh-link);text-decoration:underline" },
    -- What only the hub reads is not listed among the fields of its page.
    { 'schema-editor div:has(>[title*="illed in by the hub"])', "display:none" },
    { 'schema-editor div:has(>[title*="hub fills it in"])', "display:none" },
    { ".fh-kv", "display:inline-block;white-space:nowrap;margin:0 .9rem 0 0" },
    { ".fh-kv__k", "font-size:.75rem;color:var(--fh-muted)" },
    { ".fh-kv__v", "color:var(--fh-ink);font-weight:500" },
    { ".fh-extras", "display:flex;flex-wrap:wrap;gap:.25rem 1rem;margin:.75rem 0 0;padding-top:.5rem;border-top:1px solid var(--fh-line);font-size:.8125rem;color:var(--fh-muted)" },
    { ".fh-extra", "display:inline-block" },
    { ".fh-kin", "list-style:none;margin:.1rem 0 0;padding:0;font-size:.9375rem;line-height:1.45" },
    { ".fh-actions>.fh-kin", "flex:1 0 100%;margin:0" },
    { ".fh-kin li", "display:inline" },
    { ".fh-kin li:not(:last-child)::after", "content:\" \\00b7  \";color:var(--fh-muted)" },
    { ".fh-kin a", "color:var(--fh-link);text-decoration:underline" },
    { ".fh-kin span", "color:var(--fh-muted)" },
    { ".fh-facts--owner", "margin-top:.75rem" },
    { ".fh-section--footer:has(> .fh-section__body:empty)", "display:none" },
    { ".fh-section--footer:has(.mrql-results:empty)", "display:none" },
    { ".fh-hub .fh-section", "background:var(--fh-surface);border:1px solid var(--fh-line);border-radius:.5rem;padding:.75rem 1rem;margin:0 0 1rem;min-width:0" },
    { ".fh-jump", "list-style:none;margin:0 0 1rem;padding:0" },
    { ".fh-jump a", "display:inline-block;border:1px solid var(--fh-line);border-radius:9999px;padding:.15rem .7rem;font-size:.8125rem;background:var(--fh-surface);text-decoration:none" },
    { ".fh-jump a:hover", "background:var(--fh-soft)" },
    { ".fh-tile strong", "white-space:nowrap;margin-left:.35rem" },
    { ".fh-tile--zero", "opacity:.65;border-left-color:var(--fh-line)" },
    { ".fh-sr-only", "position:absolute;width:1px;height:1px;padding:0;margin:-1px;overflow:hidden;clip:rect(0,0,0,0);white-space:nowrap;border:0" },
}

local FORCED = {
    { ".fh-pill", "border-color:CanvasText" },
    { ".fh-due", "border-color:CanvasText" },
    { ".fh-chip", "border-color:CanvasText" },
    { ".fh-card", "border-color:CanvasText" },
    { ".fh-tile", "border-color:CanvasText" },
    { ".fh-notice", "border-color:CanvasText" },
    { ".fh-avatar", "border-color:CanvasText" },
}

-- Layout of the hub by width. Only the global stylesheet carries these.
local NARROW = {
    { ".fh-monthwrap", "display:none" },
    { ".fh-hub .fh-section", "padding:.6rem .75rem" },
}

local NARROW_ALL = {
    { ".fh-facts", "grid-template-columns:repeat(2,minmax(0,1fr))" },
}

local FOCUS = "outline:2px solid var(--fh-link);outline-offset:2px"

-- Selector for a rule under an optional scope (".fh-share"). A scoped rule
-- matches both a descendant and the scope element itself when the selector is a
-- single class, because a share header's wrapper carries both classes.
local function scoped(selector, scope)
    if scope == "" then return selector end
    local out = scope .. " " .. selector
    if selector:match("^%.[%w_-]+$") then out = out .. "," .. scope .. selector end
    return out
end

local function emit(rules, scope)
    local lines = {}
    for _, r in ipairs(rules) do
        lines[#lines + 1] = scoped(r[1], scope) .. "{" .. r[2] .. "}"
    end
    return table.concat(lines, "\n")
end

-- The base stylesheet. `scope` is "" for the global one, or ".fh-share".
function FH.css.base(scope)
    scope = scope or ""
    local root = scope == "" and ":root" or scope
    local parts = {
        "/* family-hub:css:v1 */",
        root .. "{" .. VARS:gsub("\n", "") .. "}",
        emit(RULES, scope),
        scoped(".fh-btn:focus-visible", scope) .. "," .. scoped(".fh-tile:focus-visible", scope) .. ","
            .. scoped(".fh-crumb a:focus-visible", scope) .. "{" .. FOCUS .. "}",
        "@media (forced-colors:active){" .. emit(FORCED, scope) .. "}",
        -- A recipe written down in a hurry has no facts: no empty box above it.
        ".fh-share:not(:has(.fh-fact,.fh-btn)){display:none}",
    }
    parts[#parts + 1] = "@media (max-width:40rem){" .. emit(NARROW_ALL, scope) .. "}"
    if scope == "" then
        parts[#parts + 1] = "@media (max-width:40rem){" .. emit(NARROW, scope) .. "}"
    end
    return table.concat(parts, "\n") .. "\n"
end

-- The CSS written to a carrier's custom_css. Carrier-specific CSS from the
-- template builder (FH.templates.for_carrier returns it as custom_css) is
-- appended by setup after this text.
function FH.css.build(_spec)
    return FH.css.base("")
end

-- The CSS written to a shareable note type's custom_header_css: the same rules,
-- scoped under .fh-share.
function FH.css.share(_spec)
    return FH.css.base(".fh-share")
end
