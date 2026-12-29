<div align="center">

# GUINEO PLAYER

**Minimalista videólejátszó Windowsra, RTX-képjavítással és saját filmtárral**

[![Támogatás](https://img.shields.io/badge/%E2%98%95%20T%C3%A1mogasd%20a%20GUINEO%20PLAYERT-5%20%E2%82%AC-ff8c3c?style=for-the-badge&logo=revolut&logoColor=white&labelColor=141414)](https://revolut.me/hojsz?currency=EUR&amount=500&note=5eur)

![Filmtár borítókkal](kepek/filmek.png)

</div>

Az NVIDIA RTX kártya AI-felskálázásával (RTX Video Super Resolution) javítja a képet, és egy helyre gyűjti a filmjeidet és sorozataidat. Az [mpv](https://mpv.io) lejátszóra épül, és az NVIDIA RTX Video SDK-t használja.

## Képernyőképek

| | |
|:---:|:---:|
| ![Adatlap](kepek/adatlap.png)<br>**Adatlap** leírással, folytatással | ![Sorozat](kepek/sorozat.png)<br>**Sorozatok** évadokkal, a megnézett részek jelölve |
| ![Folytatás](kepek/folytatas.png)<br>**Folytatás**: a félbehagyott videók egy kattintásra | ![Képminőség](kepek/minoseg.png)<br>**Kép és hang beállításai** egy helyen |
| ![Lejátszási lista](kepek/lista.png)<br>**Lejátszási lista** nagy, légegérbarát sorokkal | ![Nyitóképernyő](kepek/nyito.png)<br>**Nyitóképernyő** |

<sub>A képeken látható filmek, sorozatok és borítók kitaláltak.</sub>

<div align="center">

## ☕ Tetszik? Támogasd!

A GUINEO PLAYER ingyenes. Ha örömöd leled benne, hívj meg egy kávéra:

[![Hívj meg egy kávéra a Revoluton](https://img.shields.io/badge/H%C3%ADvj%20meg%20egy%20k%C3%A1v%C3%A9ra-5%20%E2%82%AC-ff8c3c?style=for-the-badge&logo=revolut&logoColor=white&labelColor=141414)](https://revolut.me/hojsz?currency=EUR&amount=500&note=5eur)

A link egy fizetési oldalt nyit 5 € összeggel, ezt átírhatod. Revolut-fiók nem kell hozzá.

</div>
## Funkciók

- **RTX-felskálázás** az ablak vagy a képernyő méretére, 8 és 10 bites videókon. Kitöltésnél a teljes, kitöltött méretre skáláz. HDR-es vagy a kijelzőnél nagyobb videónál kimarad.
- **Okos kitöltés**: felismeri a filmbe égetett fekete sávokat, és a képernyőn kívülre tolja őket, így a szélesvásznú film ultraszéles kijelzőn is kitölti a képet. Legfeljebb 5%-ot vág le azért, hogy ne maradjon vékony csík. A mérés az első indításkor néhány másodperc, utána megjegyzi. Ha közben kézzel nagyítasz (jobbklikkes menü, Alt++), a film végéig azt tartja meg. A **Teljes** fokozat teljes képernyőn mindig kitölt, akkor is, ha többet kell levágni.
- **Éjszakai hang**: érthetőbb párbeszéd és halkabb robbanások egy kapcsolóval. Térhangnál a beszéd csatornáját emeli ki, a hangos és halk részeket közelebb hozza egymáshoz.
- **Főcím átugrása**: sorozatnál gomb jelenik meg a főcím alatt (kattintás vagy Enter). A helyét a fájl fejezeteiből tudja, vagy abból, hogy a szomszédos részben hol szól ugyanaz a zene. Az első résznél ez kb. 5-30 másodperc, a következő részt előre kiméri. Minden a gépeden történik.
- **Magyar és angol felület**: a nyelv a Beállításokban váltható, és mindenhol azonnal érvényes: a listában, a filmtárban és a jobbklikkes menüben is. A filmek leírása magyarul jön a TMDB-ről, ha van.
- **Rövid jobbklikkes menü** a lényeges dolgokkal: hangsáv, felirat, fejezetek, sebesség, kép, hang.
- **HDR és Dolby Vision** lejátszása SDR kijelzőn is, természetes színekkel ([részletek](#hdr-és-dolby-vision)).
- **Képminőség csúszka**: Kikapcsolva, Takarékos, Kiegyensúlyozott, Szép, Legszebb.
- **Lejátszási lista** a videó felett, nagy, légegérrel is könnyen eltalálható sorokkal. Megnyitáskor a mappa többi videója is felkerül rá.
- **Filmtár**: a megadott mappák minden videója Filmek, Sorozatok és Egyéb füleken, kereséssel. A lista mindig a mappák aktuális tartalma.
- **Vissza a filmtárba film közben**: a vezérlősáv film ikonjával, a lejátszási lista Filmtár gombjával vagy a H billentyűvel. A film addig szünetel.
- **Borítók és leírások** a TMDB-ről, saját ingyenes kulccsal (Filmtár → mappa ikon → TMDB-kulcs). Kulcs nélkül a filmtár borítók nélkül működik. A címek elmennek a TMDB-nek, a videók nem. *This product uses the TMDB API but is not endorsed or certified by TMDB.*
- **Folytatás és megnézett jelölés**: tudja, hol tartasz, és a sorozatot a következő résznél nyitja meg. Csak a gépeden tárolja.
- **Más borító**: ha egy találat téves vagy hiányzik, kézzel is kiválaszthatod.
- **Korábbi videók** a nyitóképernyőről és a lejátszási lista mellől.
- **Azonnali indulás**: az SDK kb. 4-8 másodpercig tölt be a háttérben, a kép addig sima skálázással megy.
- **Memóriapuffer**: a film következő 3 percét előre beolvassa (legfeljebb 2 GB), így egy terhelt winyó nem akasztja meg a képet.
- **Tartalék megoldás**: ha az SDK nem indul el, vagy lejátszás közben hibázik, a driver beépített RTX-felskálázása veszi át, és a Beállítások ezt jelzi is.
- **Csíkmentesítés**: a váltottsoros (régi tévés, DVD-s) videókat automatikusan felismeri és kisimítja.

## HDR és Dolby Vision

A lejátszó a HDR10 és a Dolby Vision videókat SDR kijelzőn menet közben SDR képpé alakítja. A felbontás nem csökken, a fájl nem változik, és új fájl sem készül.

| | |
|---|---|
| **Dolby Vision** | A jelenetenkénti fényerő- és színadatokat is használja. 8-as profilú videókkal kipróbálva; más profilok, például a teljes UHD Blu-ray másolatok, nincsenek tesztelve. |
| **Dekódolás** | A videókártya végzi (D3D11). |
| **RTX-felskálázás** | HDR és Dolby Vision videónál nem fut, ilyenkor az mpv saját, jó minőségű méretezése dolgozik. |
| **HDR kijelző** | Ha a Windowsban be van kapcsolva a HDR, az mpv alapbeállítása szerint HDR képet ad. Ez nincs tesztelve. Valódi Dolby Vision jelet nem küld a kijelzőnek. |

## Kezelés

| Billentyű | Funkció |
|---|---|
| Ctrl+O | Videó megnyitása |
| H | Filmtár |
| Tab | Lejátszási lista |
| Jobb gomb | Menü |
| C | Beállítások |
| V | RTX-felskálázás be/ki |
| K | Kitöltés: Ki, Okos, Teljes |
| N | Éjszakai hang be/ki |
| Enter | Főcím átugrása, amíg a gombja látszik |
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
