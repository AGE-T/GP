<#
  GUINEO PLAYER – fordítás és összeállítás egy lépésben.

  Előfeltétel: Windows 10/11 x64, git, Python 3, Visual Studio 2022 (C++),
  és a kicsomagolt NVIDIA RTX Video SDK 1.1 (külön kell letölteni).

  Példa:  .\build.ps1 -Sdk C:\RTX_Video_SDK
#>
param(
    [Parameter(Mandatory)] [string] $Sdk,                    # az SDK mappája (include, lib, bin)
    [string] $Out   = "$PSScriptRoot\GuineoPlayer",          # ide kerül a kész lejátszó
    [string] $Work  = "$PSScriptRoot\build",                 # fordítási munkamappa (kb. 3 GB)
    [string] $Msys2                                          # meglévő msys64 mappa, ha van
)
$ErrorActionPreference = 'Stop'
$MpvCommit = 'afd386480c'
$Msys2Date = '20261216'
$Msys2Hash = '4fc0648206189b7a97146dcd52ab305e26f64475910d7933f2e905d3d5c2b702'

function Assert-Ok($what) { if ($LASTEXITCODE) { throw "$what sikertelen (kód: $LASTEXITCODE)" } }

$Sdk = (Resolve-Path $Sdk).Path
foreach ($f in 'include\nvsdk_ngx.h', 'lib\Windows\x64\nvsdk_ngx_s.lib', 'bin\Windows\x64\rel\nvngx_vsr.dll') {
    if (-not (Test-Path "$Sdk\$f")) { throw "Hiányzik az SDK-ból: $f" }
}
New-Item -ItemType Directory -Force $Work, $Out | Out-Null
$Work = (Resolve-Path $Work).Path
$Out = (Resolve-Path $Out).Path

# 1. MSYS2 fordítókörnyezet
if (-not $Msys2) {
    $Msys2 = "$Work\msys64"
    if (-not (Test-Path "$Msys2\usr\bin\bash.exe")) {
        Write-Host 'MSYS2 letöltése...'
        $a = "$Work\msys2.tar.xz"
        Invoke-WebRequest "https://repo.msys2.org/distrib/x86_64/msys2-base-x86_64-$Msys2Date.tar.xz" -OutFile $a
        if ((Get-FileHash $a).Hash -ne $Msys2Hash) { throw 'Az MSYS2 ellenőrzőösszege nem egyezik.' }
        & "$env:SystemRoot\System32\tar.exe" -xf $a -C $Work; Assert-Ok 'MSYS2 kicsomagolás'
        Remove-Item $a
    }
}
$env:MSYSTEM = 'UCRT64'
$env:CHERE_INVOKING = '1'
function Invoke-Msys($dir, $cmd) {
    Push-Location $dir
    try { & "$Msys2\usr\bin\bash.exe" -lc $cmd; Assert-Ok $cmd } finally { Pop-Location }
}
Invoke-Msys $Work 'P=mingw-w64-ucrt-x86_64; pacman -Sy --needed --noconfirm --noprogressbar $P-{gcc,meson,ninja,pkgconf,ffmpeg,libplacebo,libass,luajit,lcms2,uchardet,libarchive,zimg,rubberband,shaderc,spirv-cross,libjpeg-turbo}'

# 2. mpv forrás + módosítások
$mpv = "$Work\mpv"
if (-not (Test-Path "$mpv\.git")) {
    git clone --quiet --filter=blob:none --no-checkout https://github.com/mpv-player/mpv.git $mpv; Assert-Ok 'mpv letöltés'
}
git -C $mpv -c core.autocrlf=false checkout --quiet --force $MpvCommit; Assert-Ok 'mpv verzióváltás'
python "$PSScriptRoot\src\patch_mpv.py" $mpv; Assert-Ok 'mpv módosítás'

# 3. mpv fordítás
if (-not (Test-Path "$mpv\out\build.ninja")) {
    Invoke-Msys $mpv 'meson setup out --buildtype=release -Dlua=luajit -Dlibarchive=enabled -Dd3d11=enabled -Dmanpage-build=disabled'
}
Invoke-Msys $mpv 'ninja -C out mpv.exe mpv.com'

# 4. RTX-híd (MSVC, mert az SDK könyvtára azzal készült)
$vs = & "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe" -latest -products * `
    -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if (-not $vs) { throw 'Nem található Visual Studio C++ fordító.' }
$bat = "$Work\bridge.cmd"
@"
@call "$vs\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1
@cd /d "$Work" || exit /b 1
@cl /nologo /utf-8 /O2 /MT /EHsc /DNDEBUG /DWIN32_LEAN_AND_MEAN /I"$Sdk\include" /LD "$PSScriptRoot\src\rtx_bridge.cpp" /Fe:rtx_bridge.dll /link /LIBPATH:"$Sdk\lib\Windows\x64"
"@ | Set-Content $bat -Encoding oem
cmd /c "`"$bat`""; Assert-Ok 'RTX-híd fordítás'

# 5. Összeállítás. A meglévő felhasználói beállításokat nem bántja.
Copy-Item "$mpv\out\mpv.exe" "$Out\GuineoPlayer.exe"
Copy-Item "$mpv\out\mpv.com" "$Out\GuineoPlayer.com"
Copy-Item "$Work\rtx_bridge.dll", "$Sdk\bin\Windows\x64\rel\nvngx_vsr.dll" $Out
Invoke-Msys $Out 'strip GuineoPlayer.exe && ldd GuineoPlayer.exe | grep -i /ucrt64/ | sed -E "s/.*=> (.+) \(0x.*/\1/" | sort -u | while read -r f; do cp -u "$f" .; done'
Copy-Item "$PSScriptRoot\portable_config" $Out -Recurse -Force
Write-Host "Kész: $Out\GuineoPlayer.exe"
