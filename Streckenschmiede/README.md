# Streckenschmiede – Entwicklungsstand

Verbindlicher Gesamtumfang und Status: [../TODO.md](../TODO.md) · Zielarchitektur und dauerhafte technische Entscheidungen: [ARCHITECTURE.md](ARCHITECTURE.md) · [Routen/Karten/Integrationen](ROUTES_MAPS_INTEGRATIONS.md) · [RLV-Kompatibilität](RLV_COMPATIBILITY.md) · [eigene Grafiken](ARTWORK.md) · DJI Action 5 Pro Video-/GPS-Sync: [CAMERA_SYNC.md](CAMERA_SYNC.md)

## Ziel
Native iPhone- und später Apple-TV-App für Fahrradaufzeichnung und Indoor-Training, ohne laufendes Abonnement.

## Aktueller iOS-Grundprototyp
- Zwei Hauptmodi in einem kompakten Umschalter rechts oben: Outdoor und Indoor
  mit eigenen, originalen Symbolen für Strecke/Baum beziehungsweise Fahrrad am
  Hometrainer; die frühere platzraubende untere Tab-Leiste entfällt
- Automatische GPS-Tagesaufzeichnung ohne Startknopf: Bei Standortfreigabe
  beginnt beziehungsweise rekonstruiert die App die Route des lokalen
  Kalendertags. Auto-Pause trennt Stillstand, Wiederanfahren setzt fort und ein
  Tageswechsel schließt die alte GPX-Datei vor dem neuen Tag ab
- GPX-Tagesexport, getrennte Gesamt-/Fahrt-/Pausenzeit und atomarer
  Wiederherstellungsstand. Zeitlich frische BLE-/FTMS-Werte für Puls,
  Trittfrequenz, Leistung und Umgebungstemperatur bleiben zusammen mit dem
  jeweiligen GPS-Punkt über einen Relaunch erhalten und landen in derselben
  GPX; veraltete oder unplausible Sensorwerte werden nicht fortgeschrieben.
  Planung, Import, Teilen und DJI-Sync wurden aus der Fahrtkarte in die
  Einstellungen verschoben
- Erste lokale Fahrten-Historie unter Einstellungen: Datum, Distanz,
  Fahrtzeit, Durchschnitt, Maximum, Auf-/Abstieg und GPS-Punktzahl werden
  versioniert und atomar gesichert; jede Tages-GPX ist einzeln teilbar. Im
  Indoor-Bereich zeigt eine eigene Bibliothek jede gespeicherte Fahrt als
  Karten-Vorschau mit orangefarbener GPX-Linie und Datenkarte. Abgeschlossene
  Einträge lassen sich nach Bestätigung transaktional samt GPX löschen; eine
  gerade laufende Fahrt bleibt geschützt. Mehrere ausdrücklich gestoppte
  Fahrten desselben Tages erhalten getrennte IDs und GPX-Dateien. Aus beiden
  Historienlisten öffnet eine Fahrtdetailansicht dieselbe GPX als interaktive
  Karte und als umschaltbare Zeit-/Distanzdiagramme für Höhe, Tempo, Puls,
  Trittfrequenz und Leistung; fehlende Sensorreihen werden nicht vorgetäuscht.
  Eine lokale Statistikansicht fasst Woche, Monat, Jahr oder einen frei
  gewählten inklusiven Datumsbereich zusammen, zeigt eine Distanzreihe und
  persönliche Rekorde für Distanz, Fahrzeit, Schnitt, Maximum und Aufstieg
- Die Fahrtdetails teilen neben der unveränderten GPX auch TCX, CSV und FIT aus
  demselben begrenzten Dokumentmodell. TCX erhält getrennte Tracksegmente,
  Zeit, Position, Höhe, Distanz, Puls, Kadenz, Tempo und Leistung und schlägt
  ohne belastbare monotone Zeitstempel geschlossen fehl. CSV schreibt stabile
  Spalten einschließlich Temperatur und erfindet keine Nullwerte. FIT erzeugt
  eine Cycling-Activity mit einem Lap je GPX-Segment und erhält Position,
  Fahrtzeit, Distanz, Höhe, Tempo, Puls, Kadenz, Leistung und Temperatur,
  soweit vorhanden. Struktur und Prüfsummen werden intern und jede CI-
  Referenzdatei zusätzlich mit Garmins offiziellem FIT JavaScript SDK geprüft.
  Der gemeinsame Datei-/Share-Sheet-Import liest GPX, TCX-Activities/Courses,
  genau dieses stabile CSV-Schema und FIT-Activities wieder in dasselbe
  Dokumentmodell ein. FIT prüft beide CRCs, Byte-Reihenfolge, komprimierte
  Zeitstempel und Developer-Feldgrenzen; bekannte Standard-Records erhalten
  Position, Zeit, Höhe, Tempo, Puls, Kadenz, Leistung und Temperatur. Reale
  Garmin-/Wahoo-/DJI-Dateien, unbekannte Fremdfeldbedeutungen und echte DJI-
  Mimo-/Drittanbieterprüfung bleiben offen
