-- Windows fájlválasztó: Ctrl+O bármikor; a nyitóképernyőről a panel.lua hívja.
package.path = mp.command_native({ "expand-path", "~~home/script-modules/?.lua" }) .. ";" .. package.path
local T = require("nyelv").t
local busy = false

local PS = [[
[Console]::OutputEncoding = [Text.Encoding]::UTF8
Add-Type -AssemblyName System.Windows.Forms
$owner = New-Object System.Windows.Forms.Form -Property @{ TopMost = $true; ShowInTaskbar = $false }
$d = New-Object System.Windows.Forms.OpenFileDialog
$d.Title = 'Video megnyitasa'
$d.Filter = 'Video|*.mkv;*.mp4;*.avi;*.mov;*.webm;*.m4v;*.ts;*.m2ts;*.mpg;*.mpeg;*.wmv;*.flv;*.vob;*.ogv;*.3gp|Minden fajl|*.*'
$d.Multiselect = [bool]$multi
if ($d.ShowDialog($owner) -eq 'OK') { [Console]::Write($d.FileNames -join [char]10) }
]]

local function open(add)
    if busy then return end
    busy = true
    mp.command_native_async({
        name = "subprocess",
        args = { "powershell", "-NoProfile", "-STA", "-WindowStyle", "Hidden", "-Command", (add and "$multi = $true; " or "")
            .. PS:gsub("Video megnyitasa", T"Video megnyitasa"):gsub("Minden fajl", T"Minden fajl") },
        capture_stdout = true,
        playback_only = false,
    }, function(ok, res)
        busy = false
        local out = ok and res.stdout and res.stdout:gsub("^\239\187\191", "") or ""
        for path in out:gmatch("[^\r\n]+") do
            mp.commandv("loadfile", path, add and "append-play" or "replace")
            if not add then mp.set_property_native("pause", false) end
        end
    end)
end

mp.add_key_binding(nil, "open", function() open(false) end)
mp.add_key_binding(nil, "add", function() open(true) end)
