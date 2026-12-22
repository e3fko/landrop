import 'package:flutter/widgets.dart';

import '../core/errors.dart';
import '../core/transfer.dart';

/// All texts in Slovak and English.
class Strings {
  const Strings(this.slovak);

  final bool slovak;

  /// Resolves the language setting: `sk`, `en` or `system`.
  factory Strings.of(String setting) => Strings(
    setting == 'sk' ||
        (setting != 'en' &&
            const {'sk', 'cs'}.contains(
              WidgetsBinding.instance.platformDispatcher.locale.languageCode,
            )),
  );

  String _(String sk, String en) => slovak ? sk : en;

  // Navigation
  String get send => _('Odoslať', 'Send');
  String get transfers => _('Prenosy', 'Transfers');
  String get history => _('História', 'History');
  String get settings => _('Nastavenia', 'Settings');

  // Sending
  String get pickFiles => _('Vybrať súbory', 'Choose files');
  String get pickFolder => _('Vybrať priečinok', 'Choose folder');
  String get nothingSelected =>
      _('Vyber, čo chceš poslať', 'Choose what to send');
  String get dropHint => _(
    'Súbory a priečinky môžeš pretiahnuť do okna.',
    'You can drag files and folders into the window.',
  );
  String get shareHint => _(
    'Súbory môžeš poslať aj cez Zdieľať v ktorejkoľvek aplikácii.',
    'You can also send files with Share in any app.',
  );
  String get dropHere => _('Pusti súbory sem', 'Drop files here');
  String get clearSelection => _('Zrušiť výber', 'Clear selection');
  String get tapDevice =>
      _('Ťukni na zariadenie a odošli.', 'Tap a device to send.');
  String get myDevices => _('Moje zariadenia', 'My devices');
  String get nearby => _('V okolí', 'Nearby');
  String get noDevices =>
      _('Zatiaľ žiadne spárované zariadenie.', 'No paired devices yet.');
  String get searching => _(
    'Hľadám zariadenia… Otvor LanDrop aj na druhom zariadení v rovnakej sieti.',
    'Looking for devices… Open LanDrop on the other device in the same network.',
  );
  String get online => _('Dostupné', 'Available');
  String get offline => _('Nie je v dosahu', 'Not in reach');
  String get readingFiles => _('Načítavam súbory…', 'Reading files…');
  String get someFilesUnreadable =>
      _('Niektoré súbory sa nedali načítať.', 'Some files could not be read.');

  // Pairing
  String get pair => _('Spárovať', 'Pair');
  String get showQr => _('Ukázať QR kód', 'Show QR code');
  String get scanQr => _('Naskenovať QR kód', 'Scan QR code');
  String get connectByIp =>
      _('Pripojiť cez IP adresu', 'Connect by IP address');
  String get qrHelp => _(
    'Naskenuj kód v LanDrope na telefóne s Androidom. Platí 5 minút a dá sa použiť raz.',
    'Scan this code in LanDrop on an Android phone. It is valid for 5 minutes and works once.',
  );
  String get notInvite => _(
    'Toto nie je QR kód aplikácie LanDrop.',
    'This is not a LanDrop QR code.',
  );
  String get cameraDenied => _(
    'Na skenovanie treba povoliť fotoaparát. Môžeš použiť aj párovanie kódom.',
    'Scanning needs the camera permission. You can also pair with a code.',
  );
  String get ipHelp => _(
    'IP adresu nájdeš na druhom zariadení v Nastaveniach.',
    'You can find the IP address in Settings on the other device.',
  );
  String get ipInvalid => _(
    'Zadaj adresu v tvare 192.168.1.20 alebo 192.168.1.20:47820.',
    'Enter an address like 192.168.1.20 or 192.168.1.20:47820.',
  );
  String get compareCode => _('Porovnaj kód', 'Compare the code');
  String compareHelp(String name) => _(
    'Rovnaký kód musí byť aj na zariadení „$name“. Potvrď ho na oboch.',
    'The same code must be shown on “$name”. Confirm it on both devices.',
  );
  String get codeMatches => _('Kód sa zhoduje', 'Codes match');
  String get codeDiffers => _('Nezhoduje sa', 'They differ');
  String get waitingForOther =>
      _('Čakám na druhé zariadenie…', 'Waiting for the other device…');
  String get connecting => _('Pripájam sa…', 'Connecting…');
  String paired(String name) =>
      _('Spárované so zariadením „$name“', 'Paired with “$name”');
  String get removeDevice => _('Odstrániť zariadenie', 'Remove device');
  String removeQuestion(String name) => _(
    'Odstrániť „$name“? Na ďalší prenos bude treba nové párovanie.',
    'Remove “$name”? You will have to pair again before the next transfer.',
  );
  String get autoAccept => _('Prijímať bez pýtania', 'Accept without asking');