- Einstellbare GPS-Auto-Pause: Geschwindigkeit und Verzögerung sind wählbar,
  Wiederanfahren setzt automatisch fort, und eine manuelle Pause kann durch
  Bewegung niemals aufgehoben werden; reale Stop-and-go-Testfahrt steht aus
- Hintergrund-Ortung ist für eine laufende Fahrt konfiguriert; die echte
  Sperrbildschirm- und Langzeittestfahrt steht noch aus
- Optionales Display-Wachhalten liegt unter **Cockpit > Display**. Es verhindert
  die Auto-Sperre ausschließlich nach ausdrücklicher Aktivierung, während eine
  laufende oder pausierte Fahrt im sichtbaren Cockpit liegt. Nach Stopp, beim
  Verlassen des Fahrtcockpits oder im Hintergrund übernimmt sofort wieder die
  iPhone-Auto-Sperre; echter
  Akku-/Gerätetest steht aus
- Bildschirmfüllendes, oben beginnendes Karten-Cockpit mit kompakten
  transparenten Messwert-Overlays, gefahrenem Track, Geschwindigkeit, Zeit,
  Höhe, Auf-/Abstieg und gespeichertem Karten-Zoom; die laufende Position liegt
  beim Folgen horizontal mittig knapp oberhalb der unteren Kartenknöpfe
- Die Karte reicht unverändert hinter Uhr, Dynamic Island und Statussymbolen
  bis an die Oberkante. Der frühere vollbreite graue Balken entfällt; nur unter
  der Uhr liegt ein kleiner durchscheinender Material-Schleier. Er reserviert
  keinen Platz und verschiebt die Karte nicht.
  Kompass links sowie Outdoor/Indoor/Einstellungen rechts sitzen höher in der
  freien Zeile direkt unter dem Statusbereich
- Erster DJI-Action-5-Pro-Sync-Bildschirm mit Start-/Checkpoint-/End-QR,
  Fahrt-ID, UTC, Fahrtzeit, Prüfsumme und optionaler GPS-Position. Das
  zugrunde liegende Protokoll v1 besitzt eine kanonische Bytefolge, einen
  stabilen SHA-256-Testvektor, validiert empfangene Codes strikt und lässt im
  Datenschutzmodus weder Koordinaten noch Genauigkeit in den QR-Code
  einfließen. Der eigentliche Aufnahmebildschirm blendet Systemleisten aus,
  zählt drei Sekunden zum Ausrichten vor, zeigt den hochkontrastigen Code
  mindestens fünf Sekunden, verhindert dabei das Sperren und kann die
  Displayhelligkeit vorübergehend erhöhen; beim Schließen oder App-Wechsel
  werden Helligkeit und Sperrverhalten wiederhergestellt. Der QR-Zeitanker
  entsteht erst beim tatsächlichen Belichtungsbeginn; erneutes Filmen erzeugt
  eine neue Sequenz statt einen zeitlich veralteten Code wiederzuverwenden
- Ein gemeinsamer begrenzter GPX-Kern importiert GPX 1.0 und 1.1 aus Dateien
  sowie über „Öffnen mit“/Teilen aus WhatsApp, Komoot und anderen Apps. Er
  erhält Tracksegmente, Routen, Wegpunkte, Namen, Zeit, Höhe und bekannte
  Garmin-/Leistungsfelder im Dokumentmodell; die Navigation folgt bevorzugt
  dem Track und sonst der Route. Der Tagesexport schreibt GPX 1.1 mit
  Zeitstempel, belastbarer Höhe, vorhandener GPS-Geschwindigkeit sowie
  tatsächlich frischem Puls, Kadenz, Leistung und Temperatur atomar.
  Referenztests decken beide GPX-Versionen, Namespaces, mehrere Segmente,
  ungültige Koordinaten, XML-Escaping und Export/Import-Roundtrip ab; echter
  App-zu-App-Austausch und unabhängige Werkzeugprüfung stehen aus
- Karten-Langdruck erzeugt nach ausdrücklicher Wahl Ziel, Zwischenziel oder
  unabhängigen Wegpunkt. „Navigation beenden“ verlangt eine Bestätigung und
  entfernt nur Ziel-/Zwischenzielmarker; Wegpunkte bleiben erhalten. Unter
  Einstellungen lassen sich die unabhängigen Wegpunkte mit Name und
  Koordinaten auflisten, umbenennen und bestätigt löschen, ohne die aktive
  Route zu verändern
