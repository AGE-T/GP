-- Éjszakai hang: a párbeszéd előrébb kerül, a hangos és a halk részek közelebb
-- egymáshoz, így éjjel nem kell a hangerőt állítgatni.
package.path = mp.command_native({ "expand-path", "~~home/script-modules/?.lua" }) .. ";" .. package.path
local T = require("nyelv").t
local LABEL = "@ejszaka"
local STORE = mp.command_native({ "expand-path", "~~home/ejszakai-hang.txt" })
local enabled = false

do
    local f = io.open(STORE, "r")
    if f then
        enabled = f:read("*l") == "be"
        f:close()
    end
end

local SQUEEZE = "acompressor=threshold=%s:ratio=3:attack=15:release=300:makeup=1.7:knee=4:link=maximum,"
    .. "alimiter=limit=%s:attack=5:release=80:level=0"
-- Térhangnál a beszéd szinte mindig a középső csatornában van, a robbanás a többiben.
-- A sztereóvá keverés ezután, az mpv szokásos módján történik.
local SURROUND = "aformat=channel_layouts=5.1,"
    .. "pan=5.1|FL=0.73*FL|FR=0.73*FR|FC=1.45*FC|LFE=0.6*LFE|BL=0.62*BL|BR=0.62*BR,"

local current = nil

local function apply()
    local n = mp.get_property_number("audio-params/channel-count", 0)
    if n == 0 then return end
    local want = enabled and (n > 2 and SURROUND .. SQUEEZE:format("0.1", "0.6") or SQUEEZE:format("0.08", "0.9")) or nil
    if want == current then return end
    if want then
        if not mp.commandv("af", "add", LABEL .. ":lavfi=[" .. want .. "]") then
            mp.msg.warn("Az éjszakai hang nem indult el.")
            want = nil
        end
    else
        mp.commandv("af", "remove", LABEL)
    end
    current = want
end

mp.set_property_native("user-data/ejszaka/be", enabled)
mp.observe_property("audio-params/channel-count", "number", apply)
mp.add_key_binding(nil, "toggle", function()
    enabled = not enabled
    local f = io.open(STORE, "w")
    if f then
        f:write(enabled and "be" or "ki", "\n")
        f:close()
    end
    mp.set_property_native("user-data/ejszaka/be", enabled)
    apply()
    if not mp.get_property_native("user-data/panel/open") then
        mp.osd_message(T"Éjszakai hang: " .. (enabled and T"BE" or T"KI"))
    end
end)
