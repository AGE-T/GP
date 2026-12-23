# TMDB data and posters for the library (called by scripts/filmtar.lua).
# ASCII only: Windows PowerShell 5.1 would misread UTF-8 without a BOM.
# Input: JSON list of { id, kind = movie|tv, title, year, seasons }.
# With -Search: { kind, query } in, <Out>\talalatok.json out, for picking a title by hand.
# Output: <Out>\<id>.json and <Out>\<id>.bgra; prints one status word.
param([string]$Request, [string]$Out, [string]$KeyFile, [switch]$Search,
      [string]$Api = 'https://api.themoviedb.org/3', [string]$Img = 'https://image.tmdb.org/t/p/w342')

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
Add-Type -AssemblyName System.Drawing
$W, $H = 300, 450
$utf8 = New-Object Text.UTF8Encoding $false

$key = ([IO.File]::ReadAllText($KeyFile) -replace '[^\x21-\x7E]', '')
if (-not $key) { 'nokey'; exit }
# A long token goes into a header, the short v3 key is a query parameter.
$headers = @{ Accept = 'application/json' }
$suffix = ''
if ($key.Length -gt 40) { $headers.Authorization = "Bearer $key" } else { $suffix = '&api_key=' + [Uri]::EscapeDataString($key) }

function Get-Tmdb([string]$path, [string]$query) {
    for ($try = 0; ; $try++) {
        try { return Invoke-RestMethod -Uri "$Api/${path}?$query$suffix" -Headers $headers -TimeoutSec 15 }
        catch {
            $code = 0
            if ($_.Exception.Response) { $code = [int]$_.Exception.Response.StatusCode }
            if ($code -eq 401) { throw 'badkey' }
            if ($code -eq 404) { return $null }
            if ($try -ge 2) { throw 'network' }
            Start-Sleep -Seconds (1 + 2 * $try)
        }
    }
}

function Get-Norm([string]$s) { return ($s.ToLowerInvariant() -replace '[^\p{L}\p{Nd}]', '') }

# Best hit, or nothing: a missing cover is better than a wrong one.
function Find-Match($item) {
    $q = 'language=en-US&include_adult=false&query=' + [Uri]::EscapeDataString($item.title)
    $res = @((Get-Tmdb "search/$($item.kind)" $q).results)
    $want = Get-Norm $item.title
    $best = $null; $bestScore = 0
    foreach ($r in $res) {
        if (-not $r) { continue }
        if ($item.kind -eq 'movie') { $names = $r.title, $r.original_title; $date = $r.release_date }
        else { $names = $r.name, $r.original_name; $date = $r.first_air_date }
        $year = 0
        if ("$date" -match '^(\d{4})') { $year = [int]$Matches[1] }
        $score = 0
        foreach ($n in $names) {
            $g = Get-Norm "$n"
            if (-not $g) { continue }
            if ($g -eq $want) { $score = [Math]::Max($score, 4) }
            elseif ($want.Length -ge 5 -and $g.Length -ge 5 -and ($g.Contains($want) -or $want.Contains($g))) { $score = [Math]::Max($score, 1) }
        }
        if ($score -eq 0) { continue }
        if ($item.year) {
            $gap = [Math]::Abs($year - [int]$item.year)
            if ($gap -eq 0) { $score += 3 } elseif ($gap -eq 1) { $score += 2 }
            elseif ($item.kind -eq 'movie') { continue }
        } elseif ($score -lt 4) { continue }
        # Results come by popularity, so the first one wins a tie.
        if ($score -gt $bestScore) { $best = $r; $bestScore = $score }
    }
    return $best
}

