# Streckenschmiede

Native Fahrrad-App für iPhone, später optional tvOS. Kostenlos nutzbare Lösungen, keine Abos.

Verbindlicher Gesamtumfang und Abnahmestatus: [TODO.md](TODO.md) · Technische Zielarchitektur: [Streckenschmiede/ARCHITECTURE.md](Streckenschmiede/ARCHITECTURE.md)

## App (iOS 17+)
**Exakt zwei Hauptmodi in einem kompakten Umschalter rechts oben:**
- **Outdoor:** bildschirmfüllendes Karten-Cockpit mit Positionspfeil knapp
  oberhalb der unteren Kartenknöpfe und großem Vorausblick; bei
  Standortfreigabe läuft eine
  automatische Tagesaufzeichnung ohne Startknopf. Bewegte Abschnitte werden
  durch Auto-Pause getrennt und pro Kalendertag in einer Route gesammelt;
  ein in Einstellungen auf 1, 2, 4, 6 oder 8 Felder schaltbares Cockpit;
  jedes Feld kann im Hauptbild per Antippen auf einen Fahrt- oder Sensorwert
  gelegt werden; die Beschriftung ist zusätzlich in Klein, Mittel oder Groß
  wählbar und erhält abhängig von der Feldanzahl einen sinnvollen Vorschlag;
  die auswählbare GPS-Steigung wartet auf eine belastbare Weg-/Höhenbasis und
  verwirft ungenaue, veraltete oder unplausible Werte;
  ein kompaktes Quellenkennzeichen unterscheidet GPS, Fahrtsitzung, BLE-Sensor
  und FTMS-Trainer, ohne eine weitere Datenzeile zu belegen;
  handschuhtaugliche 84-Punkte-Trefferflächen mit visuell kompaktem Minus
  links, Zentrieren mittig und Plus rechts; der Pfeil bleibt im Follow-Modus
  mit reserviertem Abstand oberhalb dieser Bedienzone;
  Kartenwahl in den Einstellungen für Apple Karte, Satellit, Hybrid,
  Online-OSM und die offene Fahrradkarte CyclOSM, ohne zusätzlichen
  Ebenenknopf über der Fahrkarte; Apple-Verkehr und eine 0–30-Grad-
  3D-Neigung sind separat einstellbar;
  erster Zielplaner mit Adress-/POI-Suche, wahlweise Apple-Fahrradrouten oder
  OSM-basierten Valhalla-Routen, Alternativen und bis zu zwölf geordneten
  Zwischenzielen, die beim Ergänzen weiterer Punkte vollständig erhalten und
  mit demselben Provider/Profil gemeinsam neu berechnet werden; Valhalla bietet
  Radwege bevorzugt, ausgewogen und Straße/schnell und übernimmt den aktiven
  Fahrradtyp; Standard-Routing, Profil, sichtbare Standardkarte und ein
  austauschbarer HTTPS-Endpunkt liegen in Einstellungen, beim Aktivieren wird
  die sichtbare Karte erneut abgefragt; danach zeigt eine letzte ausdrückliche
  Startbestätigung Ziel, Distanz, Zeit, Routinganbieter und Karte, bevor die
  Route die bisherige Navigation ersetzt;
  kompakte Live-Führung mit nächstem Apple-Manöver, Entfernung, Reststrecke,
  Restzeit, kreuzungsfestem zustandsbehaftetem Vorwärtsfortschritt und zeitlich
  entprellter Routenabweichung: Erst zehn Sekunden
  außerhalb 60 Metern warnen, innerhalb 40 Metern wird die Warnung wieder
  gelöscht; die aktive Apple-, OSM/Valhalla- oder GPX-Route
  bleibt über einen App-Neustart erhalten und kann nach ausdrücklicher
  Bestätigung beendet werden. Ziel- und Zwischenzielmarker verschwinden
  dabei, unabhängige Wegpunkte bleiben gespeichert;
  optional ausdrücklich aktivierbare iPhone-Sprachführung mit genau einer
  Annäherungs- und einer unmittelbaren Ansage je MapKit-Manöver sowie einer
  einmaligen akustischen Abweichungswarnung. Ansagelautstärke und das nur
  vorübergehende Absenken anderer Musik sind getrennt einstellbar;
  optionales Display-Wachhalten ausschließlich während einer aktiven Fahrt
  mit sichtbarem Fahrtcockpit; nach Stopp, beim Verlassen des Fahrtcockpits
  oder im Hintergrund übernimmt wieder die iPhone-Auto-Sperre;
  einstellbare GPS-Auto-Pause mit Verzögerung, Hysterese und sicherem Vorrang
  der manuellen Pause;
  optional ausschließlich in den Einstellungen aktivierbare Musiksteuerung
  für Apple Music oder einen ausdrücklich gewählten Dateien-/iCloud-Drive-
  Ordner: Auf der Karte bleibt nur ein kleiner Doppelnotenknopf am rechten
  Bildschirmrand. Er öffnet dort eine nur ungefähr 15 Prozent breite,
  vertikal ausgerichtete und bündig sitzende Symbolleiste mit
  Zurück, Play/Pause, Weiter und Mediathek; das Blatt von unten bietet
  Apple-Music-Playlists oder die rekursiv eingelesene lokale Wiedergabeliste.
  Der lokale Player bewahrt die widerrufbare Ordnerfreigabe als Security-
  Scoped Bookmark und unterstützt Hintergrund-, Sperrbildschirm- und
  Headsetsteuerung; direkt darunter öffnet ein gleich großer kompakter
  Fahrtknopf Pause/Fortsetzen, Stoppen und Speichern sowie das bestätigte
  Zurücksetzen der aktuellen Route auf 0;
  mehrere lokal gespeicherte Fahrradprofile mit aktivem Rad, eigenem Namen,
  Fahrradtyp, Schattenbild und Abroll-Durchmesser; der daraus berechnete
  Radumfang wird direkt für BLE-Geschwindigkeitssensoren verwendet;
  Pedalbalance und BLE-Umgebungstemperatur sind zusätzlich als frei wählbare
  Datenfelder verfügbar; vom FTMS-Trainer tatsächlich gemeldete
  Gesamtenergie steht ohne Schätzung als Kalorienfeld bereit;
  das optische DJI-Sync-Protokoll validiert Fahrt-ID, monotone Fahrtzeit,
  optionale GPS-Koordinaten und die gekürzte SHA-256-Prüfsumme vor einer
  späteren Videozuordnung; ein bildschirmfüllender Kameramodus zählt drei
  Sekunden vor und hält den QR-Code danach nachweislich mindestens fünf
  Sekunden mit optionaler Maximalhelligkeit sichtbar. UTC und monotone
  Fahrtzeit werden erst beim tatsächlichen Beginn der QR-Belichtung erzeugt,
  damit der Countdown keinen festen Synchronisierungsfehler verursacht; eine
  erste AVFoundation-Videoprüfung liest Dauer, Auflösung, Bildrate, Codec,
  Aufnahmedatum und Timecode-Track ohne Kopie oder Veränderung des Originals;
  eine begrenzte Apple-Vision-Suche prüft Anfang und Ende dicht sowie den
  Mittelteil in Stichproben, validiert ausschließlich das eigene QR-Format,
  fasst wiederholt gefilmte Codes zusammen und berechnet aus mindestens zwei
  plausiblen Ankern Offset und Drift; ein bestätigter `RideVideoLink` bewahrt
  anschließend Fahrt-ID, Metadaten, Anker und eine widerrufbare
  Dateien-/iCloud-Leseberechtigung atomar auf. Fahrtdetails zeigen und lösen
  diese Verknüpfung, ohne das Originalvideo zu löschen oder zu verändern. Der
  verknüpfte Player bildet Videozeit mit Offset/Drift auf Fahrtzeit ab und
  führt Kartenpunkt sowie verfügbare GPS-/Sensorwerte mit; große GPS-Lücken
  bleiben sichtbar und liefern keine erfundenen Werte;
  atomare Notfall-Wiederherstellung, Distanz und Tages-GPX-Export; frische
  BLE-/FTMS-Werte für Puls, Kadenz, Leistung und Temperatur werden zeitlich
  passend mit den GPS-Punkten gesichert und nicht nach einem Sensorabbruch
  endlos fortgeschrieben; Planung,
  Import, Teilen und Kamera-Sync liegen außerhalb der störungsfreien Fahrkarte;
  Fahrtdetails öffnen die gespeicherte GPX mit interaktiver Karte sowie
  umschaltbaren Zeit-/Distanzdiagrammen für Höhe, Tempo, Puls, Kadenz und
  Leistung, ohne fehlende Sensorwerte zu erfinden; ihr kompaktes Teilen-Menü
  exportiert dieselbe Rohdatei zusätzlich als begrenztes TCX, CSV oder
  standardkonformes FIT; FIT bildet Segmente als Runden ab und erhält Position,
  Zeit, Distanz, Höhe, Tempo, Puls, Kadenz, Leistung und Temperatur, soweit
  vorhanden; der
  gemeinsame Datei-/Share-Sheet-Pfad importiert GPX, TCX und das stabile
  Streckenschmiede-CSV-Schema wieder als Route;
  Statistik und persönliche Rekorde werten dieselbe lokale Historie für
  Woche, Monat, Jahr oder einen frei gewählten inklusiven Datumsbereich aus;
  Distanz, Fahrzeit, gewichtetes Durchschnittstempo, Maximum und Höhenmeter
  werden ohne Cloudkonto zusammengefasst;
  ein ausführliches, versionsbezogenes Changelog ist direkt in den
  Einstellungen lesbar
