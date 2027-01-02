-- Family Hub: a mahresources plugin that provisions a household taxonomy
-- (group categories, note types, resource categories, relation types, tags and
-- saved queries), gives each carrier a template set, and serves an overview hub.
--
-- This file is generated from src/*.lua by scripts/build.sh. Top-level code in
-- every source file must be pure: the host runs plugin.lua once at discovery
-- and again at load, and the two manifests must match. All module state lives in
-- the FH table, because the plugin VM caps locals per function and upvalues.

plugin = {
    name = "family-hub",
    label = "Family hub",
    version = "0.4.0",
    description = "Household taxonomy, templates and an overview hub for family notes, documents and plans",
    api_version = 1,
    capabilities = { "db:read", "db:write", "kv", "api", "pages", "render", "inject" },
    -- What the hub can do without: reading with an AI, a recipe from its link, and "Read into the Family hub" at a file.
    -- Each is asked for before it is used, since it is nil until an administrator has allowed it. Older hosts ignore this.
    optional_capabilities = { "agent", "http", "actions" },
    settings = {
        {
            name = "auto_categorize_photos",
            type = "boolean",
            label = "Auto-categorize photos",
            default = false,
        },
        -- No secret: it names the household's own client at Google to the browser. Without it there is no button for Google Tasks.
        {
            name = "google_client_id",
            type = "string",
            label = "Google client ID, to send recipes to Google Tasks (see the README)",
        },
    },
}

FH = FH or {}

-- Constants. The currency and the zone are code-level on purpose: they feed the
-- generated templates (money formatting, the `tz=` of the built-in age format),
-- so changing them means editing this file and re-running setup.
FH.NAME = "family-hub"
FH.VERSION = "0.4.0"
FH.CURRENCY = "EUR"
FH.TZ = "Europe/Berlin"

-- Shape version of what setup stores in kv. Bump when cfg_taxonomy changes shape.
FH.TAXONOMY_VERSION = 1

-- Names of the host entities setup reads or writes. Kept in one place so a
-- typo cannot split the plugin and its tests.
FH.KV_TAXONOMY = "cfg_taxonomy"
FH.KV_LEDGER = "ledger"
FH.TOO_OLD = "this mahresources is too old; update it first"