function Save-Poster([string]$posterPath, [string]$file) {
    $bytes = (Invoke-WebRequest -Uri "$Img$posterPath" -UseBasicParsing -TimeoutSec 20).Content
    $ms = New-Object IO.MemoryStream (, [byte[]]$bytes)
    $src = [Drawing.Image]::FromStream($ms)
    $bmp = New-Object Drawing.Bitmap $W, $H, ([Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [Drawing.Graphics]::FromImage($bmp)
    try {
        $g.InterpolationMode = 'HighQualityBicubic'
        $g.PixelOffsetMode = 'HighQuality'
        # Fill the 2:3 frame, cropping the overhang.
        $k = [Math]::Max($W / $src.Width, $H / $src.Height)
        $w2 = $src.Width * $k; $h2 = $src.Height * $k
        $g.Clear([Drawing.Color]::Black)
        $g.DrawImage($src, [single](($W - $w2) / 2), [single](($H - $h2) / 2), [single]$w2, [single]$h2)
        $rect = New-Object Drawing.Rectangle 0, 0, $W, $H
        $d = $bmp.LockBits($rect, 'ReadOnly', 'Format32bppArgb')
        $raw = New-Object byte[] ($W * $H * 4)
        [Runtime.InteropServices.Marshal]::Copy($d.Scan0, $raw, 0, $raw.Length)
        $bmp.UnlockBits($d)
        for ($i = 3; $i -lt $raw.Length; $i += 4) { $raw[$i] = 255 }
        [IO.File]::WriteAllBytes($file, $raw)
    } finally { $g.Dispose(); $bmp.Dispose(); $src.Dispose(); $ms.Dispose() }
}

function Save-Item($item) {
    $o = [ordered]@{ found = $false; time = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() }
    # An id chosen by hand or found earlier is kept.
    $hit = if ($item.tmdb) { [pscustomobject]@{ id = $item.tmdb } } else { Find-Match $item }
    if ($item.manual) { $o.manual = $true }
    $hu = $null
    if ($hit) {
        $path = "$($item.kind)/$($hit.id)"
        $hu = Get-Tmdb $path 'language=hu-HU'
    }
    if ($hu) {
        $en = Get-Tmdb $path 'language=en-US'
        $o.found = $true
        $o.tmdb = $hit.id
        if ($item.kind -eq 'movie') { $o.title = $hu.title; $date = $hu.release_date; $o.runtime = $hu.runtime }
        else { $o.title = $hu.name; $date = $hu.first_air_date }
        if ("$date" -match '^(\d{4})') { $o.year = [int]$Matches[1] }
        $o.overview = if ($hu.overview) { $hu.overview } else { $en.overview }
        $o.genres = (@($hu.genres | ForEach-Object { $_.name }) | Select-Object -First 3) -join ', '
        if ($hu.vote_count -ge 10) { $o.rating = [Math]::Round([double]$hu.vote_average, 1) }
        if ($item.kind -eq 'tv') {
            $o.seasons = [ordered]@{}
            foreach ($s in @($item.seasons)) {
                $a = Get-Tmdb "$path/season/$s" 'language=hu-HU'
                $b = Get-Tmdb "$path/season/$s" 'language=en-US'
                $names = [ordered]@{}
                foreach ($e in @($b.episodes)) { if ($e) { $names["$($e.episode_number)"] = $e.name } }
                foreach ($e in @($a.episodes)) {
                    # Untranslated episodes come back as "3. epizod"; keep the English title then.
                    if ($e -and $e.name -and $e.name -notmatch '^\d+\.\s*\S+$') { $names["$($e.episode_number)"] = $e.name }
                }
                $o.seasons["$s"] = $names
            }
        }
        $poster = if ($hu.poster_path) { $hu.poster_path } else { $en.poster_path }
        if ($poster) {
            try { Save-Poster $poster (Join-Path $Out "$($item.id).bgra"); $o.poster = $true } catch { $o.poster = $false }
        }
    }
    [IO.File]::WriteAllText((Join-Path $Out "$($item.id).json"), ($o | ConvertTo-Json -Depth 6 -Compress), $utf8)
}

try {
    $list = [IO.File]::ReadAllText($Request) | ConvertFrom-Json
    if ($Search) {
        $res = @((Get-Tmdb "search/$($list.kind)" ('language=hu-HU&include_adult=false&query=' + [Uri]::EscapeDataString($list.query))).results)
        $found = @(foreach ($r in $res) {
            if (-not $r) { continue }
            if ($list.kind -eq 'movie') { $t = $r.title; $n = $r.original_title; $d = $r.release_date } else { $t = $r.name; $n = $r.original_name; $d = $r.first_air_date }
            $y = if ("$d" -match '^(\d{4})') { [int]$Matches[1] } else { 0 }
            [ordered]@{ id = $r.id; title = "$t"; original = "$n"; year = $y; overview = "$($r.overview)" }
        })
        [IO.File]::WriteAllText((Join-Path $Out 'talalatok.json'), (@{ results = $found } | ConvertTo-Json -Depth 4 -Compress), $utf8)
    } else {
        foreach ($item in @($list)) { Save-Item $item }
    }
    'ok'
} catch {
    # Never print the exception itself: the address may contain the key.
    if ($_.Exception.Message -in 'badkey', 'network') { $_.Exception.Message } else { 'error' }
}