- Aktive Apple- und OSM/Valhalla-Fahrradrouten lassen sich direkt formen: Die Routenlinie halten
  und ziehen ergänzt an der Ablagestelle ein geordnetes Zwischenziel; Ziel- und
  Zwischenzielmarker lassen sich ebenfalls verschieben. Erst eine vollständig
  erfolgreiche Neuberechnung und atomare Speicherung übernimmt die Änderung.
  Ein neu gewähltes Ziel ersetzt das alte Ziel, behält alle vorhandenen
  Zwischenziele in ihrer Reihenfolge und lässt unabhängige Wegpunkte bestehen.
  Importierte GPX-Linien werden nicht still umgeroutet
- Live-Karte mit geplanter GPX-Linie, Fahrtrichtung/Vorausblick, eindeutigem
  Fadenkreuz-Zentrieren-Knopf und 84-Punkte-Handschuhsteuerung unten: Minus
  ganz links, Zentrieren mittig, Plus ganz rechts; separate Aktions- und
  Tab-Leisten, „Bereit“- und GPS-Punkt-Zeilen sowie die untere Sensorleiste
  wurden zugunsten der Karte entfernt
- Der abschaltbare Auto-Zoom berücksichtigt neben dem Fahrttempo auch die
  bestätigte Entfernung zum nächsten Navigationsmanöver. Ab 1.000 Metern wird
  der Ausschnitt stufenweise enger und erreicht unmittelbar vor der Abbiegung
  höchstens 500 Meter; ohne aktive Führung bleibt das bisherige
  geschwindigkeitsabhängige Verhalten erhalten
- Zentrieren stellt den sicheren Vorausblick statt einer Bildschirmmitte wieder
  her; ein gemeinsamer MapKit-Kamerapfad verankert den Fahrer auf Apple- und
  OSM-Karten gegenüber dem früheren unteren-Drittel-Anker um 15 Prozent der
  Kartenhöhe weiter unten. Die Sicherheitsgrenze setzt ihn knapp oberhalb der
  Kartenknöpfe; auf kompakten Displays wandert
  der Pfeil automatisch nach oben und hält mindestens 15 Punkte Abstand vor
  den tiefen 84-Punkte-Kartenknöpfen. Die Position wird auch ohne verfügbaren
  Fahrkurs aus der Bildschirmmitte in den unteren Kartenbereich gesetzt. Die
  geneigte 3D-Ansicht wirkt auch im Stand, ist separat abschaltbar und lässt
  sich über einen Regler von 0 bis 30 Grad anpassen. Der native Nordpfeil steht
  links und kollidiert nicht mit dem rechten Outdoor-/Indoor-Umschalter
- Garmin-artig konfigurierbares oberes Daten-Cockpit: 1, 2, 4, 6 oder 8
  Felder sind in Einstellungen wählbar; jedes Feld lässt sich im Hauptbild per
  Antippen dauerhaft auf einen Fahrt-, Höhen-, Zeit- oder Sensorwert umstellen.
  **Steigung** ist ein eigenes GPS-Feld: Es verwendet mindestens 30 Meter
  Fahrstrecke und ein geglättetes, genauigkeits- und plausibilitätsgeprüftes
  Höhenfenster, statt einen einzelnen GPS-Höhensprung als Neigung auszugeben.
  Klein, Mittel und Groß sind frei wählbare Schriftstufen; 1 Feld schlägt Groß,
  2/4 Felder Mittel und 6/8 Felder Klein vor. Jedes Feld trägt platzsparend
  seine tatsächliche Quellenklasse: GPS, Fahrtsitzung, BLE oder FTMS; VoiceOver
  nennt bei verbundenen Sensoren zusätzlich den Gerätenamen
- Dauerhaft gespeicherte Kartenwahl ausschließlich unter Einstellungen:
  Apple Karte, Apple Satellit, Apple Hybrid, interaktives OpenStreetMap und
  CyclOSM sind aktiv. OpenCycleMap erscheint nur mit gültigem
  Thunderforest-Key; auf der Fahrtkarte verdeckt kein Ebenenknopf die Route.
  Apple-Verkehr ist für die nativen Apple-Kartenstile separat zuschaltbar. Der
  erforderliche OSM-/CyclOSM-Quellenhinweis sitzt platzsparend ganz unten
  rechts, unterhalb der Kartenknöpfe
- Ein ausführliches Changelog mit Funktionsumfang, Referenzständen und ehrlich
  abgegrenzten offenen Hardware-/HealthKit-Aufgaben liegt in Einstellungen
- Die Einstellungen verwenden eine native Kategorienübersicht statt einer
  langen Einzelseite: Fahrrad/Aufzeichnung, Cockpit, Karte/Navigation,
  Historie/Statistik, Strecken/Dateien, Musik und App-Informationen öffnen
  jeweils eine eigene, thematisch begrenzte Seite
