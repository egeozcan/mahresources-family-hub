-- The hub (lane C): the index and upcoming pages, quick add, browse, and the
-- sidebar block.
--
-- Contract with init (src/90-init.lua):
--
--   FH.hub.register()
--     Called from init(). Registers mah.page("index", ...) and the context page
--     "upcoming", and mah.inject("sidebar_top", ...). It reads the setup cache
--     with FH.core.taxonomy() and the date rules from FH.RULES.

FH.hub = FH.hub or {}

function FH.hub.register()
end
