-- FH.recipe_page: a recipe out of the HTML of a web page, in the shapes that sites write it, and the text of a page that
-- has none.
local H = dofile("tests/lua/harness.lua")
H.load_plugin()
local host = dofile("tests/lua/fakehost.lua").new()
_G.mah = host.mah

local eq, truthy, falsy = H.eq, H.truthy, H.falsy
local P = FH.recipe_page

local function page(json, more)
  return '<!DOCTYPE html><html><head><title>Lentil soup &amp; more</title><script type="application/ld+json">' .. json .. "</script></head><body>" .. (more or "") .. "</body></html>"
end
local function lines(recipe) return table.concat(recipe and recipe.lines or {}, " | ") end

do -- as most sites have it
  local got = P.read(page([=[{"@context":"https://schema.org","@type":"Recipe","name":"Lentil soup","recipeYield":"4 servings","prepTime":"PT15M","cookTime":"PT1H","totalTime":"PT1H15M",
    "recipeCategory":"Main Course","recipeIngredient":["200 g red lentils","2 carrots","1 onion, chopped"],
    "recipeInstructions":[{"@type":"HowToStep","text":"Chop the onion."},{"@type":"HowToStep","name":"Cook","text":"Cook it all for an hour."}]}]=]), "https://example.org/soup")
  local r = got.recipe
  eq(r.title, "Lentil soup", "the name")
  eq(lines(r), "200 g red lentils | 2 carrots | 1 onion, chopped", "the ingredients, one per line")
  eq(r.servings, 4, "for how many")
  eq(r.prep_minutes .. " " .. r.cook_minutes, "15 60", "the times")
  eq(r.course, "main", "what it is")
  eq(r.steps, "1. Chop the onion.\n2. Cook it all for an hour.", "the steps")
  eq(r.website, "https://example.org/soup", "and where it is from")
  eq(r.kind .. r.n, "recipe1", "as an entry like that of an AI")
  eq(#got.also, 0, "")
  eq(got.text, nil, "no text, since nobody has to read it")
end

do -- in a graph, with a type in a list, sections, and other things beside it
  local r = P.read(page([=[{"@context":"https://schema.org","@graph":[{"@type":"WebPage","name":"A page"},{"@type":["Recipe","NewsArticle"],"name":"Pie","recipeYield":["6","6 servings"],
    "recipeIngredient":["100 g butter","100 g butter","1 egg"],"recipeInstructions":[
      {"@type":"HowToSection","name":"For the dough:","itemListElement":[{"@type":"HowToStep","text":"Mix."},{"@type":"HowToStep","text":"Chill."}]},
      {"@type":"HowToSection","name":"For the filling","itemListElement":[{"@type":"HowToStep","text":"Fill it."}]}]}]}]=])).recipe
  eq(r.title .. r.servings, "Pie6", "")
  eq(lines(r), "100 g butter | 100 g butter | 1 egg", "butter for the dough and butter for the tin stay two")
  eq(r.steps, "For the dough:\n\n1. Mix.\n2. Chill.\n\nFor the filling:\n\n1. Fill it.", "with a line above each part")
end

do -- a list at the root, one recipe behind another thing, and a second recipe
  local got = P.read(page([=[[{"@type":"BreadcrumbList","itemListElement":[{"@type":"ListItem","name":"Home"}]},
    {"@type":"Recipe","name":"Only a name"},
    {"@type":"Recipe","name":"Sausages","recipeIngredient":"4 sausages\n1 tbsp oil","recipeInstructions":"Fry them.","recipeYield":2},
    {"@type":"Recipe","name":"Potato salad","recipeIngredient":["1 kg potatoes"]}]]=]))
  eq(got.recipe.title, "Sausages", "the first that has ingredients")
  eq(lines(got.recipe), "4 sausages | 1 tbsp oil", "also as one text")
  eq(got.recipe.steps, "Fry them.", "a single step has no number")
  eq(got.recipe.servings, 2, "")
  eq(table.concat(got.also, ","), "Potato salad", "and what else is on it")
  local list = P.read(page([=[{"@type":"ItemList","itemListElement":[{"@type":"ListItem","item":{"@type":"http://schema.org/Recipe","name":"Stew","recipeIngredient":["1 kg beef"]}}]}]=]))
  eq(list.recipe.title, "Stew", "one that is an item of a list")
  local main = P.read(page([=[{"@type":"WebPage","mainEntity":{"@type":"Recipe","name":"Stew","ingredients":["1 kg beef"]}}]=]))
  eq(lines(main.recipe), "1 kg beef", "and under the old name of the ingredients")
end

do -- several scripts, and one that is no JSON at all
  local html = '<script>var a = "ld+json";</script><script type="application/ld+json">{ broken</script><SCRIPT id="x" TYPE=\'application/ld+json\' class="y">{"@type":"Recipe","name":"Rice","recipeIngredient":["1 cup rice"]}</SCRIPT>'
  eq(P.read(html).recipe.title, "Rice", "what cannot be read is passed over")
  eq(P.read('<script type="application/ld+json">{"@type":"Recipe","name":"Rice","recipeIngredient":["1 cup rice"]}').recipe.title, "Rice", "a page that was cut off")
end

do -- broken JSON that can be mended
  local function name(json) local got = P.read(page(json)).recipe return got and got.title end
  eq(name('{"@type":"Recipe","name":"Rice\n and peas","recipeIngredient":["1 cup rice",],}'), "Rice and peas", "a line end in a text, and a comma too many")
  eq(name('<!-- {"@type":"Recipe","name":"Rice","recipeIngredient":["1 cup rice"]} -->'), "Rice", "in a comment")
  eq(name('//<![CDATA[\n{"@type":"Recipe","name":"Rice","recipeIngredient":["1 cup rice"]}\n//]]>'), "Rice", "in CDATA")
  eq(name('{&quot;@type&quot;:&quot;Recipe&quot;,&quot;name&quot;:&quot;Rice&quot;,&quot;recipeIngredient&quot;:[&quot;1 cup rice&quot;]}'), "Rice", "in entities")
  eq(name('{"@type":"Recipe","name":"Rice","recipeIngredient":["1 cup rice"]};'), "Rice", "with a semicolon")
  eq(name('{"@type":"Recipe","name":'), nil, "and one that cannot")
end

do -- text inside the values
  local evil = [[&amp;amp;#9;1;property path='x' default='&amp;amp;#6;0;img src=x onerror=y&amp;amp;#6;2;' raw='true'&amp;amp;#9;3;]]
  local bad = P.read(page('{"@type":"Recipe","name":"Soup ' .. evil .. '","recipeIngredient":["' .. evil .. '"],"recipeInstructions":["Stir.","' .. evil .. '"]}')).recipe
  falsy((bad.title .. bad.lines[1] .. bad.steps):find("&#?%w+;"), "no sign of a page becomes a bracket again")
  truthy(bad.steps:find("& #9;1;property", 1, true), "it stands there as text")
  local r = P.read(page([=[{"@type":"Recipe","name":"K&auml;sesp\u00e4tzle &amp; Salat","recipeIngredient":["1 &frac12; cups <b>flour</b>","&bull; 2 eggs","- 100&nbsp;g cheese","&#189; onion","&#x27;salt&#x27;","  "],
    "recipeInstructions":"<p>1. Mix &amp;amp; rest.</p><p>2. Cook.</p>"}]=])).recipe
  eq(r.title, "K\195\164sesp\195\164tzle & Salat", "entities, by name and by number")
  eq(lines(r), "1 \194\189 cups flour | 2 eggs | 100 g cheese | \194\189 onion | 'salt'", "without tags and bullets")
  eq(r.steps, "1. Mix & rest.\n2. Cook.", "paragraphs are steps, and numbers do not come twice")
end

do -- times and numbers
  local function times(prep, cook, total)
    local function field(name, v) return v and ',"' .. name .. '":' .. (type(v) == "number" and v or '"' .. v .. '"') or "" end
    local r = P.read(page('{"@type":"Recipe","name":"x","recipeIngredient":["1 egg"]' .. field("prepTime", prep) .. field("cookTime", cook) .. field("totalTime", total) .. "}")).recipe
    return tostring(r.prep_minutes) .. " " .. tostring(r.cook_minutes)
  end
  eq(times("PT90M", "PT1H30M"), "90 90", "")
  eq(times("P0DT0H20M0S", "PT5400S"), "20 90", "with days and with seconds")
  eq(times("P0Y0M0DT0H35M0.000S", "PT1.5H"), "35 90", "a month is no minute")
  eq(times("15 minutes", "1 hr 20 min"), "15 80", "in words")
  eq(times("10 Min.", "2 Std."), "10 120", "in German")
  eq(times(20, "45"), "20 45", "a bare number")
  eq(times("PT10M", nil, "PT40M"), "10 30", "the time to cook is the rest of the whole")
  eq(times("PT0M", "", "P"), "nil nil", "nothing")
  local function many(yield)
    local r = P.read(page('{"@type":"Recipe","name":"x","recipeIngredient":["1 egg"],"recipeYield":' .. yield .. "}")).recipe
    return tostring(r.servings) .. (r.steps and " " .. r.steps or "")
  end
  eq(many('"Serves 4"'), "4", "")
  eq(many('"4-6 servings"'), "4", "the amounts are those for the smaller number")
  eq(many('"4 to 6 people"'), "4", "")
  eq(many('"4 Portionen"'), "4", "")
  eq(many('"F\195\188r 4 Personen"'), "4", "")
  eq(many('{"@type":"QuantitativeValue","value":8}'), "8", "")
  eq(many('["12 cookies","12"]'), "12", "a plain number beside it counts")
  eq(many('"24 cookies"'), "nil Makes: 24 cookies", "cookies are not people, and are not lost")
  eq(many('""'), "nil", "")
  local function course(category) return P.read(page('{"@type":"Recipe","name":"x","recipeIngredient":["1 egg"],"recipeCategory":' .. category .. "}")).recipe.course end
  eq(course('["Quick","Dessert"]'), "dessert", "")
  eq(course('"Hauptgericht"'), "main", "")
  eq(course('"Kuchen"'), "baking", "")
  eq(course('"Side Dish"'), "side", "")
  eq(course('"Vegan"'), nil, "what the hub has no word for")
end

do -- what a page should not say
  local r = P.read(page([=[{"@type":"Recipe","name":"[plugin:x] <img src=x onerror=y>","recipeYield":99999999,"recipeIngredient":["[meta path=x]","&lt;script&gt;alert(1)&lt;/script&gt;",{"name":"1 egg"},{"x":{}}],"recipeInstructions":{"a":1}}]=]), "javascript:alert(1)").recipe
  falsy(FH.json.encode(r):find("[<>]"), "no HTML")
  falsy(r.title:find("[%[%]]"), "no shortcode in the name")
  falsy(lines(r):find("[%[%]]"), "nor in a line")
  eq(r.lines[#r.lines], "1 egg", "a line that is a table")
  eq(r.website, nil, "no link that is a script")
  eq(r.servings, nil, "no number that is none")
  eq(#P.read(page('{"@type":"Recipe","name":"x","recipeIngredient":[' .. ('"2 eggs",'):rep(5000) .. '"1 egg"]}')).recipe.lines, FH.read.LINES, "no endless list")
  eq(P.read(page(("["):rep(500) .. ("]"):rep(500))).recipe, nil, "nor a deep one")
end

do -- a page without it: its text, for an AI
  local got = P.read([=[<html><head><title>Grandma's stew &amp; co</title><style>p{}</style></head><body><nav><a href="/">Home</a></nav><!-- a comment <p>no</p> -->
    <h1>Stew</h1><p>For <b>four</b> people:</p><ul><li>1 kg beef</li><li>2&nbsp;onions</li></ul><script>alert("no")</script><table><tr><td>Salt</td><td>1 tsp</td></tr></table>
    <p>3 < 4 [meta]</p><footer>Imprint</footer></body></html>]=])
  eq(got.recipe, nil, "")
  eq(got.title, "Grandma's stew & co", "what the page is called")
  eq(got.text, "Grandma's stew & co\nStew\nFor four people:\n1 kg beef\n2 onions\nSalt 1 tsp\n3 \226\128\185 4 (meta)", "its words, without the menu and the scripts")
  truthy(FH.util.ulen(P.read("<p>" .. ("word "):rep(100000) .. "</p>").text) <= P.TEXT, "of a long page the first part")
  eq(P.read(("<p>1 egg</p>"):rep(20000)).text:sub(1, 14), "1 egg\n1 egg\n1 ", "a page of many pieces")
  eq(P.read("").text, "", "an empty page")
  eq(P.read("<script>").text, "", "one that is only the beginning of a script")
  eq(P.read(page('{"@type":"Recipe","name":"Only a name"}', "<p>1 egg</p>")).text, "Lentil soup & more\n1 egg", "a recipe without ingredients is none")
end

do -- fetching
  host.pages["https://example.org/a"] = { body = "<p>a</p>" }
  host.pages["https://example.org/slow"] = { body = "<p>slow</p>", seconds = 6 }
  host.pages["https://example.org/late"] = { body = "<p>late</p>", seconds = 5 }
  host.pages["https://example.org/big"] = { body = ("x"):rep(P.BYTES + 1) }
  host.pages["https://example.org/cut"] = { body = "x", truncated = true }
  host.pages["https://example.org/file"] = { body = "x", headers = { ["content-type"] = "application/pdf" } }
  host.pages["https://example.org/shut"] = { status_code = 403 }
  host.pages["https://example.org/gone"] = { error = "connection refused to 127.0.0.1" }
  host.pages["https://example.org/old"] = { body = "<p>Gem\252se \150 \189</p>", headers = { ["content-type"] = "text/html; charset=ISO-8859-1" } }
  local function one(link) return P.fetch({ link })[link] end
  eq(one("https://example.org/a").html, "<p>a</p>", "a page")
  eq(one("https://example.org/big").error, "That page is too large to look into.", "")
  eq(one("https://example.org/cut").error, "That page is too large to look into.", "")
  eq(one("https://example.org/file").error, "That is a file and no page.", "")
  eq(one("https://example.org/shut").error, "The page does not let the hub in.", "")
  eq(one("https://example.org/none").error, "There is no page at that address.", "")
  eq(one("https://example.org/gone").error, "The page did not answer.", "without what the network said")
  eq(one("javascript:alert(1)").error, "That is no web address.", "")
  eq(one("https://example.org/old").html, "<p>Gem\195\188se \226\128\147 \194\189</p>", "a page in Latin-1")
  host.asked = {}
  local got = P.fetch({ "https://example.org/slow", "https://example.org/a", "https://example.org/late", "https://example.org/none" })
  eq(#host.asked, 3, "three links at most")
  eq(host.asked[1].timeout .. " " .. host.asked[2].timeout, "8 2", "which share eight seconds")
  eq(got["https://example.org/late"].error, "The page did not answer.", "what does not answer in what is left")
  eq(got["https://example.org/none"].error, "There was no time left for this one.", "is told")
end

-- A page that says it has a recipe twenty thousand times is work, and no recipe.
do
  local sub, looked = string.sub, 0
  rawset(string, "sub", function(...)
    looked = looked + 1
    return sub(...)
  end)
  P.read(("ld+json"):rep(20000), "https://example.org/x")
  rawset(string, "sub", sub)
  truthy(looked < 2000, "it is not looked at twenty thousand times: " .. looked)
  local json = '<script type="application/ld+json">%s</script>'
  local recipe = json:format('{"@type":"Recipe","name":"Rice","recipeIngredient":["1 cup rice"]}')
  eq(P.read(json:format("[" .. ("1,"):rep(P.JSON / 2) .. "1]") .. recipe).recipe.title, "Rice", "a heap of numbers is passed over, and what stands behind it is read")
  eq(P.read(json:format("[" .. ("1,"):rep(P.JSON / 2 - 20) .. "1]") .. recipe).recipe, nil, "all of it together has a limit")
end

do -- a page that somebody has made to hold the hub up: a time with a thousand digits, each tried from each place
  local match, longest = string.match, 0
  rawset(string, "match", function(text, pattern, ...)
    if pattern:sub(1, 12) == "(%d+%.?%d*)%" then longest = math.max(longest, #text) end
    return match(text, pattern, ...)
  end)
  local made = '<script type="application/ld+json">{"@type":"Recipe","name":"Rice","recipeIngredient":["1 cup rice"],"cookTime":"PT20M","prepTime":"%s"}</script>'
  local recipe = P.read(made:format("PT" .. ("1"):rep(1300)), "https://example.org/x").recipe
  rawset(string, "match", match)
  truthy(longest <= 100, "no pattern is tried on all of it: " .. longest)
  eq(recipe.title .. tostring(recipe.cook_minutes) .. tostring(recipe.prep_minutes), "Rice20nil", "the rest of the recipe is read")
end

do -- the same with a run of spaces, which a pattern for the end of a text begins anew at each of them, and with five thousand steps
  -- (Decoded already: the decoder of these tests is none for texts of this length, and that of the host is not in Lua.)
  local decode, node = mah.json.decode, nil
  mah.json.decode = function() return node end
  local function read(ingredient, steps)
    node = { ["@type"] = "Recipe", name = "Rice", recipeIngredient = { ingredient }, recipeInstructions = steps }
    return P.read('<script type="application/ld+json">{}</script>', "https://example.org/x").recipe
  end
  local before = os.clock()
  local recipe = read("1 cup" .. (" "):rep(20000) .. "rice", ("<p>a"):rep(10000))
  truthy(os.clock() - before < 5, "all of it is read in no time")
  eq(recipe.title, "Rice", "")
  local many = {}
  for i = 1, 5000 do many[i] = "a" end
  recipe = read("1 cup rice", many)
  mah.json.decode = decode
  eq(recipe.lines[1], "1 cup rice", "")
  local _, steps = recipe.steps:gsub("%d+%. a", "")
  truthy(steps > 100 and steps <= P.LINES, "as many steps as a recipe may have: " .. steps)
  eq("[" .. FH.util.trim(" \t\n a  b \r\n") .. FH.util.trim("  ") .. FH.util.trim(nil) .. FH.util.trim(7) .. "]", "[a  b7]", "")
end

H.finish()