- Optionale, standardmäßig ausgeschaltete Musiksteuerung. Sie kann nur in den
  Einstellungen aktiviert werden; im Outdoor-Cockpit bleibt danach nur ein
  kleiner Doppelnotenknopf, dessen Position aus der tatsächlichen Feldanzahl
  und Schriftgröße berechnet wird und deshalb niemals ein Datenfeld überdeckt.
  Er öffnet direkt am rechten Bildschirmrand einen vertikal zentrierten,
  nur etwa 15 Prozent breiten Symbol-Mini-Player; Quelle und
  Playlists erscheinen als wegwischbares Blatt von unten. Apple-Music-
  Playlists werden nach ausdrücklicher Freigabe direkt gelesen und gestartet.
  Als zweite Quelle wählt der Nutzer genau einen Ordner aus Dateien oder
  iCloud Drive. Ein eigener Player bewahrt dessen Security-Scoped-Freigabe,
  verwendet sie ausschließlich lesend, indexiert MP3/AAC/M4A/ALAC/WAV/AIFF
  rekursiv und bietet
  Wiedergabeliste, Fortschritt, Hintergrundaudio sowie Sperrbildschirm-/
  Headsetsteuerung; die Freigabe lässt sich entfernen, ohne Dateien zu löschen.
  Spotify und Amazon Music bleiben getrennte, noch nicht verfügbare Adapter
- Ein gleich großer, kompakter Fahrtknopf sitzt am rechten Rand direkt unter
  der optionalen Musiksteuerung. Sein Menü pausiert beziehungsweise setzt fort,
  stoppt und speichert die Fahrt oder setzt Route, Zeiten und Messwerte erst
  nach Bestätigung auf 0. Stop bleibt auch nach einem Relaunch erhalten; eine
  neue Fahrt startet ausdrücklich. Ein großer Startbalken kehrt nicht zurück
- Versionierte lokale Fahrradprofile mit genau einem aktiven Rad: freier Name,
  28 verbreitete Typen einschließlich Rennrad, Gravel, Trekking, MTB,
  Lastenrad und E-Bike-Varianten, eigener Code-Vektor als Schattenbild sowie
  ein editierbarer Abroll-Durchmesser. Der berechnete Umfang wird unmittelbar
  für die bestehende BLE-CSC-Geschwindigkeitsberechnung übernommen; echte
  Sensorabnahme und dauerhafte Sensorzuordnung je Rad stehen noch aus
- Erster Zielplaner innerhalb des Aufzeichnungsbereichs: Adresse oder POI
  suchen und ab aktueller GPS-Position wahlweise Apple-Fahrradrouten oder
  OSM-basierte Valhalla-Routen einschließlich verfügbarer Alternativen
  gemeinsam auf der Karte vergleichen, über große nummerierte Kartenpunkte
  auswählen und die ausgewählte Linie übernehmen. Valhalla bietet die Profile
  Radwege bevorzugt, ausgewogen und Straße/schnell und bildet den aktiven
  Fahrradtyp auf Rennrad, Cross/Gravel, MTB oder Hybrid ab. Standard-Routing,
  Profil, Standardkarte und austauschbarer HTTPS-Endpunkt liegen unter
  Karte/Navigation; beim Übernehmen fragt die App die sichtbare Karte nochmals
  ab, ohne den Routingmotor zu verändern. Danach zeigt eine letzte
  Bestätigung Ziel, Distanz, Zeit, Anbieter und Karte; erst **Navigation
  starten** aktiviert die Route. Abbrechen lässt eine vorhandene Route samt
  Zwischenzielen unverändert
- Langdruck auf Apple- oder OSM-Karte: Kartenpunkt ausdrücklich als Ziel,
  Zwischenziel einer aktiven Route oder dauerhaft lokalen Wegpunkt übernehmen;
  Marker werden validiert und atomar gespeichert. Bis zu zwölf Zwischenziele
  werden in Einfügereihenfolge im aktiven Routenplan gespeichert; ein weiterer
  Punkt berechnet alle Abschnitte vom aktuellen Standort über jeden bisherigen
  Punkt bis zum Ziel neu, statt das vorige Zwischenziel zu ersetzen. Unter
  **Einstellungen > Strecken & Dateien > Zwischenziele verwalten** lassen sie
  sich einzeln nach oben/unten sortieren oder nach Bestätigung entfernen. Erst
  eine erfolgreiche Neuberechnung ersetzt Route und nummerierte Marker
