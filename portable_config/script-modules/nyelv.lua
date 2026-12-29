-- A felület nyelve, egy helyen: a panel, a filmtár, a jobbklikkes menü és az üzenetek
-- mind innen veszik a szöveget. A kulcs maga a magyar szöveg; ami nincs a szótárban, az
-- változatlanul jelenik meg. Új nyelvhez elég egy új táblát hozzáadni.
local M = { LIST = { { "hu", "Magyar" }, { "en", "English" } } }
local STORE = mp.command_native({ "expand-path", "~~home/nyelv.txt" })
local PROP = "user-data/nyelv"

local WORDS = { en = {
    -- Beállítások
    ["Beállítások"] = "Settings", ["Lista"] = "List", ["Nyelv"] = "Language",
    ["Képminőség"] = "Picture quality",
    ["Kikapcsolva"] = "Off", ["Takarékos"] = "Economy", ["Kiegyensúlyozott"] = "Balanced",
    ["Szép"] = "High", ["Legszebb"] = "Best",
    ["Eredeti kép, RTX-javítás nélkül"] = "Original picture, no RTX enhancement",
    ["Enyhe javítás, alig terheli a videókártyát"] = "Light enhancement, very little GPU load",
    ["Szebb kép, mérsékelt terheléssel"] = "Better picture, moderate GPU load",
    ["Éles, tiszta kép"] = "Sharp, clean picture",
    ["A legjobb képminőség, nagyobb terheléssel"] = "Best picture quality, higher GPU load",
    ["Tartalék mód: az illesztőprogram skálázza a képet"] = "Fallback mode: the driver scales the picture",
    ["Az RTX-javítás hibára futott, eredeti kép látszik"] = "RTX enhancement failed, showing the original picture",
    ["Kitöltés"] = "Fill screen", ["Ki"] = "Off", ["Okos"] = "Smart", ["Teljes"] = "Full",
    ["A teljes képkocka látszik, a beégetett fekete sávokkal"] = "Shows the whole frame with its built-in black bars",
    ["Eltünteti a beégetett fekete sávokat, a képből alig vág"] = "Removes built-in black bars, crops very little",
    ["Teljes képernyőn sáv sosem marad, de a kép széle lelóghat"] = "No bars in fullscreen, but the edges may be cut off",
    ["Éjszakai hang"] = "Night sound",
    ["Érthetőbb párbeszéd, halkabb robbanások"] = "Clearer dialogue, quieter explosions",
    ["Eredeti hang, a teljes hangerő-különbséggel"] = "Original sound with its full dynamic range",
    ["Húzz ide egy videót, vagy kattints a megnyitáshoz"] = "Drop a video here, or click to open one",
    ["Lista bezárása videó indításakor"] = "Close the list when a video starts",
    ["Kattintás után a lista eltűnik"] = "The list disappears after a click",
    ["A lista nyitva marad, a videó mögötte indul el"] = "The list stays open, the video starts behind it",
    -- Lejátszási lista, nyitóképernyő
    ["Lejátszási lista"] = "Playlist", ["Lejátszási lista  %d / %d"] = "Playlist  %d / %d",
    ["Korábbi videók"] = "Recent videos", ["nem elérhető"] = "not available",
    ["Itt jelennek meg a megnézett videóid"] = "Videos you have watched appear here",
    ["A lista üres – adj hozzá videókat"] = "The list is empty – add some videos",
    ["Videó megnyitása"] = "Open video", ["Videók hozzáadása"] = "Add videos", ["Filmtár"] = "Library",
    -- Filmtár
    ["Folytatás"] = "Continue", ["Filmek"] = "Movies", ["Sorozatok"] = "Series", ["Egyéb"] = "Other",
    ["Folytatás  "] = "Resume  ", ["Elölről"] = "From start", ["Lejátszás"] = "Play",
    ["Már láttam"] = "Mark watched", ["Mégsem láttam"] = "Not watched", ["Más borító"] = "Other cover",
    [" perc"] = " min", ["új rész"] = "new", ["%d / %d rész"] = "%d / %d episodes", [" rész"] = " episodes",
    ["Vissza"] = "Back", ["Filmtár mappái"] = "Library folders", ["Melyik ez?   "] = "Which one is it?   ",
    ["„%s”  –  %d találat"] = "“%s”  –  %d found", ["Legújabb"] = "Newest", ["Név szerint"] = "By name",
    ["Évad: láttam"] = "Season watched", ["Évad: nem láttam"] = "Not watched",
    ["Mappa hozzáadása"] = "Add folder", ["TMDB-kulcs"] = "TMDB key", ["Borítók bekapcs."] = "Enable covers",
    ["%d. évad"] = "Season %d", ["%d. rész"] = "Episode %d",
    ["Nem sikerült elérni a TMDB-t"] = "Could not reach TMDB", ["Keresés…"] = "Searching…",
    ["Egyik sem: maradjon borító nélkül"] = "None of these: leave it without a cover",
    ["Nincs magyar leírás"] = "No description",
    ["Add hozzá azokat a mappákat, ahol a filmjeid és sorozataid vannak"] = "Add the folders that hold your movies and series",
    ["Mappák beolvasása…"] = "Reading folders…", ["Nem elérhető: "] = "Not available: ",
    ["A TMDB nem fogadta el a kulcsot. A mappa ikon alatt javíthatod."] = "TMDB rejected the key. You can fix it under the folder icon.",
    ["A borítók letöltése megszakadt. F5: újra"] = "Downloading covers was interrupted. F5: retry",
    ["Borítók és leírások letöltése, még %d cím…"] = "Downloading covers and descriptions, %d titles left…",
    ["Egy pillanat…"] = "One moment…", ["Ha nincs a listán, írd át a címet"] = "Not on the list? Edit the title",
    ["A törlés csak a filmtárból veszi ki a mappát, a videók megmaradnak"] = "Removing only takes the folder out of the library, your videos stay",
    ["%d videó a mappákban, mind szerepel a filmtárban"] = "%d videos in the folders, all of them are in the library",
    ["Kereséshez kezdj el gépelni"] = "Start typing to search",
    ["A filmtár még üres"] = "The library is still empty", ["Nincs találat"] = "Nothing found",
    ["Itt jelennek meg a félbehagyott videóid"] = "Videos you left unfinished appear here",
    ["Itt most nincs semmi"] = "Nothing here right now", ["Mintavideó"] = "Sample video",
    ["Video megnyitasa"] = "Open video", ["Minden fajl"] = "All files",
    -- Üzenetek a kép felett
    ["Főcím átugrása"] = "Skip intro", ["Előzmények átugrása"] = "Skip recap",
    ["Éjszakai hang: "] = "Night sound: ", ["BE"] = "ON", ["KI"] = "OFF", ["Kitöltés: "] = "Fill screen: ",
    ["RTX: KI – a szűrő hibára futott"] = "RTX: OFF – the filter failed",
    ["RTX: BE (%.2f×, %s)"] = "RTX: ON (%.2f×, %s)", ["RTX: KI – "] = "RTX: OFF – ",
    ["tartalék: az illesztőprogram skáláz"] = "fallback: the driver scales", ["minőség: "] = "quality: ",
    ["takarékos"] = "economy", ["kiegyensúlyozott"] = "balanced", ["szép"] = "high", ["legszebb"] = "best",
    ["kikapcsolva"] = "switched off", ["nincs videó"] = "no video", ["a szűrő nem indult el"] = "the filter did not start",
    ["HDR videónál nem fut"] = "not used for HDR video",
    ["a videó eredeti méretben látszik"] = "the video is shown at its original size",
    ["nem kell, a videó kitölti az ablakot"] = "not needed, the video fills the window",
    -- Jobbklikkes menü
    ["Szünet"] = "Pause", ["Hangsáv"] = "Audio track", ["Felirat"] = "Subtitles", ["Fejezetek"] = "Chapters",
    ["Nincs felirat"] = "No subtitles", ["Nagyobb"] = "Larger", ["Kisebb"] = "Smaller",
    ["Később (+0,1 mp)"] = "Later (+0.1 s)", ["Előbb (−0,1 mp)"] = "Earlier (−0.1 s)",
    ["Sebesség"] = "Speed", ["Ismétlés"] = "Repeat", ["Kép"] = "Picture", ["Hang"] = "Sound",
    ["Nagyítás"] = "Zoom", ["Alaphelyzet"] = "Reset", ["Képarány"] = "Aspect ratio", ["Eredeti"] = "Original",
    ["Forgatás jobbra"] = "Rotate right", ["Forgatás balra"] = "Rotate left",
    ["Színátmenetek simítása"] = "Smooth colour gradients", ["Csíkmentesítés"] = "Deinterlace",
    ["Némítás"] = "Mute", ["Hangkimenet"] = "Output device",
    ["Teljes képernyő"] = "Fullscreen", ["Mindig felül"] = "Always on top", ["Képernyőkép"] = "Screenshot",
    ["Lejátszási adatok"] = "Playback info", ["Kilépés"] = "Quit", ["%d. fejezet"] = "Chapter %d",
    ["%d. sáv"] = "Track %d",
} }

local code = "hu"
local listeners = {}

local function valid(c)
    for _, l in ipairs(M.LIST) do if l[1] == c then return true end end
    return false
end

do
    local f = io.open(STORE, "r")
    local c = f and f:read("*l") or nil
    if f then f:close() end
    if c and valid(c) then code = c end
end

function M.t(text)
    local words = WORDS[code]
    return words and words[text] or text
end

function M.code() return code end

-- Bármelyik szkript hívhatja; a többi az mpv közös tulajdonságán át értesül róla.
function M.set(c)
    if not valid(c) or c == code then return end
    local f = io.open(STORE, "w")
    if f then
        f:write(c, "\n")
        f:close()
    end
    mp.set_property_native(PROP, c)
end

function M.on_change(fn) listeners[#listeners + 1] = fn end

if not mp.get_property_native(PROP) then mp.set_property_native(PROP, code) end
mp.observe_property(PROP, "native", function(_, c)
    if not c or not valid(c) or c == code then return end
    code = c
    for _, fn in ipairs(listeners) do fn() end
end)

return M