  // Receiving
  String offerTitle(String name) =>
      _('„$name“ ti chce poslať', '“$name” wants to send you');
  String get accept => _('Prijať', 'Accept');
  String get decline => _('Odmietnuť', 'Decline');
  String andMore(int count) => _('a ďalšie: $count', 'and $count more');

  // Transfers
  String get noTransfers => _('Žiadne prenosy', 'No transfers');
  String get noHistory => _('História je prázdna', 'History is empty');
  String get clearFinished => _('Vyčistiť dokončené', 'Clear finished');
  String get clearHistory => _('Vymazať históriu', 'Clear history');
  String get clearHistoryQuestion => _(
    'Vymazať celú históriu? Súbory zostanú na disku.',
    'Clear the whole history? The files stay on the disk.',
  );
  String get cancel => _('Zrušiť', 'Cancel');
  String get resume => _('Pokračovať', 'Resume');
  String get discard => _('Zahodiť', 'Discard');
  String get close => _('Zavrieť', 'Close');
  String get remove => _('Odstrániť', 'Remove');
  String get ok => 'OK';
  String get openFile => _('Otvoriť súbor', 'Open file');
  String get openFolder => _('Otvoriť priečinok', 'Open folder');
  String get cannotOpen => _(
    'Súbor sa nedá otvoriť. Možno bol presunutý alebo chýba vhodná aplikácia.',
    'The file cannot be opened. It may have been moved, or no app supports it.',
  );
  String remaining(String time) => _('zostáva $time', '$time left');
  String get waitingForSender => _(
    'Čaká na opätovné pripojenie odosielateľa.',
    'Waiting for the sender to reconnect.',
  );

  String status(TransferStatus status) => switch (status) {
    TransferStatus.connecting => connecting,
    TransferStatus.waiting => _('Čaká na potvrdenie', 'Waiting for approval'),
    TransferStatus.active => _('Prenáša sa', 'Transferring'),
    TransferStatus.retrying => _('Znova sa pripájam…', 'Reconnecting…'),
    TransferStatus.interrupted => _('Prerušené', 'Interrupted'),
    TransferStatus.completed => _('Hotovo', 'Done'),
    TransferStatus.failed => _('Zlyhalo', 'Failed'),
    TransferStatus.declined => _('Odmietnuté', 'Declined'),
    TransferStatus.cancelled => _('Zrušené', 'Cancelled'),
  };

  String files(int count) => slovak
      ? '$count ${count == 1 ? 'súbor' : (count >= 2 && count <= 4 ? 'súbory' : 'súborov')}'
      : '$count ${count == 1 ? 'file' : 'files'}';

  String size(int bytes) {
    const units = ['B', 'kB', 'MB', 'GB', 'TB'];
    var value = bytes.toDouble();
    var unit = 0;
    while (value >= 1000 && unit < units.length - 1) {
      value /= 1000;
      unit++;
    }
    final text = value.toStringAsFixed(unit == 0 || value >= 100 ? 0 : 1);
    return '${slovak ? text.replaceAll('.', ',') : text} ${units[unit]}';
  }

  String duration(Duration d) {
    if (d.inHours > 0) return '${d.inHours} h ${d.inMinutes % 60} min';
    if (d.inMinutes > 0) return '${d.inMinutes} min ${d.inSeconds % 60} s';
    return '${d.inSeconds} s';
  }