- Erste Live-Routenführung für Apple-, OSM/Valhalla- und GPX-Linien:
  Fortschritt auf der
  Geometrie mit zustandsbehaftetem Vorwärtskorridor, nächstes Apple-Manöver
  samt Entfernung, Restdistanz, anteilige
  Restzeit und entprellte Abweichung. Die Warnung verlangt mindestens zehn
  Sekunden mit mehreren monotonen GPS-Messungen außerhalb 60 Metern, bleibt
  in der Hysteresezone stabil und endet erst innerhalb 40 Metern. Eine GPS-
  Lücke über 30 Sekunden beginnt die Prüfung neu und erlaubt dem Fortschritt
  eine kontrollierte globale Wiederaufnahme. An Kreuzungen oder Schleifen
  verhindert der lokale Suchkorridor Sprünge auf einen erst später zu
  befahrenden, räumlich nahen Routenabschnitt; kleine GPS-Rücksprünge laufen
  nicht rückwärts. Für Apple- und OSM/Valhalla-Fahrradrouten kann eine kontrollierte automatische
  Neuberechnung zugeschaltet werden: Nach aktiver Warnung wartet sie weitere
  fünf Sekunden, übernimmt nur noch nicht erreichte Zwischenziele und drosselt
  Fehler/Wiederholungen 60 Sekunden. GPX wird nie still ersetzt und bei einem
  MapKit- oder Speicherfehler bleibt die bisherige Route aktiv. Die aktive Route und ihre
  Manöver werden begrenzt, versioniert und atomar gesichert, nach App-Neustart
  wiederhergestellt und über das X ausdrücklich beendet; beschädigte
  Routensicherungen werden sicher verworfen. Eine getrennt abschaltbare
  iPhone-Haptik warnt beim bestätigten Verlassen der Route und erinnert bei
  anhaltender Abweichung höchstens alle 30 Sekunden. Eine ebenfalls getrennt
  aktivierbare iPhone-Sprachführung sagt jedes MapKit-Manöver höchstens einmal
  bei 250 Metern und einmal unmittelbar davor bei 60 Metern sowie eine
  bestätigte Abweichung einmal bis zur Rückkehr an. Lautstärke und kurzzeitiges
  Absenken anderer Audiowiedergabe sind getrennte Einstellungen; echtes
  Bluetooth-/Musik-/Fahrtverhalten, physische Haptik und Apple-Watch-Haptik
  stehen noch aus
- Einstellung „An geplante Straße kleben“ ist standardmäßig aus. Eingeschaltet
  wird nur der sichtbare Kartenpfeil in höchstens 50 m Entfernung an die aktive
  Route gelegt; Roh-GPS, Aufzeichnung und Abweichungswarnung bleiben unverändert
- Eigenes orange/schwarzes Corporate-Zeichen mit mittigem Rennrad-Vorderrad,
  steiler Gabel und angeschnittenem Rennlenker; separates Routenmotiv als Hero-Asset
- Mehrere gleichzeitige BLE-Verbindungen mit State Restoration sowie Live-Parsern
  für Heart Rate, Cycling Speed/Cadence, Cycling Power, FTMS Indoor Bike,
  Environmental-Sensing-Temperatur, Battery und Device Information;
  FTMS übernimmt außerdem Gesamtenergie in kcal, Energie pro Stunde/Minute,
  MET sowie verstrichene und verbleibende Zeit, ohne reservierte
  Ungültigwerte als Messung auszugeben. Die Trainer-Gesamtenergie steht als
  eigenes **FTMS**-Kalorienfeld im Indoor-Bereich und Cockpit zur Wahl;
  Pedalbalance sowie Temperatur stehen im Outdoor-Datenfeldmenü und im
  Indoor-Livebereich. Unter **Messquellen wählen** kann jede unterstützte
  Messgröße automatisch oder dauerhaft einem bestimmten entdeckten Sensor
  zugeordnet werden; ist die bevorzugte Quelle getrennt oder liefert keinen
  Wert, fällt der vorhandene `SensorHub` auf den zuletzt aktualisierten
  verbundenen Sensor zurück. Reale Mehrsensor-Abnahme steht noch aus
- Erste FTMS-Trainersteuerung mit expliziter Gerätewahl, Control-Point-
  Berechtigung, bestätigten Einzelbefehlen, Wertebereichsprüfung, fünf Sekunden
  Timeout, ERG, Widerstand, Steigung/Simulation, Pause und sichtbarem Not-Stopp;
  die reale Abnahme mit dem Van Rysel D100 steht noch aus
- Drei strukturierte Indoor-Vorlagen für Grundlage, Sweet Spot und VO₂max mit
  großer Restzeit, Schrittfolge, FTP-Leistung, Kadenz, Pause/Fortsetzen,
  Überspringen und bestätigtem Stopp. ERG wird ausschließlich bei vorhandener
  FTMS-Kontrolle und innerhalb des gemeldeten Trainerbereichs übertragen;
  eigene persistierte Zeitpläne verwenden denselben Ausführungskern;
  Relaunch-Wiederherstellung und echte D100-Abnahme fehlen noch
- Wiederverwendeter, von BLE und FTMS getrennter Click-V2-Kern mit strengem
  Wire-Decoder, Batterie, zwei festen Controller-Zuordnungen, Entprellung,
  Langdruck, begrenztem Reconnect und bestätigungspflichtigen virtuellen
  2–64-Gangwünschen; Lizenztexte liegen in
  [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). Der bestehende `SensorHub`
  erkennt Click V2, abonniert Notify und Indicate, sendet ausschließlich die
  belegten Initialisierungs-/Info-Schreibwerte, speichert Links/Rechts und zeigt
  Sitzung, Taste, Akku sowie Firmware/Hardware; reale Hardwareabnahme fehlt
