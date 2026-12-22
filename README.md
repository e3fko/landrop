# LanDrop

Posielanie súborov po lokálnej sieti medzi Windows 10/11 a Androidom 10+ v každej kombinácii: PC ↔ telefón, telefón ↔ telefón, PC ↔ PC. Bez cloudu, bez účtu a bez internetu.

## Inštalácia

Súbory nájdeš v časti [Releases](../../releases).

**Windows**

1. Spusti `LanDrop-…-windows-setup.exe` a potvrď žiadosť o oprávnenie správcu. Je potrebné na pravidlo brány firewall, ktoré platí len pre súkromné siete.
2. Ak sa zobrazí SmartScreen, zvoľ *Ďalšie informácie → Napriek tomu spustiť*. Inštalátor nemá komerčný podpis.
3. Skontroluj, že je tvoja sieť nastavená ako súkromná: *Nastavenia → Sieť a internet → vlastnosti pripojenia → Súkromná*.

**Android**

1. Otvor `LanDrop-…-android.apk` a povoľ inštaláciu z tohto zdroja.
2. Povolenia si aplikácia pýta, až keď ich potrebuje: fotoaparát pri skenovaní QR kódu a upozornenia pri prvom odosielaní alebo pri zapnutí príjmu na pozadí.

## Prvé spárovanie

Zariadenia stačí spárovať raz. Otvor LanDrop na oboch a vyber si jeden spôsob:

- **QR kód:** na jednom zariadení ťukni na *Ukázať QR kód*, na telefóne na *Naskenovať QR kód*. Funguje, aj keď sa zariadenia navzájom nenašli.
- **6-miestny kód:** v časti *V okolí* ťukni na *Spárovať*. Na oboch zariadeniach sa ukáže rovnaký kód a obe ho musia potvrdiť. Takto sa párujú aj dve PC.
- **IP adresa:** ťukni na *Pripojiť cez IP adresu* a zadaj adresu z *Nastavení* druhého zariadenia. Potom potvrď kód.

Zariadenie odstrániš cez ponuku ⋮ pri jeho názve. Tam sa dá zapnúť aj *Prijímať bez pýtania*, ktoré je inak vypnuté.

## Z PC do telefónu a späť

1. V počítači pretiahni súbory alebo priečinky do okna, použi tlačidlá, alebo v Prieskumníkovi klikni pravým tlačidlom → *Odoslať do → LanDrop*.
2. Klikni na zariadenie v zozname.
3. Na druhom zariadení potvrď *Prijať*.

Opačne: v telefóne vyber súbory v LanDrope, alebo v ktorejkoľvek aplikácii použi *Zdieľať → LanDrop*, a ťukni na počítač.

## Z telefónu do telefónu

Postup je rovnaký a PC nie je potrebné. Oba telefóny musia byť v jednej Wi-Fi sieti alebo prepojené cez hotspot. Na prijímajúcom telefóne musí byť LanDrop otvorený, alebo musí mať v nastaveniach zapnuté *Prijímať aj na pozadí*.

## Bez routera cez hotspot

1. Na jednom telefóne zapni hotspot. Mobilné dáta zapnuté byť nemusia.
2. Druhý telefón alebo PC pripoj k tejto Wi-Fi. Ak Android upozorní, že sieť nemá internet, zostaň pripojený.
3. Otvor LanDrop na oboch. Ak sa nenájdu, použi QR kód.
4. Na PC nastav sieť hotspotu ako **súkromnú**, inak brána firewall spojenie zablokuje.

## Kam sa ukladajú súbory

Predvolene do `Downloads/LanDrop`; zmeníš to v nastaveniach. Existujúci súbor sa nikdy neprepíše, nový dostane číslo, napríklad `foto (1).jpg`.

## Riešenie problémov

| Problém | Riešenie |
| --- | --- |
| Zariadenia sa nevidia | Skontroluj, či sú v rovnakej sieti a či je LanDrop otvorený na oboch. Potom skús QR kód alebo IP adresu. |
| „Zariadenie neodpovedá“ | Hosťovská Wi-Fi často izoluje zariadenia od seba. Použi hlavnú sieť alebo hotspot. |
| „Port je blokovaný“ | Na PC nastav sieť ako súkromnú. Iný antivírus alebo firewall musí povoliť `landrop.exe`. |
| PC sa odpojí od hotspotu | Windows sa mohol vrátiť na známu Wi-Fi. Vypni pri nej *Pripájať automaticky*, pripoj sa znova k hotspotu a v Prenosoch zvoľ *Pokračovať*. |
| „V rôznych sieťach“ | Jedno zariadenie je možno na mobilných dátach, vo VPN alebo v inej Wi-Fi. |
| „Nie je dosť miesta“ | Uvoľni miesto na prijímajúcom zariadení alebo zmeň priečinok. |
| Prenos sa prerušil | LanDrop sa niekoľkokrát pripojí sám. Potom na odosielajúcom zariadení ťukni na *Pokračovať*; rozpracovaný prenos sa uchová 7 dní. |
| Telefón neprijíma na pozadí | Zapni *Prijímať aj na pozadí* a v systéme vypni optimalizáciu batérie pre LanDrop. |

LanDrop používa TCP port 47820 (ak je obsadený, zvolí iný) a UDP port 47821.

## Bezpečnosť

- Každé zariadenie má vlastný certifikát. Pri párovaní si zariadenia vymenia odtlačky a potom prijímajú len presne tieto certifikáty.
- Prenosy sú šifrované cez TLS 1.3. Prenos od nespárovaného zariadenia sa odmietne.
- Pri hľadaní v sieti je nešifrovane viditeľný názov zariadenia, jeho port a odtlačok certifikátu.
- Prijaté názvy súborov sa kontrolujú, aby nemohli zapisovať mimo cieľového priečinka.

Protokol a architektúra sú opísané v [PLAN.md](PLAN.md).

## Zostavenie zo zdrojov

Potrebuješ Flutter 3.50.4. Pre Android aj JDK 17 a Android SDK; pre Windows Visual Studio 2022 s *Desktop development with C++*, zapnutý *Režim pre vývojárov* a na inštalátor Inno Setup 6.

```sh
flutter pub get
flutter analyze
flutter test

flutter build apk --release
flutter build windows --release
iscc /DAppVersion=1.0.0 installer\landrop.iss
```

Bez premenných `LANDROP_KEYSTORE`, `LANDROP_KEYSTORE_PASSWORD`, `LANDROP_KEY_ALIAS` a `LANDROP_KEY_PASSWORD` sa APK podpíše ladiacim kľúčom a nedá sa ním aktualizovať oficiálne vydanie.

Vydanie vznikne automaticky na GitHub Actions po odoslaní značky `v…`, ktorá sa zhoduje s verziou v `pubspec.yaml`. Poznámky k vydaniu sa berú z `docs/release-notes/`.

## Ručná kontrola

Čo je overené automaticky a čo treba vyskúšať na skutočných zariadeniach, je v [docs/TESTOVANIE.md](docs/TESTOVANIE.md).