  // Settings
  String get deviceName => _('Názov zariadenia', 'Device name');
  String get address => _('Adresa tohto zariadenia', 'Address of this device');
  String get noAddress => _('Bez pripojenia k sieti', 'Not connected');
  String get saveTo => _('Prijaté súbory ukladať do', 'Save received files to');
  String get defaultFolder => _('Predvolený priečinok', 'Default folder');
  String get language => _('Jazyk', 'Language');
  String get theme => _('Vzhľad', 'Theme');
  String get system => _('Podľa systému', 'System');
  String get light => _('Svetlý', 'Light');
  String get dark => _('Tmavý', 'Dark');
  String get keepInTray =>
      _('Po zatvorení nechať bežať v lište', 'Keep running in the tray');
  String get keepInTrayHelp => _(
    'LanDrop tak môže prijímať súbory aj so zatvoreným oknom.',
    'LanDrop can then receive files while its window is closed.',
  );
  String get autostart => _('Spustiť s Windows', 'Start with Windows');
  String get sendToMenu =>
      _('Položka v ponuke „Odoslať do“', 'Entry in the “Send to” menu');
  String get backgroundReceive =>
      _('Prijímať aj na pozadí', 'Receive in the background');
  String get backgroundReceiveHelp => _(
    'Zobrazí trvalé upozornenie a spotrebuje viac batérie.',
    'Shows a permanent notification and uses more battery.',
  );
  String get notificationsDenied => _(
    'Bez povolených upozornení neuvidíš žiadosti o prijatie na pozadí.',
    'Without notifications you will not see requests in the background.',
  );
  String get fingerprint =>
      _('Odtlačok certifikátu', 'Certificate fingerprint');
  String get readyToReceive => _('Pripravené na príjem', 'Ready to receive');
  String sendingTo(String name) => _('Odosiela sa: $name', 'Sending to $name');
  String receivingFrom(String name) =>
      _('Prijíma sa: $name', 'Receiving from $name');
  String get trayOpen => _('Otvoriť LanDrop', 'Open LanDrop');
  String get trayQuit => _('Ukončiť', 'Quit');
  String get settingFailed => _(
    'Nastavenie sa nepodarilo zmeniť.',
    'The setting could not be changed.',
  );

  // Hotspot guide
  String get hotspotTitle =>
      _('Bez routera cez hotspot', 'No router: use a hotspot');
  List<(String, String)> get hotspotSteps => slovak
      ? const [
          (
            'Zapni hotspot',
            'Na jednom telefóne otvor Nastavenia → Sieť a internet → Hotspot a zapni ho. Mobilné dáta zapnuté byť nemusia.',
          ),
          (
            'Pripoj druhé zariadenie',
            'Na druhom telefóne alebo PC sa pripoj k tejto Wi-Fi sieti. Ak Android upozorní, že sieť nemá internet, zvoľ zostať pripojený.',
          ),
          (
            'Otvor LanDrop na oboch',
            'Zariadenia sa nájdu samy. Ak nie, na jednom ukáž QR kód a na druhom ho naskenuj, alebo zadaj IP adresu.',
          ),
          (
            'Na PC skontroluj typ siete',
            'Vo Windows nastav sieť hotspotu ako Súkromnú. Pravidlo brány firewall pre LanDrop platí len pre súkromné siete.',
          ),
        ]
      : const [
          (
            'Turn on the hotspot',
            'On one phone open Settings → Network & internet → Hotspot and turn it on. Mobile data can stay off.',
          ),
          (
            'Connect the other device',
            'Connect the other phone or PC to this Wi-Fi network. If Android warns that it has no internet, choose to stay connected.',
          ),
          (
            'Open LanDrop on both',
            'The devices find each other. If not, show the QR code on one and scan it on the other, or enter the IP address.',
          ),
          (
            'Check the network type on a PC',
            'Set the hotspot network to Private in Windows. The firewall rule for LanDrop covers private networks only.',
          ),
        ];