- Dunkles Design mit orangefarbenem Akzent

## Noch nicht implementiert
- Mehrere benannte Cockpit-Layouts, alle Ziel-/Sensorwerte und getrennte Zoom-Presets; die erste frei konfigurierbare 1/2/4/6/8-Felder-Stufe ist vorhanden
- Reale iPhone-Abnahme der OSM/Valhalla-Radweg-/Straßenprofile, regionaler
  OSM-Datenqualität und eines belastbaren Produktions-Routingdienstes; Codec,
  Profilparameter, Alternativen und konfigurierbarer Testendpunkt sind
  implementiert und referenzgetestet
- Reale Abnahme der GPS-Aufzeichnung bei gesperrtem Display und nach einem
  erzwungenen App-/Telefonneustart
- Vollständige benannte Fahrtenbibliothek mit Fotos, Korrektur und Backup; die
  lokale Historie, Indoor-Kartenbibliothek, erste Diagrammdetails und lokale
  Zeitraumstatistik mit Rekorden sind vorhanden
- Benannte, segmentierte Strecken statt der derzeitigen Tagesfahrten sowie
  persistierte Sensorzusammenfassungen für die Indoor-Streckenbibliothek
- Apple-Watch-Begleit-App, HealthKit-Workout/-Route und Übergabe an Apple Fitness
- Vollständige Hardwareabnahme, dauerhafte Fahrradzuordnung und Quellenpriorität
  für standardisierte BLE-Sensoren
- Reale D100-Abnahme, Neutralstellung nach Fehlerfällen und Langzeittest der
  FTMS-Steuerung; der standardkonforme erste Steuerpfad ist vorhanden
- Zwift Click V2: reale Zwei-Controller-/Reconnect-/60-Minuten-Abnahme sowie
  Übersetzung bestätigter Gangwünsche durch den alleinigen FTMS-Besitzer;
  Protokollkern, begrenzter SensorHub-BLE-Transport und Diagnose-UI sind vorhanden
- DJI Osmo Action 5 Pro Videoimport, QR-/Timecode-/FIT-Synchronisierung und
  optionale Kamerasteuerung; das QR-Nutzdatenformat, Drift-Rechenkern und der
  FIT-Fahrtexport sind referenzgetestet. Eine erste dateibasierte
  AVFoundation-Inspektion zeigt Dauer, Auflösung, Bildrate, Codec,
  Aufnahmedatum und Timecode-Track ohne Kopie des Originals. Eine begrenzte
  Vision-Suche prüft Anfang und Ende dicht sowie den Mittelteil in Stichproben,
  validiert nur eigene QR-Nutzdaten, dedupliziert wiederholt gefilmte Codes und
  zeigt bei mindestens zwei plausiblen Ankern Offset, Drift und Restfehler;
  eine ausdrückliche Bestätigung speichert Fahrt-ID, widerrufbare
  Dateien-/iCloud-Leseberechtigung, Metadaten, Anker und Alignment atomar als
  `RideVideoLink`. Fahrtdetails zeigen und lösen den Link, ohne das
  Originalvideo zu löschen. Der verknüpfte Player führt Kartenpunkt, Tempo,
  Höhe, Puls, Trittfrequenz, Leistung und Temperatur zeitgekoppelt mit und
  markiert GPS-Lücken, statt Werte zu erfinden. Eine in 0,1 Sekunden
  einstellbare, auf ±30 Sekunden begrenzte manuelle Feinjustierung wirkt
  sofort auf Karte und Werte und wird erst nach ausdrücklichem Speichern
  atomar übernommen; Zurücksetzen erhält das ursprüngliche QR-/Drift-
  Alignment. Echte Action-5-Pro-/iCloud-Wiedergabe, optische Abnahme und
  DJI-Mimo-Abnahme fehlen noch
- Offline-Vektorkarten/OSM-Fahrradstil, Komoot-Kontosync und freiwillige Gruppenpositionen; Grenzen und Providerentscheidung sind dokumentiert
- Kalenderfortschritt, Wiederherstellung einer laufenden Einheit, Geistfahrt
  gegen eine eigene gespeicherte Fahrt, Apple-TV-App und Apple Look Around;
  drei ausführbare Vorlagen sowie lokal persistierte eigene Zeitpläne mit
  FTP-, Kadenz- und Pulszielen sind vorhanden
- Dunkle Live Activity für Lock Screen und Dynamic Island während einer Fahrt;
  die ActivityKit-/WidgetKit-Erweiterung ist geplant, aber noch nicht gebaut