- **Indoor:** gleichzeitige BLE-Sensorverbindungen mit Puls, Tempo,
  Kadenz, Leistung, Pedalbalance, Umgebungstemperatur, FTMS-Kalorien/
  Zeitfeldern und Akku
  sowie eine gespeicherte Messquellenwahl je Wert; eine getrennte bevorzugte
  Quelle kann festgelegt werden, bei ihrem Ausfall übernimmt automatisch der
  zuletzt aktualisierte verbundene Sensor
  sowie erste begrenzte
  FTMS-Steuerung für D100-kompatible Trainer mit ERG, Widerstand, Steigung,
  Pause und Not-Stopp; eine Bibliothek zeigt jede gespeicherte Fahrt mit
  GPX-Kartenlinie und Fahrdaten und löscht ausgewählte abgeschlossene Fahrten
  samt GPX erst nach Bestätigung; der aus der bestehenden ClickBridge-Arbeit
  übernommene Click-V2-Kern dekodiert Tasten und Batterie defensiv, verwaltet
  zwei getrennte Controller und erzeugt ausschließlich virtuelle
  Gangwünsche für `TrainerCore`; der vorhandene `SensorHub` übernimmt nun auch
  den begrenzten BLE-Lebenszyklus, feste Links-/Rechts-Zuordnung und sichtbare
  Tasten-/Geräteinfos. FTMS-Übersetzung und reale Hardwareabnahme fehlen noch

