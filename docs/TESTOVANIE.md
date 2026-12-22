# Testovanie LanDropu 1.0.0

## Overené automaticky (pri každom builde)

- Prenos medzi dvoma skutočnými inštanciami oboma smermi, 900 malých súborov, priečinky vrátane prázdnych.
- Prerušenie a pokračovanie, automatické opätovné pripojenie, poškodený čiastočný súbor.
- Chybný kontrolný súčet, duplicitné názvy, plný disk, zmiznutý zdrojový súbor, zrušenie z oboch strán, odmietnutie.
- Path traversal, absolútne cesty, neplatné názvy.
- Nespárované a odstránené zariadenie, cudzí certifikát, falšovaný aj preposlaný podpis, jednorazovosť QR kódu, nesúhlas s kódom.
- Vzájomné nájdenie dvoch inštancií cez UDP.
- Inštalátor na Windows Serveri 2025: inštalácia, pravidlo firewallu len pre súkromné siete, položka *Odoslať do*, skrytý štart, odovzdanie súboru bežiacej inštancii, zatvorenie do lišty, odinštalovanie.

## Overené na skutočných zariadeniach

Lenovo Idea Tab (Android 16), Samsung Galaxy A56 (Android 17) a PC s Windows 10, všetko v jednej Wi-Fi. Android aplikácia bola z buildu pred vydaním.

- Automatické nájdenie: tablet ↔ mobil, PC našlo obe zariadenia.
- Párovanie rovnakým 6-miestnym kódom: tablet ↔ mobil, PC ↔ tablet.
- Mobil → tablet: 210 MB video, súčet SHA-256 sedí; duplicitný súbor dostal číslo.
- Vypnutie a zapnutie Wi-Fi počas prenosu: pokračoval sám od prerušeného miesta, súčet sedí.
- Tablet → mobil: priečinok s 11 súbormi a prázdnym podpriečinkom, prijatý z upozornenia pri aplikácii na pozadí.
- Windows → Android cez Wi-Fi: 60 MB, súčet sedí.
- Android → Windows: 60 MB, súčet sedí, ale **cez USB tunel**, nie cez Wi-Fi. Na PC nebol nainštalovaný LanDrop s pravidlom firewallu, aplikácia bola spustená z priečinka. Blokovaný port aplikácia správne ohlásila.
- Vlastný priečinok na ukladanie v Androide, otvorenie prijatého súboru z histórie, svetlý vzhľad na tablete.
- Zdieľať z aplikácie Súbory (tablet), odmietnutie na mobile, zrušenie počas prenosu príjemcom; po zrušení nezostal čiastočný súbor.
- Aktualizácia APK so zachovaním spárovania.
- Android 10 v emulátore cez tunel: párovanie, priečinok na PC (súčty sedia), príjem malého súboru z tabletu.
- Súbor 4,3 GB medzi dvoma inštanciami jadra na jednom PC: v poriadku, pamäť stúpla o 89 MB.

## Vyskúšaj ručne

Toto **nebolo overené** na skutočných zariadeniach:

- [ ] Nainštaluj LanDrop na PC inštalátorom, sieť nastav ako *Súkromnú* a pošli súbor z mobilu na PC cez Wi-Fi.
- [ ] Windows → Windows medzi dvoma počítačmi.
- [ ] Windows 11.
- [ ] Skutočný mobil s Androidom 10 až 15 (Android 10 bol skúšaný len v emulátore).
- [ ] Párovanie naskenovaním QR kódu fotoaparátom (mobil ↔ mobil, mobil ↔ PC).
- [ ] Prenos cez hotspot mobilu bez routera (mobil ↔ mobil, mobil ↔ PC).
- [ ] Súbor väčší než 4 GB z PC na mobil a späť.
- [ ] Pretiahnutie súborov a priečinka myšou do okna na Windows.
- [ ] Pravé tlačidlo na súbore → *Odoslať* → *LanDrop*.
- [ ] Ikona v lište: otvorenie, ukončenie; *Spúšťať s Windows* po reštarte PC.
- [ ] *Otvoriť súbor* a *Otvoriť priečinok* z histórie na Windows, *Otvoriť priečinok* na Androide.
- [ ] Odmietnutie a zrušenie prenosu na Windows a zrušenie odosielateľom.
- [ ] Automatické prijímanie zapnuté pre jedno zariadenie; odstránenie zariadenia a pokus o odoslanie.
- [ ] Dlhý prenos so zhasnutou obrazovkou mobilu.
- [ ] Wi-Fi pre hostí s izoláciou zariadení: má sa zobraziť zrozumiteľná chyba.
- [ ] Žiadosť o prenos na PC s vypnutou obrazovkou: okno s otázkou sa má ukázať po zobudení displeja (pri teste sa ukázalo až po niekoľkých sekundách).
- [ ] Aktualizácia z 1.0.0 na novšiu verziu so zachovaním spárovaných zariadení.