- Freiwillige Gruppenfahrt mit eigener zeitlich begrenzter Standortfreigabe;
  private Google-Maps- oder Apple-„Wo ist?“-Personenpositionen können nicht über
  eine öffentliche Drittanbieter-API ausgelesen werden

## Build und Veröffentlichung
Workflow: `.github/workflows/streckenschmiede-ios.yml`

Die Pipeline nutzt die vorhandene GitHub-Environment `apple-signing` mit `IOS_DISTRIBUTION_P12_BASE64`, `IOS_P12_PASSWORD` und `IOS_ADHOC_PROFILE_BASE64`. Bundle-ID und Team-ID werden aus dem bestehenden Profil übernommen; dadurch ersetzt die App die frühere Werkbeleg-/LoRaLab-Test-App. Nach Compiler-, Profil- und Signaturprüfung werden IPA, Manifest und Store gemeinsam über GitHub Pages veröffentlicht. Ein fehlgeschlagener Build überschreibt den letzten funktionierenden Store nicht.

Geräte-Compile und signiertes Archiv teilen denselben temporären Derived-Data-
Pfad. Zusammen mit dem 90-Minuten-Limit verhindert dies, dass die langsamen
Intel-Runner einen bereits erfolgreich kompilierten Stand nur wegen einer
doppelten Release-Kompilierung kurz vor der Signatur abbrechen.
Die Grenze wurde nach CI-Lauf 141 von 60 auf 90 Minuten angehoben: Der Lauf
bestand Fahrtdetail-Referenztest, Simulator und unsigned Geräte-Compile, wurde
aber erst während des noch laufenden signierten Archivs zeitlich abgebrochen.
Der zusätzliche Screenshot- und unsigned Diagnose-Upload ist fehlertolerant,
weil GitHubs separater Artefaktdienst in Build 112 nach erfolgreich erzeugtem
Screenshot ausschließlich beim Upload ausfiel. Die lokale Screenshot-Datei
wird weiterhin in das abschließende Pages-Paket aufgenommen; dessen Upload und
die Signatur-/OTA-Prüfung bleiben releasekritisch.