Die Profiltypen decken Rennrad, Gravel, Cyclocross, Triathlon, Bahn/Fixie,
MTB-Varianten, Trekking, City, Reise, Hybrid, Lastenrad, Falt-/Kinder-/BMX-,
Liege-, Tandem-, Hand-, Cruiser- und die entsprechenden E-Bike-Klassen ab;
„Andere“ bleibt für Sonderräder verfügbar.

Einstellungen sind über das Zahnradsymbol erreichbar. Design: dunkel, orangefarbene Akzente. Der derzeitige Build ist nur ein Grundprototyp. Das verbindliche Ziel umfasst ein modernes Fahrt-Cockpit, Live-Navigation mit Radweg-/Straßenprofilen und einstellbaren Zoomstufen, OSM-Option, Apple Watch/HealthKit/Apple Fitness, mehrere gleichzeitige Fahrradsensoren, D100/FTMS, Click V2 und die dokumentierten Historien-/Analysefunktionen. Diese Punkte sind in [TODO.md](TODO.md) einzeln aufgeführt und teilweise noch nicht implementiert oder real auf der betroffenen Hardware geprüft. Wiederverwendete ClickBridge-/TrainerHUD-Bestandteile sind in [Drittanbieterhinweisen](Streckenschmiede/THIRD_PARTY_NOTICES.md) ausgewiesen.

