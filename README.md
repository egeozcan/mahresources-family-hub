# mahresources-family-hub

A [mahresources](https://github.com/egeozcan/mahresources) plugin that sets up an instance for organizing a household.

The plugin creates 23 categories, note types and resource categories (people,
home, vehicles, contracts, recipes, receipts and so on), their schemas, layouts
and styles, a few relation types and tags, and a set of saved queries. Setup is
idempotent: it never overwrites a field an operator has edited.

## Install

Install from the git URL in the plugin manager, enable the plugin, then run
setup as an administrator:

    POST /v1/plugins/family-hub/api/setup

`GET /v1/plugins/family-hub/api/status` reports whether setup has run and whether
the host is recent enough. `POST .../api/reset` restores plugin-managed fields.

## Develop

`plugin.lua` is built from `src/*.lua`; never edit it by hand.

    sh scripts/build.sh           # rebuild plugin.lua
    sh scripts/build.sh --check   # fail when plugin.lua is stale
    luacheck plugin.lua src tests/lua
    sh scripts/test-lua.sh        # Lua unit tests (any Lua 5.1 or newer)
    sh scripts/check-privacy.sh
    npm install && npx playwright test    # end-to-end

The end-to-end specs start their own ephemeral mahresources. Set
`MAHRESOURCES_BIN` (and `MAHRESOURCES_CWD` for a binary that needs its
working directory), and `FH_TEST_PG_CONTAINER` to run on Postgres. See
`docs/architecture.md` for the internals.

## License

AGPL, see LICENSE.