  String error(ErrorCode code) => switch (code) {
    ErrorCode.noNetwork => _(
      'Toto zariadenie nie je v žiadnej sieti. Pripoj ho k Wi-Fi alebo k hotspotu.',
      'This device is not in any network. Connect it to Wi-Fi or a hotspot.',
    ),
    ErrorCode.differentNetwork => _(
      'Zariadenia sú pravdepodobne v rôznych sieťach. Pripoj obe k rovnakej Wi-Fi alebo použi hotspot.',
      'The devices are probably in different networks. Connect both to the same Wi-Fi or use a hotspot.',
    ),
    ErrorCode.unreachable => _(
      'Zariadenie neodpovedá. Skontroluj, či je na ňom otvorený LanDrop. Hosťovská Wi-Fi často blokuje spojenie medzi zariadeniami; vtedy použi hlavnú sieť alebo hotspot.',
      'The device does not answer. Check that LanDrop is open on it. Guest Wi-Fi often blocks connections between devices; then use the main network or a hotspot.',
    ),
    ErrorCode.portBlocked => _(
      'Zariadenie je v sieti, ale port je blokovaný alebo na ňom LanDrop nebeží. Na PC skontroluj bránu firewall a či je sieť nastavená ako Súkromná.',
      'The device is in the network, but the port is blocked or LanDrop is not running. On a PC check the firewall and that the network is set to Private.',
    ),
    ErrorCode.diskFull => _(
      'Na prijímajúcom zariadení nie je dosť miesta.',
      'There is not enough space on the receiving device.',
    ),
    ErrorCode.connectionLost => _(
      'Spojenie sa prerušilo. Prenos môže pokračovať od miesta, kde skončil.',
      'The connection was lost. The transfer can continue where it stopped.',
    ),
    ErrorCode.notPaired => _(
      'Zariadenia už nie sú spárované. Spáruj ich znova.',
      'The devices are no longer paired. Pair them again.',
    ),
    ErrorCode.wrongDevice => _(
      'Odpovedalo iné zariadenie, než sa čakalo. Z bezpečnostných dôvodov sa nič neodoslalo.',
      'A different device answered. Nothing was sent for safety reasons.',
    ),
    ErrorCode.declined => _(
      'Druhé zariadenie prenos odmietlo.',
      'The other device declined the transfer.',
    ),
    ErrorCode.cancelled => _(
      'Prenos bol zrušený.',
      'The transfer was cancelled.',
    ),
    ErrorCode.checksum => _(
      'Kontrolný súčet súboru opakovane nesedí. Skontroluj disk a sieť.',
      'The file checksum repeatedly does not match. Check the disk and network.',
    ),
    ErrorCode.protocol => _(
      'Druhé zariadenie poslalo neplatné údaje.',
      'The other device sent invalid data.',
    ),
    ErrorCode.versionMismatch => _(
      'Zariadenia majú nekompatibilné verzie LanDropu. Aktualizuj obe.',
      'The devices run incompatible versions of LanDrop. Update both.',
    ),
    ErrorCode.storage => _(
      'Súbor sa nepodarilo uložiť. Skontroluj priečinok v Nastaveniach.',
      'The file could not be saved. Check the folder in Settings.',
    ),
    ErrorCode.sourceUnavailable => _(
      'Odosielaný súbor sa nedá prečítať alebo sa počas prenosu zmenil.',
      'The file cannot be read, or it changed during the transfer.',
    ),
    ErrorCode.busy => _(
      'Zariadenie práve páruje iné zariadenie. Skús to o chvíľu.',
      'The device is busy pairing. Try again in a moment.',
    ),
    ErrorCode.pairingRejected => _(
      'Párovanie bolo odmietnuté.',
      'Pairing was rejected.',
    ),
    ErrorCode.pairingExpired => _(
      'Platnosť párovania vypršala. Vytvor nový QR kód alebo to skús znova.',
      'Pairing expired. Create a new QR code or try again.',
    ),
  };
}