## Build und OTA-Installation

Quellcode: [Streckenschmiede/](Streckenschmiede/) · CI: [.github/workflows/streckenschmiede-ios.yml](.github/workflows/streckenschmiede-ios.yml)

Jeder Push auf `streckenschmiede-ios` oder `master` mit App-/Workflow-
Änderungen startet den macOS-Build. Der Workflow:

1. Prüft Swift-Syntax, generiert das Xcode-Projekt und kompiliert die unsignierte iPhone-App.
2. Verwendet die bereits bewährte Signierumgebung `apple-signing` und deren drei bestehenden Environment-Secrets. Team-ID und Bundle-ID werden aus dem vorhandenen Profil gelesen; Streckenschmiede ersetzt dadurch die frühere Test-App auf den registrierten Geräten.
3. Importiert dieselbe Apple-Distribution-Identität in einen temporären Keychain, archiviert und exportiert eine signierte IPA.
4. Validiert Bundle-ID, Profil, Ablaufdatum und die tatsächliche Apple-Code-Signatur mit [package_release.py](Streckenschmiede/scripts/package_release.py).
5. Generiert `index.html`, `Streckenschmiede.ipa`, `manifest.plist`, `release.json`; veröffentlicht das Paket mit GitHub Pages **nur nach erfolgreicher Signaturprüfung**.

Der macOS-Build darf bis zu 90 Minuten laufen. Simulator, Geräte-Compile und
signiertes Archiv schwanken auf den bereitgestellten Intel-Runnern; das frühere
45-Minuten-Limit hat Build 111 trotz erfolgreicher Syntax-, Unit-, Simulator-
und Geräteprüfung während des erneut kompilierten Archivs abgebrochen. Das
Archiv verwendet deshalb jetzt denselben Derived-Data-Pfad wie der unmittelbar
vorherige Geräte-Compile und erhält zusätzlich genügend Zeitreserve. Build 141
bestand bereits alle neuen Fahrtdetailtests, den Simulatorstart und den
unsigned Geräte-Compile, wurde aber nach 60 Minuten im noch laufenden signierten
Archiv abgebrochen. Die 90-Minuten-Grenze ist die daraus abgeleitete harte
Fehlergrenze; sie macht einen hängenden Build weiterhin sichtbar.
Eigenständige Screenshot- und unsigned Diagnose-Artefakte sind dabei bewusst
nicht releasekritisch: Build 112 hatte die Simulator-App und den Screenshot
erfolgreich erzeugt, wurde aber allein durch einen vorübergehenden Timeout des
GitHub-Artefaktdienstes beim zusätzlichen Screenshot-Upload abgebrochen. Diese
beiden Diagnose-Uploads dürfen den signierten Pfad deshalb nicht mehr stoppen.
Das abschließende signierte OTA-/Pages-Paket bleibt weiterhin zwingend.

