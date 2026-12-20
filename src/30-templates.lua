-- Template generation (lane B).
--
-- Contract with setup (src/20-setup.lua):
--
--   FH.templates.for_carrier(spec, tax) -> table
--     spec  the carrier spec (see src/11-taxonomy.lua)
--     tax   the cfg_taxonomy table (ids of every carrier, tag and relation type)
--     Returns a table whose keys are host template slot field names and whose
--     values are template text, for example custom_header, custom_summary,
--     custom_avatar, custom_hover_card, custom_list_header, custom_panel_summary,
--     custom_mrql_result, custom_detail_footer, custom_sidebar (all kinds) and
--     custom_cell, custom_lightbox (resources). A `_css` companion of any slot is
--     allowed (custom_header_css). Two keys are special: `custom_css` is appended
--     after the base stylesheet FH.css.build(spec), and `custom_header_css` of a
--     shareable note type is appended after FH.css.share(spec). Unknown slot names
--     are ignored and reported by setup. The function is pure: it reads only its
--     arguments, so setup can call it for all 23 carriers in one request.
--
--   FH.templates.register()
--     Called from init(). Registers the plugin shortcodes (mah.shortcode, each
--     with label, description, attrs, examples and notes).

FH.templates = FH.templates or {}

function FH.templates.for_carrier(_spec, _tax)
    return {}
end

function FH.templates.register()
end