Version 2.48.0, Build 168 ist der aktuelle signierte Referenzstand. Der
[Workflow](https://github.com/p1337/meshtastic-backend/actions/runs/42896345472)
bestand einschließlich Simulator, Geräte-Compile, Archiv, Apple-Signatur,
Export und Pages-Deployment. Der öffentliche Wiederabruf bestätigte Bundle
`de.p1337.LoRaLab`, Version/Build, eingebettetes Profil, ausführbare App, die
Größe 5.090.424 Byte und SHA-256
`6350175ba48beb1658b039cbeb1cba1afb6285ab2ef1f4f42864697c6bf7279f`.
Die IPA enthält außerdem Changelog und Drittanbieterhinweise des
wiederverwendeten Click-Kerns.
Die Kamera-Videoprüfpolicy ist in diesem Build zusätzlich für Timecode,
fehlenden Timecode, 120 fps und ungültige Metadaten referenzgetestet. Der
begrenzte Vision-QR-Scanplan bestand außerdem Randabdeckung, Frame-Obergrenze,
Deduplizierung und Übergabe an den robusten Alignmentkern. Der atomare
`RideVideoLink`-Store bestand Roundtrip, Ersatz, getrennte Fahrten, Löschen und
beschädigte Daten. Die zeitgekoppelte Wiedergabe bestand zusätzlich Offset-/
Drift-, GPX-/Sensor-, Interpolations-, GPS-Lücken- und Randfälle sowie die
begrenzte, rücksetzbare und atomar gespeicherte manuelle Offsetkorrektur. Eine
echte
Action-5-Pro-Datei sowie Fotos-/OTG-Auswahl, Berechtigungswiederherstellung und
optische Wiedergabeabnahme bleiben offen.
Der veröffentlichte Outdoor-Screenshot wurde zusätzlich visuell geprüft:
Kompass und Moduswahl stehen getrennt oben, das Quellen-Cockpit liegt frei,
der Positionspfeil bleibt oberhalb der unteren Kartenknöpfe. Build 155 enthält
zusätzlich bis zu zwölf geordnete, einzeln sortier- und entfernbaren
Zwischenziele, die Wegpunktverwaltung, den begrenzten Click-BLE-Transport und
seine Diagnose-UI sowie den zustandsbehafteten Vorwärtsfortschritt an
Kreuzungen und Schleifen und klassifizierte deutsche/englische
Manöversymbole, die kontrollierte automatische Apple-Neuberechnung, die
entprellte, auf höchstens 30 Sekunden begrenzte Abweichungshaptik und die
abschaltbare, nicht wiederholende iPhone-Sprachführung sowie die gefilterte
Live-Steigung; echte Steigungs-/Abweichungsfahrt-, Haptik-/Audio-,
Mehrpunktnavigation-, GPX-App-zu-App-, Click-, D100- und Kamera-Hardwaretests
bleiben offen. Der GPX-Kern bestand zusätzlich seine GPX-1.0/1.1-, Namespace-,
Segment-, Metadaten-, Extension-, Fehler- und Roundtrip-Fälle. Der Dateien-/
iCloud-Musikplayer bestand Format-, Pfad-, Deduplizierungs-, Sortier- und
Grenztests. Die Fahrtdetailreihen bestanden zusätzlich ihre Tracksegment-,
Zeit-, Distanz-, Sensorgrenz- und Reduktionsfälle. Zeitraumgrenzen, inklusive
freie Endtage, Buckets, gewichtete Summen und Rekorde sind ebenfalls
referenzgetestet. TCX-/CSV-Export und -Import bestanden außerdem ihre Segment-,
Namespace-, Sensor-, Roundtrip-, Fehler-, XML- und atomaren Schreibfälle. Der
FIT-Export bestand Header-, Längen-, CRC-, Segment-Runden-, Sensor- und
Fehlerfälle sowie die unabhängige Integritäts-/Inhaltsdekodierung durch Garmins
offizielles FIT JavaScript SDK. Der FIT-Import bestand Export/Import-Roundtrip,
Segment-, Sensor-, CRC- und Strukturfehlerfälle. Echte Garmin-/Wahoo-/DJI-
Dateien, DJI-Mimo-/Drittanbieter-, Statistik-UI-,
iCloud-, Hintergrund-, Sperrbildschirm-, Headset- und Navigationsansagen-
Abnahme bleibt offen.

Build 155 ergänzte referenzgetesteten eindeutigen Zielaustausch unter Erhalt
aller Zwischenziele und unabhängiger Wegpunkte, direkte Routenlinien-/Marker-
Bearbeitung mit geschlossener Fehlerbehandlung sowie die native gegliederte
Einstellungsnavigation. Die Ziehgesten benötigen weiterhin eine echte
iPhone-Abnahme.

Build 167 ergänzte den referenzgetesteten zweistufigen Routenstart: Kartenwahl
und finale Startbestätigung sind getrennt, Abbrechen erhält eine laufende
Route und ein neuer Entwurf erbt keine alte Kartenwahl. Die konkrete Abfolge
muss weiterhin auf einem echten iPhone geprüft werden.

Build 168 ergänzte die vollständige standardisierte FTMS-Auswertung von
Gesamtenergie, Energie pro Stunde/Minute, MET sowie verstrichener und
verbleibender Zeit. Nur eine tatsächlich vom Trainer gemeldete Gesamtenergie
wird als Kalorienwert mit FTMS-Quelle angezeigt; Outdoor- und HealthKit-
Kalorien werden nicht geschätzt. Die reale D100-Ausgabe und das Verhalten nach
einem Trainer-Neustart bleiben auf echter Hardware zu prüfen.

Build 156 ergänzt die referenzgetestete Display-Wachhaltepolicy: Der Idle-Timer
darf nur nach ausdrücklicher Einstellung bei sichtbarem Cockpit, aktiver App und
laufender oder pausierter Fahrt deaktiviert sein. Stopp, Hintergrund und das
Verlassen des Cockpits geben die Auto-Sperre frei. Der signierte Paketpfad ist
nachgewiesen; reale iPhone-, OLED- und Akkulaufzeit-Abnahme bleibt offen.

Die strukturierten Indoor-Vorlagen bestanden zusätzlich ihre Planvalidierung,
FTP-Zielskalierung, Schrittübergänge über große Zeitsprünge, Pause/
Fortsetzung, Überspringen, manuellen Stopp und regulären Abschluss. Die reale
D100-/ERG-Übertragung und Bedienung auf dem iPhone bleiben offen.

Eigene Indoor-Pläne verwenden denselben Ausführungskern. Sie können geordnet
angelegt, bearbeitet, dupliziert und nach Bestätigung gelöscht werden; der
versionierte lokale Store begrenzt Anzahl und Dateigröße und verwirft
Beschädigungen, ID-Kollisionen und ungültige Ziele geschlossen. Store-
Roundtrip, Bearbeitung, Kopie mit neuen IDs, Löschung und Fehlerfälle sind als
Referenztest im Release-Workflow verankert. Echte iPhone-Bedienung und
Wiederherstellung einer laufenden Einheit bleiben offen.

Der Garmin-Decoder wird nur als CI-Prüfwerkzeug geladen und ist nicht
Bestandteil der App; der reale Import in DJI Mimo bleibt offen.

Vor dem Gerätebuild startet die Pipeline zusätzlich die App auf einem iPhone-
Simulator mit synthetischer Testposition und erzeugt `ui-outdoor.png`. Dadurch
wird der reale Outdoor-Bildschirm pro Release visuell prüfbar; echte Geräte-
und Handschuhtests bleiben trotzdem erforderlich.