Der aktuelle verifizierte Stand ist **Version 2.49.0, Build 169** aus
[CI-Lauf 169](https://github.com/p1337/meshtastic-backend/actions/runs/42907154048).
Alle Syntax-, Unit-, Simulator-, unsigned Geräte-, Signatur-, Export-, OTA- und
Pages-Schritte waren erfolgreich. Die danach erneut über HTTPS abgerufene IPA
ist 5.114.643 Byte groß, enthält Bundle `de.p1337.LoRaLab`, Version `2.49.0`,
Build `169`, eingebettetes Profil, ausführbare App, das Changelog und die
mitgelieferten Drittanbieterhinweise; ihr SHA-256
`dafe637b8f8a4ed72471d16b0513f5597fb2dbb3a66124943a5f5cc7994d19c5`
stimmt mit `release.json` überein. Manifest und dynamischer `itms-services`-
Installationslink wurden ebenfalls erneut geprüft. Das ist ein Release- und
Simulatornachweis einschließlich der referenzgetesteten bevorzugten
Messquellenwahl mit automatischem Mehrsensor-Fallback, der vollständigen FTMS-
Energie-/MET-/Zeitfelder und der als Trainerwert ausgewiesenen Kalorien,
geordneter Zwischenziele, des Click-BLE-
Transports, kreuzungsfestem zustandsbehaftetem Routenfortschritt und geprüfter
deutscher/englischer Manöversymbole, kontrollierter Apple-Neuberechnung und
entprellter, auf höchstens 30 Sekunden begrenzter Abweichungshaptik sowie
abschaltbarer, nicht wiederholender iPhone-Sprachführung und robust gefilterter
GPS-Steigung, des referenzgetesteten GPX-1.0/1.1-Import-/Exportkerns, der
lokalen Dateien-/iCloud-Musikbibliothek mit Background-Audio-Konfiguration und
der Fahrtdetailreihen mit Karten-/Zeit-/Distanzdiagrammen sowie der
referenzgetesteten Zeitraumstatistik und persönlichen Rekorde und des
TCX-/CSV-Exports und -Imports mit Segment-, Namespace-, Sensor-, Roundtrip-,
Fehler-, XML- und atomaren Schreibfällen sowie des FIT-Fahrtexports mit
Struktur-/CRC-Prüfung und unabhängiger Dekodierung durch Garmins offizielles
FIT JavaScript SDK und des FIT-Imports mit CRC-, Segment-, Sensor- und
Export/Import-Roundtrip-Prüfung sowie der strukturierten Indoor-Trainings mit
Intervall-, Pausen-, Zielskalierungs- und Validierungstests, eigener
persistenter Zeitpläne, des eindeutigen Zielaustauschs mit Erhalt aller
Zwischenziele, der direkten Routenlinien-/Markerbearbeitung, der gegliederten
Einstellungsnavigation und der geschlossenen Policy für das optionale
Display-Wachhalten ausschließlich bei aktiver Vordergrundfahrt sowie des
manöverabhängigen Auto-Zooms in vier geprüften Annäherungsstufen und des
OSM/Valhalla-Routingproviders mit drei Fahrradprofilen,
Fahrradtyp-Zuordnung, Mehrpunkt-Routing, Polyline6, Alternativen, deutschen
Manövern, Provider-/Profilpersistenz und strikter HTTPS-Endpunktvalidierung,
der Kamera-Videoprüfpolicy für Timecode, fehlenden Timecode, 120 fps und
ungültige Metadaten sowie des begrenzten Vision-QR-Scanplans mit
Frame-Obergrenze, Randabdeckung, Deduplizierung und Alignmentübergabe, noch
keine reale iPhone-/Action-5-Pro-/OSM-/GPX-/TCX-/CSV-/FIT-App-zu-App-/
DJI-Mimo-/Steigungs-/
Abweichungs-/Haptik-/Audio-/iCloud-/Headset-/Display-Akku-/Click-/D100-Abnahme.

Der Store soll unter [p1337.github.io/meshtastic-backend](https://p1337.github.io/meshtastic-backend/) erreichbar sein. Die Datei `index.html` im Branch allein veröffentlicht **keine** App.

### Bestehende Environment-Secrets

- `IOS_DISTRIBUTION_P12_BASE64`: Base64-kodiertes Apple-Distribution-P12
- `IOS_P12_PASSWORD`: Passwort des P12
- `IOS_ADHOC_PROFILE_BASE64`: Base64-kodiertes bestehendes Ad-hoc-Profil

Secretwerte werden nie ausgegeben. Team, Profil-UUID, Zertifikatsbindung und die konkrete Bundle-ID werden im Runner aus dem Profil validiert. Die IPA wird nur auf den dort registrierten iPhone-UDIDs installiert. GitHub Pages bleibt auf **GitHub Actions als Build-/Deploymentquelle** eingestellt.

Historische Referenz: Die identische Signierumgebung und dieselben drei Secret-Namen haben Werkbeleg und LoRaLab mehrfach erfolgreich signiert und per Pages veröffentlicht. Ein Streckenschmiede-Release gilt trotzdem erst nach erfolgreichem aktuellem Workflow, Signaturprüfung und Abruf der veröffentlichten OTA-Dateien als fertig.

## Schutz bestehender Dateien

Keine fremden oder historischen Dateien löschen. Keine Secrets im Repository ablegen. Die Release-Pipeline überschreibt die öffentliche Webseite nur, wenn eine gültige signierte Streckenschmiede-IPA vorliegt.
