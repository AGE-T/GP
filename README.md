# GUINEO PLAYER

Minimalista videólejátszó Windowsra, amely az NVIDIA RTX kártya AI-felskálázásával (RTX Video Super Resolution) javítja a képet. Az [mpv](https://mpv.io) lejátszóra épül, és az NVIDIA RTX Video SDK-t használja.

## Funkciók

- **RTX-felskálázás** az ablak vagy a képernyő méretére, 8 és 10 bites videókon. HDR-es vagy a kijelzőnél nagyobb videónál kimarad.
- **Képminőség csúszka**: Kikapcsolva, Takarékos, Kiegyensúlyozott, Szép, Legszebb.
- **Lejátszási lista** a videó felett, nagy, légegérrel is könnyen eltalálható sorokkal. Megnyitáskor a mappa többi videója is felkerül rá.
- **Filmtár**: a megadott mappák minden videója Filmek, Sorozatok és Egyéb füleken, kereséssel. A lista mindig a mappák aktuális tartalma.
- **Borítók és leírások** a TMDB-ről, saját ingyenes kulccsal (Filmtár → mappa ikon → TMDB-kulcs). Kulcs nélkül a filmtár borítók nélkül működik. A címek elmennek a TMDB-nek, a videók nem. *This product uses the TMDB API but is not endorsed or certified by TMDB.*
- **Korábbi videók** a nyitóképernyőről és a lejátszási lista mellől.
- **Azonnali indulás**: az SDK kb. 4-5 másodpercig tölt be a háttérben, a kép közben is megy.
- **Tartalék megoldás**: ha az SDK nem indul el, a driver beépített RTX-felskálázása veszi át.

## Kezelés

| Billentyű | Funkció |
|---|---|
| Ctrl+O | Videó megnyitása |
| H | Filmtár |
| Tab | Lejátszási lista |
| C | Beállítások |
| V | RTX-felskálázás be/ki |
| Szóköz | Lejátszás / szünet |
| F | Teljes képernyő |
| ← / → | Tekerés |

A listában: fel/le, Enter indít, Del kivesz a listáról (a fájlt nem törli), Esc bezár. A lista és a beállítások a vezérlősáv jobb felső sarkából is megnyithatók.

## Telepítés

A repóban **nincs kész program**, csak a forrás és az összeállító szkript, mert az NVIDIA SDK fájljai nem terjeszthetők vele (lásd Licencek).

Kell hozzá:

- Windows 10/11 x64, NVIDIA RTX kártya, friss driver (legalább 550.58)
- PowerShell 7, [git](https://git-scm.com), [Python 3](https://python.org)
- Visual Studio 2022, C++ fejlesztőeszközökkel
- [NVIDIA RTX Video SDK 1.1](https://developer.nvidia.com/rtx-video-sdk/getting-started), kicsomagolva (ingyenes NVIDIA-fiók kell hozzá)
- kb. 3 GB szabad hely

```powershell
git clone https://github.com/AGE-T/GP.git
cd GP
.\build.ps1 -Sdk C:\RTX_Video_SDK
```

A kész lejátszó a `GuineoPlayer` mappába kerül, telepíteni nem kell: indítsd a `GuineoPlayer.exe` fájlt.

## Felépítés

| Hely | Tartalom |
|---|---|
| `build.ps1` | Letölti a fordítókörnyezetet és az mpv-t, lefordít mindent, összerakja a lejátszót |
| `src/patch_mpv.py` | Az mpv módosításai: `scaling-mode=rtx-sdk` a `d3d11vpp` szűrőben, név és kezdőképernyő |
| `src/logo.ass` | A Guineo-logó vektorosan, a nyitóképernyőhöz |
| `src/icon.ico` | A program ikonja |
| `src/rtx_bridge.cpp` | Vékony DLL az mpv és az RTX Video SDK között |
| `portable_config/` | Beállítások és a kezelőfelület (Lua) |

## Licencek

- Az **mpv** GPLv2+ / LGPLv2.1+ licencű, a `src/patch_mpv.py` az mpv LGPLv2.1+ licencű fájljait módosítja.
- Az **NVIDIA RTX Video SDK** zárt licencű, nem része ennek a repónak. A licence tiltja, hogy nyílt forrású licenc hatálya alá kerüljön, ezért a lefordított lejátszót (mpv + SDK együtt) **ne terjeszd tovább** a jogi helyzet tisztázása nélkül. Saját használatra lefordíthatod.
- A GUINEO PLAYER nem az NVIDIA és nem az mpv projekt terméke, és egyikük sem támogatja.
