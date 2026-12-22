# LanDrop – plán, architektúra a protokol

## Architektúra

- `lib/core/` – čistý Dart bez Flutter UI: identita, protokol, párovanie, prenosy, objavovanie. Testuje sa dvoma skutočnými inštanciami cez loopback.
- `lib/platform/` – rozhranie k Androidu (Kotlin cez MethodChannel) a k Windows.
- `lib/ui/` – obrazovky, téma, slovenské a anglické texty.
- `android/` – MediaStore/SAF, menu Zdieľať, služba na popredí, multicast lock, notifikácie.
- `windows/` – runner; `installer/` – Inno Setup s pravidlom firewallu len pre súkromné siete.

Každé zariadenie je naraz klient aj server. Žiadne nemá osobitnú rolu.

## Bezpečnosť

- Každé zariadenie má vlastný certifikát EC P-256. Jeho identita je SHA-256 odtlačok certifikátu (DER).
- Všetky spojenia používajú TLS 1.3. Klient overí odtlačok servera pred odoslaním akýchkoľvek údajov.
- Server overí klienta podpisom nad `nonce | odtlačok servera | odtlačok klienta`. Väzba na odtlačok servera bráni preposlaniu podpisu.
- Prenos od nespárovaného zariadenia sa odmietne ešte pred prijatím zoznamu súborov.
- Oznamy pri objavovaní (meno, odtlačok, port) nie sú šifrované a nikdy sa im nedôveruje.

## Protokol v1

TCP port 47820 (ak je obsadený, zvolí sa voľný), UDP port 47821, skupina 239.255.77.77.

Rámec: `u32 dĺžka | u8 typ | obsah`. Typ 1 je riadiaci JSON (najviac 1 MiB), typ 2 sú dáta súboru.

1. Server → klient: `hello` (verzia, nonce).
2. Klient → server: `auth` (certifikát, podpis, meno, zámer).
3. Podľa zámeru:
   - `transfer`: `offer`, stránky `files`, `offer_end`; odpoveď `accept` s pozíciami na pokračovanie alebo `decline`. Potom `file`, dáta, `file_end` so SHA-256; príjemca potvrdí `file_ok` alebo `file_bad`. Na konci `end` a `done`.
   - `pair_qr`: jednorazový token z QR kódu.
   - `pair_code`: záväzok, nonce servera, odhalenie. Obe strany vypočítajú rovnaký 6-miestny kód a obe ho musia potvrdiť.
4. Obe strany posielajú `ping` každých 5 s. Po 20 s ticha sa spojenie považuje za stratené.

## Pokračovanie a ukladanie

- Príjemca zapisuje priamo do čiastočného súboru a vedie žurnál prenosu. Po prerušení pokračuje od uloženej veľkosti.
- Kontrolný súčet sa vždy počíta z celého súboru vrátane už prijatej časti.
- Existujúci súbor sa nikdy neprepíše; názov dostane číslo.

## Etapy

1. Jadro prenosu 2. Objavovanie 3. Párovanie a TLS 4. Rozhranie 5. Android 6. Windows 7. Inštalátory 8. Vydanie

## Testovanie

- Automatické: prenos oboma smermi, pokračovanie, chybný súčet, duplicitné názvy, path traversal, nespárované zariadenie.
- Android emulátory: prenos medzi dvoma Androidmi a medzi Windows a Androidom.
- Windows build a inštalátor vznikajú na GitHub Actions, pretože lokálne nie je Visual Studio.
