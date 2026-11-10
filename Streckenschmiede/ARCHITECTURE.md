# Streckenschmiede – Zielarchitektur

Stand: 4. November 2026. Dieses Dokument beschreibt die geplante Architektur. Der tatsächlich nachgewiesene Produktstand steht in [README.md](README.md), der verbindliche Arbeits- und Abnahmeplan in [../TODO.md](../TODO.md).

## Produktgrenzen

- Genau zwei Hauptmodi bleiben erhalten: **Outdoor** und **Indoor**. Sie teilen
  sich einen kompakten Umschalter statt einer dauerhaften unteren Tab-Leiste.
- Routen, Historie, Statistiken, Sensoren und Einstellungen sind innerhalb
  dieser beiden Bereiche erreichbar und keine zusätzlichen Hauptmodi.
- Fitmeter Bike ist eine Funktions-Mindestlinie, keine Design- oder Codevorlage. Es werden weder fremder Code noch Texte, Grafiken oder Markenauftritt kopiert.
- Offline nutzbare Kernfunktionen, lokale Datenhaltung, kein Abo, kein Zwangskonto.
- „Fertig“ bedeutet nicht „kompiliert“, sondern angemessen auf echten Geräten, mit den betroffenen Sensoren und als signiertes OTA-Paket geprüft.

## Module und Eigentümer

| Modul | Verantwortung | Wichtige Grenze |
|---|---|---|
| `RideCore` | Sitzungszustand, Zeit, Auto-Pause, Metriken, Runden, Wiederherstellung | Keine UI- oder Bluetooth-Abhängigkeit |
| `LocationCore` | Core Location, Filterung, Spur, Höhe, Hintergrundbetrieb | Liefert Messpunkte; entscheidet nicht über Sensorpriorität |
| `SensorHub` | Scan, Pairing, mehrere Verbindungen, Parser, Reconnect, Quellenqualität | Gerätespezifische Adapter senden keine UI- oder HealthKit-Befehle |
| `TrainerCore` | FTMS-Eigentum, D100-Steuerung, ERG, Widerstand, Steigung, Sicherheitsgrenzen | Genau ein Besitzer des Trainer-Control-Points |
| `ClickBridgeCore` | Click-Protokoll, Links/Rechts, Tasten, virtuelle Gangwünsche | Sendet nie direkt Trainerkommandos |
| `RouteCore` | Zielsuche, Provider, Profile, Route, Manöver, Abweichung, Neuberechnung | Keine Bindung an einen einzelnen Karten- oder Routinganbieter |
| `MapUI` | Apple-/OSM-Darstellung, Overlays, Follow, Orientierung, Zoom | Zeichnet Routingresultate; berechnet keine Route selbst |
| `WorkoutCore` | HealthKit-Rechte, Workout-Eigentum, Watch-Spiegelung, Workout-Route | Verhindert doppelte HealthKit-Workouts |
| `Persistence` | Fahrten, Routen, Einstellungen, Sensorzuordnung, atomare Zwischenstände | Rohdaten bleiben erhalten; abgeleitete Werte sind neu berechenbar |
| `ImportExport` | GPX, FIT, TCX, CSV und Teilen | Parser isoliert und mit Referenzdateien testbar |
| `CameraAdapter` | Herstellerspezifische Kameraverbindung und Kommandos | Optional; Fehler beeinflussen Fahrt/Navigation nicht |
| `LiveGroupCore` | Freiwillige, zeitlich begrenzte Gruppenpositionen | Keine Google-/Find-My-Auslese; explizite Zustimmung, Widerruf und Ablauf sind Pflicht |

Die Oberfläche liest einen zusammengeführten, unveränderlichen `RideSnapshot`. GPS, Watch und Sensoren schreiben zeitgestempelte Rohmessungen in den jeweiligen Dienst. `RideCore` bestimmt anhand der konfigurierten Quellenpriorität und Qualität den angezeigten Wert. So werden weder Distanz noch Kalorien doppelt gezählt.

Der Core-Location-Pfad verarbeitet immer beide Delegate-Ausgänge:
`didUpdateLocations` und `didFailWithError`. Autorisierungswechsel starten oder
beenden den passenden Modus ausdrücklich; verweigerte oder ausgeschaltete
Ortung darf weder abstürzen noch eine Fahrt vortäuschen.

Die Kartenposition ist kein Nebenprodukt einer manuellen Fahrtaktion. Mit
erteilter Freigabe startet oder rekonstruiert die App automatisch die lokale
Tagesfahrt. Position, Kurs und Vorausblick bleiben in Vorder- und Hintergrund
aktuell. Während einer automatischen Pause bleibt die Ortung aktiv, damit echte
Bewegung die Tagesfahrt fortsetzen kann. Eine inaktive App ohne autorisierte
Tagesfahrt beendet die Updates.
Diese drei Modi (`foregroundLive`, `recordingBackground`, `off`) werden als
reine Policy mit Referenztests abgesichert.

## Sitzungs- und Datenmodell

Eine Fahrt hat eine stabile UUID und mindestens die Zustände `idle`, `preparing`, `recording`, `paused`, `finishing`, `finished` und `recoveryRequired`. Zustandswechsel werden vor Nebenwirkungen atomar gespeichert.

Der erste `RideSessionEngine`-Stand besitzt allein die Zustandsübergänge und
berechnet Gesamt-, Fahrt- und Pausenzeit. Er schreibt `active-ride-v1.json`
atomar in den Application-Support-Bereich: sofort bei jedem Zustandswechsel,
beim Wechsel der App in den Hintergrund und während der Fahrt spätestens alle
fünf Sekunden. Eine beim Start gefundene offene oder noch nicht exportierte
Sitzung wird `recoveryRequired` und bei gleichem lokalen Kalendertag automatisch
fortgesetzt; ein älterer Tag wird zuerst als Tages-GPX abgeschlossen. Die
aktuelle JSON-Gesamtsicherung ist ein
migrationsfähiger MVP. Vor sehr langen produktiven Aufzeichnungen wird die
Punktreihe in das vorgesehene append-orientierte kompakte Format getrennt.

Jeder akzeptierte GPS-`RideSample` kann zusätzlich den zu diesem Zeitpunkt
frischen Sensorstand für Puls, Kadenz, Leistung und Umgebungstemperatur tragen.
`SensorHub` versieht diese Messgrößen beim Empfang mit einem lokalen Zeitanker;
`RideSensorSnapshotPolicy` übernimmt schnelle Werte höchstens fünf Sekunden
und Temperatur höchstens fünf Minuten. Eine Sekunde Toleranz gleicht nur die
Callback-Reihenfolge aus. Ältere, weiter in der Zukunft liegende oder
unplausible Werte bleiben leer. Dadurch überstehen echte Sensorwerte den
atomaren Relaunch-Stand, ohne nach einer Trennung unbegrenzt weitergeschrieben
zu werden. GPS-Distanz und GPS-Geschwindigkeit werden in dieser Stufe nicht
durch BLE-/FTMS-Werte ersetzt oder doppelt gezählt.

`AutoPauseController` ist eine getrennt getestete Zustandsmaschine vor dem
Session-Engine: anhaltende GPS-Geschwindigkeit unter der einstellbaren Schwelle
pausiert erst nach der gewählten Verzögerung. Fortgesetzt wird oberhalb einer
höheren Schwelle, damit GPS-Rauschen nicht flattert. Die Zustandsmaschine kennt
einen manuellen Besitzer; Bewegung und Einstellungsänderungen dürfen eine
manuelle Pause niemals aufheben. BLE-/Watch-Geschwindigkeit folgt erst mit der
dokumentierten Quellenpriorität und ersetzt bis dahin nicht stillschweigend GPS.

Persistente Hauptobjekte:

- `Ride`: Start/Ende, Typ indoor/outdoor, Gesamt-/Fahrt-/Pausenzeit, Summen, HealthKit-ID und Abschlussstatus.
- `TrackPoint`: Zeit, Position, Genauigkeit, Höhe, Geschwindigkeit und Quelle.
- `MetricSample`: Zeit, Messart, Wert, Einheit, Quelle, Qualität und Geräte-ID.
- `RoutePlan`: Start, Ziel, Zwischenziele, Provider, Profil, Geometrie, Manöver und Höhenprofil.
- `SavedRoute`: benannte Route, Vorschau, Statistik, Importursprung und optionale Fotos.
- `SensorBond`: stabile CoreBluetooth-ID, Geräteinformationen, Fahrrad, Rollen und Nutzervorrang.
- `BikeProfile`: Die erste persistente Stufe speichert UUID, freien Namen,
  umfassenden Fahrradtyp, Abroll-Durchmesser sowie Erstellungs-/Änderungszeit
  in `bike-profiles-v1.json`. Genau ein vorhandenes Profil ist aktiv; Wechsel,
  Bearbeiten und Löschen werden atomar gespeichert. Der Durchmesser leitet den
  Radumfang für `SensorHub` ab und setzt dessen Revolutionszustand zurück, damit
  keine CSC-Messperiode zwei Räder vermischt. Gewicht, E-Bike-Konfiguration,
  dauerhafte Sensorzuordnung und Routingpräferenzen ergänzen dasselbe Modell,
  statt eine parallele Profilablage zu erzeugen.

SwiftData ist für Indizes und Metadaten vorgesehen. Große zeitliche Reihen werden kompakt und atomar dateibasiert gespeichert, damit eine lange Fahrt nicht durch tausende UI-Datenbankänderungen belastet wird. Ein migrationsfähiges Format und Roundtrip-Tests sind Pflicht, bevor produktive Daten entstehen.

Die erste aktive Navigation verwendet `RoutePlanStore`: Apple-, OSM/Valhalla- und GPX-Pläne
werden als versionierter, größen- und punktbegrenzter JSON-Umschlag atomar in
`Application Support/Streckenschmiede/active-route-v1.json` geschrieben. Beim
App-Start wird ausschließlich ein validierter Plan wiederhergestellt. Das
sichtbare X beendet die Navigation und entfernt diese Sicherung; sie ist noch
keine benannte Routenbibliothek und ersetzt nicht die spätere SwiftData-Struktur.
`RideRoutePlan.intermediatePoints` hält bis zu zwölf Zwischenziele geordnet.
Das optionale Feld bleibt innerhalb des V1-Umschlags abwärtskompatibel: Fehlt
es in einem alten Plan, wird eine leere Liste geladen und beim ersten Ergänzen
aus den vorhandenen geordneten Zwischenzielmarkern migriert.

## Metrik- und Quellenpriorität

Jede Messgröße besitzt eine eigene Priorität, keine pauschale „bestes Gerät“-Regel. Voreinstellung:

1. ausdrücklich vom Nutzer gewählter externer Sensor,
2. direkt an der Apple Watch erfasster standardisierter Fahrradsensor,
3. Apple-Watch-/HealthKit-Messung,
4. iPhone-GPS oder Barometer,
5. nachvollziehbar gekennzeichnete Schätzung.

Ein Wechsel erfolgt nur bei veralteter oder ungültiger Quelle und wird im Fahrtprotokoll markiert. Maximalwerte und Distanzen werden nicht aus zwei Quellen addiert. Berechnungen benutzen monotone Zeit, während Exporte die originale UTC-Zeit behalten.

Die erste sichtbare Quellenstufe verwendet `RideMetricSource`: Jedes Cockpit-
Feld besitzt eine semantische Quellenklasse. GPS-abgeleitete Werte, reine
Fahrtsitzungszeiten, generische BLE-Sensoren und FTMS-Trainer werden mit einem
kurzen Kennzeichen im vorhandenen Feldkopf unterschieden; es entsteht keine
zusätzliche Cockpit-Zeile. Bei externen Messungen bleibt die Geräte-ID intern
erhalten und VoiceOver nennt den normalisierten Gerätenamen. Eine fehlende
Messung behauptet keine Quelle. Apple Watch und Schätzungen sind bereits als
getrennte Klassen modelliert, werden aber erst nach dem jeweiligen echten
Messpfad angezeigt. Die spätere Prioritätswahl ersetzt dieses Modell nicht,
sondern entscheidet, welcher `RideMetricSource` je Messgröße aktiv ist.

Die GPS-Steigung ist ein bewusst getrennter, zustandsbehafteter Ableitungsweg.
`RideGradeEstimator` erhält nur bereits vom `RideSessionEngine` akzeptierte
Punkte, verlangt dabei höchstens 30 Meter horizontale und 15 Meter vertikale
Genauigkeit sowie mindestens 30 Meter Wegbasis und passt die Höhe linear über
ein auf 45 Sekunden, 120 Meter und 32 Punkte begrenztes Fenster an. Ein Sprung
über 20 Sekunden setzt den Zustand zurück; Beträge über 35 Prozent werden nicht
angezeigt. Der letzte gültige Wert wird geglättet. Nach Pause, Relaunch, Stopp
oder Reset wird bewusst erst über eine neue 30-Meter-Basis aufgebaut, damit
kein alter Hangwert als aktuell behauptet wird. Die Roh-GPS-Punkte bleiben
unverändert.

## SensorHub und unterstützte Protokollklassen

`SensorHub` nutzt einen CoreBluetooth-Central mit State Preservation/Restoration. Ein Adapter wird erst nach Service-/Characteristic-Erkennung aktiviert. Geräte werden nicht nur anhand ihres Namens erraten.

| Klasse | BLE-Service | Zielumfang |
|---|---:|---|
| Herzfrequenz | `0x180D` | BPM, RR, Kontaktstatus |
| Geschwindigkeit/Kadenz | `0x1816` | Rad-/Kurbelereignisse, Geschwindigkeit, Distanz, Kadenz |
| Leistung | `0x1818` | Watt, Balance, Drehmoment, Rad-/Kurbelereignisse und Features |
| Fitness Machine | `0x1826` | Indoor-Bike-Daten einschließlich Energie/MET/Zeit, Status, Featurebereiche, Control Point |
| Batterie | `0x180F` | Ladezustand und Warnschwellen |
| Geräteinfo | `0x180A` | Hersteller, Modell, Firmware/Hardware, soweit vorhanden |
| Umgebung | `0x181A` | Temperatur und ausdrücklich unterstützte Umgebungswerte |
| Navigation | `0x1819` | standardisierte Navigationsdaten nur nach Capability-Prüfung |

Parser behandeln optionale Flags, Little Endian, Zählerüberläufe, Zeitüberläufe, fehlende Werte und ungültige Pakete explizit. Batterie- oder Geräteinformationsdienste können parallel zu jedem Messdienst vorliegen.

Der erste `SensorHub`-Stand scannt bewusst allgemein, aktiviert Adapter aber
erst nach GATT-Dienst-/Merkmalserkennung. Er hält mehrere `CBPeripheral`-Sitzungen
parallel, verwendet einen Restore-Identifier und versucht nur ausdrücklich
gewünschte Verbindungen nach einem unerwarteten Abbruch erneut. Live unterstützt
er Heart Rate Measurement, CSC Measurement, Cycling Power Measurement, FTMS
Indoor Bike Data, Environmental-Sensing-Temperatur, Battery Level sowie
Hersteller/Modell aus Device Information. Die standardisierte Temperature-
Characteristic `0x2A6E` wird als vorzeichenbehafteter 16-Bit-Wert mit
0,01-Grad-Celsius-Auflösung gelesen; Pedalbalance und Temperatur bleiben wie
alle Messgrößen an ihre tatsächliche Sensorquelle gebunden.
Beim FTMS-Indoor-Bike-Datensatz werden Gesamtenergie in kcal, Energie pro
Stunde/Minute, MET sowie verstrichene und verbleibende Zeit in der durch die
Flags vorgegebenen Reihenfolge gelesen. Die von FTMS reservierten Maximalwerte
bleiben leer. Nur die tatsächlich gemeldete Gesamtenergie erscheint als
Kalorien mit FTMS-Quellenkennzeichen; daraus wird weder eine Outdoor-Schätzung
noch ein HealthKit-Energiewert erfunden.
Rad-/Kurbelzähler und deren 1/1024-Sekunden-Zeitbasis werden je Gerät getrennt
geführt. `SensorSourcePreferences` speichert je Messgröße optional genau eine
bevorzugte Core-Bluetooth-Geräte-ID. Ohne Vorgabe gewinnt der zuletzt
aktualisierte verbundene Sensor; mit Vorgabe gewinnt die bevorzugte Quelle nur,
wenn sie verbunden ist und einen Wert besitzt. Andernfalls wählt
`SensorSourceSelector` deterministisch den jüngsten nutzbaren Ersatz. Damit
bleibt die Auswahl testbar und führt keine zweite Bluetooth-Verwaltung ein.
Diese Livewerte dürfen weiterhin nicht ungeprüft in Fahrtstrecke oder HealthKit
doppelt eingerechnet werden.
Puls, Kadenz, Leistung und Umgebungstemperatur werden inzwischen mit ihrem
Empfangszeitpunkt in einen begrenzten `RideSensorSnapshot` für den nächsten
passenden GPS-Punkt überführt. Beim Trennen der aktiven Quelle werden Wert,
Geräte-ID und Frischezeit atomar auf eine verbundene Ersatzquelle umgestellt;
ohne Ersatz bleiben sie leer. Die Auswahl ist global je Messgröße persistent.
Dauerhafte Sensorwahl je Fahrrad, eine geordnete Liste mehrerer erlaubter
Ersatzquellen und ein protokollierter Quellenwechsel bleiben offen; die reale
Mehrsensor-Abnahme steht ebenfalls noch aus.

„Alle Fahrradsensoren“ bedeutet in der Basisschicht alle relevanten öffentlichen BLE-Standarddienste und eine erweiterbare Adapterarchitektur. Proprietäre Gerätefamilien wie manche Radar-, Licht-, Reifendruck-, E-Bike-, elektronische Schalt- und Kamera-Systeme benötigen jeweils dokumentierte Protokolle, Lizenzprüfung und echte Hardware. Reines ANT+ ist auf dem iPhone nicht nativ erreichbar; es braucht Dual-BLE oder einen getesteten Bridge-Adapter. Diese Grenzen werden in der UI sichtbar, nicht verschwiegen.

## D100 und Click V2

Der D100 wird über FTMS durch `TrainerCore` gesteuert. Vor jedem Control-Point-Kommando werden Support, Bereich, Schreibart und aktuelle Steuerberechtigung geprüft. Timeout, Verlust der Kontrolle und Not-Stopp gehen in einen sicheren Zustand.

Der erste vertikale Steuerpfad trennt das reine, referenzvektorgeprüfte
`FTMSControl`-Codec vom Core-Bluetooth-Transport in `SensorHub`. Ein Nutzer
wählt genau einen verbundenen FTMS-Trainer als Kommandobesitzer. Der Control
Point `0x2AD9` wird erst nach aktivierten Indikationen freigegeben. Jeder Befehl
wartet exklusiv auf die zugehörige `0x80`-Antwort; nach fünf Sekunden, einem
Schreibfehler, Trennung oder Fitness-Machine-Status `0xFF` werden laufender
Befehl und Steuerberechtigung verworfen. Widerstand (`0x04`), Ziel-Leistung
(`0x05`) und Ziel-Inklination (`0x03`) benutzen die gelesenen Bereichsmerkmale.
Indoor-Bike-Simulation (`0x11`) ist zusätzlich auf −10 bis +15 Prozent
begrenzt. Start, Pause und Stopp werden niemals als erfolgreich angezeigt,
bevor der Trainer sie bestätigt. Diese Stufe ist noch kein D100-Hardwarebeweis;
automatische Neutralstellung und physische Fehlerfälle bleiben Teil der
Geräteabnahme. Bei weiterem Ausbau wandert die Zustandsmaschine hinter die
bereits definierte `TrainerCore`-Grenze; `SensorHub` bleibt BLE-Transport.

Der erste Click-Schritt verwendet den MIT-lizenzierten reinen Kern aus
`origin/codex/clickbridge-ios`, dokumentiert in `THIRD_PARTY_NOTICES.md`. Er
enthält nur die belegten GATT-Kennungen, die Schreib-Whitelist `RideOn` und
Device-Info, einen größenbegrenzten Protobuf-Wire-Decoder, Batterie/Identität,
zwei getrennte Zuordnungen und Tastenzustände, begrenzten Reconnect sowie den
Sitzungsautomaten. Malforme, gekürzte, doppelte oder fehlende Bitmaps schlagen
geschlossen fehl und dürfen niemals einen Tastendruck erzeugen. Diese reine
Stufe besitzt weder `CBCentralManager` noch einen FTMS-Control-Point.

Der BLE-Adapter läuft inzwischen im bereits vorhandenen einzelnen `SensorHub`;
es gibt absichtlich keinen zweiten Central Manager. Er erkennt belegte
Herstellerkennung, Namen oder Dienst, entdeckt ausschließlich die bekannten
Click-Dienste zusätzlich zu den Standardsensoren, verlangt sowohl Notify als
auch Indicate und sendet ausschließlich die zwei Werte der Schreib-Whitelist.
GATT- und Handshake-Fristen, eine auf vier Einträge begrenzte
Write-without-response-Warteschlange und maximal acht exponentielle
Reconnect-Versuche verhindern Endlosschleifen. Die Links-/Rechts-Zuordnung
wird aus der Herstellerkennung vorgeschlagen, als Controller-UUID persistiert
und kann in der Indoor-Gerätezeile bewusst ersetzt werden. Sitzung, letzte
gültige Taste, Akku, Firmware, Hardware und Fehler sind dort sichtbar. Dieser
Transport hat weiterhin keinen FTMS-Schreibzugriff; die reale Zwei-Click-
Hardware- und 60-Minuten-Abnahme ist offen.

Click-Tasten erzeugen ausschließlich `ClickGearIntent`-Ereignisse. Das reine
Gangmodell akzeptiert 2 bis 64 streng steigende Übersetzungen, begrenzt
Schaltfrequenz und Wertebereich und ändert den gespeicherten Gang erst nach
einer passenden `trainerCoreAccepted`-Bestätigung. Nur `TrainerCore` darf
diesen Wunsch später in ein durch Fähigkeiten und Wertebereiche erlaubtes
FTMS-Ziel übersetzen. Dadurch konkurrieren Click und Trainingsprogramm nicht
um die Trainerverbindung. CI prüft Referenzvektoren, jede deklarierte Taste,
Fehlpakete, Zuordnung, Entprellung/Langdruck, Reconnect, Sitzung und
Ganggrenzen; das ist kein Hardwarebeweis.

## Apple Watch, HealthKit und Apple Fitness

`WorkoutCore` entscheidet vor Fahrtbeginn über genau einen Eigentümer:

- Mit geeigneter Apple Watch: primäre `HKWorkoutSession` auf watchOS, gespiegelte Session auf iOS. Start/Pause/Stop und Live-Werte bleiben synchron.
- Ohne Watch: primäre Workout-Session auf dem iPhone.

Gespeichert werden nach Freigabe ein Rad-Workout und eine zugeordnete `HKWorkoutRoute`. Zeitbezogene, tatsächlich verfügbare HealthKit-Typen umfassen aktive Energie, Fahrraddistanz, Herzfrequenz, Geschwindigkeit, Kadenz und Leistung. FTP wird von HealthKit/Watch gelesen oder nur nach Apples Regeln und belegbarer Quelle geschrieben. Auf-/Abstieg und weitere Zusammenfassungen werden als unterstützte Workout-Metadaten oder app-lokal gehalten, nicht in unpassende Datentypen gezwungen.

Apple Fitness erhält Drittanbieterfahrten über HealthKit-Workout- und Aktivitätsdaten. Es gibt keine erfundene direkte Fitness-Schreibschnittstelle. Abgelehnte HealthKit-Rechte sind normale Zustände; die Fahrt bleibt lokal funktionsfähig.

## Routing und Karten

`RouteProvider` liefert ein gemeinsames Modell aus Geometrie, Manövern, Distanz, Zeit, Höhenprofil, Warnungen und Providerhinweis.

- `AppleCyclingRouteProvider`: verwendet MapKit `.cycling`, wenn Betriebssystem und Region es unterstützen. Apple bietet dabei ein hochwertiges Fahrradprofil, aber keine Streckenschmiede-Regler für Straßenanteil oder Untergrund.
- `ValhallaRouteProvider`: OSM-basiert und für die verlangten Profile. Die erste implementierte Stufe leitet `bicycle_type`, `use_roads`, `use_hills` und `avoid_bad_surfaces` aus aktivem Rad und gewähltem Profil ab. Fähren, Treppen und weitere Feinregler bleiben eine spätere ausdrücklich getestete Erweiterung.
- GPX-Provider: folgt der importierten Linie entweder unverändert oder lässt sie nach ausdrücklicher Wahl auf das Wegenetz anpassen.

Der erste vertikale RouteCore-Pfad bleibt innerhalb des Aufzeichnungsbereichs:
Eine MapKit-Suche löst Adresse oder POI auf und die aktuelle GPS-Position ist
der Start. Danach fordert der ausgewählte Provider entweder über
`MKDirections` `.cycling` oder per HTTPS-POST eine Valhalla-Fahrradroute an.
Valhalla liefert Polyline6, deutsche Manöver und bei genau zwei Punkten bis zu
zwei Alternativen; Mehrpunktanfragen setzen `alternates` bewusst auf null.
Angezeigt werden tatsächliche Distanz, erwartete Zeit, Providerhinweise und die
gelieferten Alternativen gemeinsam auf derselben Karte. Große nummerierte
Routenpunkte und die zugehörigen Detailzeilen ändern dieselbe Auswahl; erst die
ausdrückliche Bestätigung übernimmt die
Polyline in das gemeinsame Kartenmodell; dadurch erscheint sie identisch auf
Apple-, OSM- und CyclOSM-Ebenen. Vor der Aktivierung fragt die App nochmals,
welche Kartenebene sichtbar sein soll; diese Wahl ändert den Routingprovider
nicht. `RouteActivationConfirmation` hält den ausgewählten Plan und die Karte
anschließend nur als flüchtigen Entwurf. Eine getrennte letzte Bestätigung
zeigt Ziel, Distanz, Zeit, Routinganbieter und Karte; erst danach darf die UI
den Plan aktivieren. Abbrechen oder ein neuer Entwurf verwerfen alle
vorgemerkten Werte und lassen eine bisherige Route unverändert.
Apple bietet keine Streckenschmiede-Regler für Gravel, Untergrund oder
Straßenanteil; dort werden sie nicht simuliert.

`RideRoutePlan` speichert zusätzlich stabile Provider- und Profilkennungen.
Zielaustausch, geordnete Zwischenziele, gezogene Linie/Marker und kontrollierte
Neuberechnung verwenden dadurch denselben Provider und dasselbe Profil weiter.
Altstände ohne diese Kennungen werden anhand des bisherigen Providertexts
kompatibel Apple oder Valhalla zugeordnet.

Die ausgewählte Route wird als providerneutrales `RideRoutePlan` aus Punkten,
Distanz, Zeit und geordneten `RouteManeuver`-Anweisungen gehalten. Der reine,
getestete `NavigationProgressEngine` projiziert die Live-Position auf das
nächste Routensegment und liefert Fortschritt, Restdistanz, anteilige Restzeit,
nächstes Manöver und Querabstand. Der davon getrennte reine
`RouteDeviationMonitor` verlangt mehrere monotone Positionsmessungen und zehn
anhaltende Sekunden außerhalb 60 Metern. Die Warnung bleibt zwischen 40 und
60 Metern stabil und endet erst innerhalb 40 Metern; eine Messlücke über 30
Sekunden beginnt die Eintrittsprüfung neu, rückwärts eintreffende Zeitstempel
werden ignoriert. Wechsel oder Ende des Plans setzen den Zustand zurück.
`RouteProgressTracker` führt zusätzlich den zuletzt bestätigten
Längsfortschritt. Bei normalen, monotonen GPS-Folgemessungen wird die Geometrie
nur 60 Meter rückwärts und mindestens 75 Meter beziehungsweise mit einer
Obergrenze von 25 m/s vorwärts abgesucht. Dadurch gewinnt an Kreuzungen,
Schleifen und dicht parallelen Abschnitten nicht mehr ungeprüft der global
räumlich nächste, aber erst später zu befahrende Routenabschnitt.
Rückwärtsrauschen verringert den bestätigten Fortschritt nicht. Nach einer
Messlücke über 30 Sekunden wird bewusst wieder global gesucht, damit eine
lange Unterbrechung nicht an einem veralteten Korridor hängen bleibt.
Planwechsel setzen Fortschritt, Abweichungsmonitor und Neuberechnungszustand
gemeinsam zurück. `RouteReroutePolicy` ist eine MapKit-unabhängige zweite
Schutzstufe: Nach aktiver Abweichungswarnung verlangt sie weitere fünf Sekunden
monotone Messzeit, verhindert Parallelaufrufe und drosselt neue Versuche für
60 Sekunden. Nur ein gespeicherter Apple- oder OSM/Valhalla-Fahrradplan darf
automatisch durch denselben Provider ersetzt werden. Der neue Plan beginnt an
der unveränderten aktuellen GPS-Position,
behält in Reihenfolge alle noch nicht passierten Zwischenziele und das Endziel;
GPX und andere Provider bleiben unangetastet. Berechnung und Persistenz müssen
vollständig erfolgreich sein, sonst bleibt der alte Plan aktiv. Eine während
des asynchronen MapKit-Aufrufs beendete oder gewechselte Route darf durch die
späte Antwort nicht wieder erscheinen. `RouteWarningHapticPolicy` bleibt
ebenfalls MapKit- und UI-unabhängig: Sie erzeugt beim Eintritt in eine bereits
bestätigte sichtbare Abweichungswarnung genau einen Cue und danach frühestens
alle 30 Sekunden einen weiteren. Nicht monotone Messzeiten, deaktivierte
Haptik und eine inaktive Warnung erzeugen nichts; Rückkehr zur Route setzt nur
die Erinnerung zurück. SwiftUI übersetzt ausschließlich diese Cues in die
iPhone-Warnhaptik. Die iPhone-Sprachführung besitzt einen getrennten begrenzten
Pfad; Apple-Watch-Haptik bleibt eine spätere Stufe. Kreuzungs-, Abweichungs-
und Mehrpunktfahrten sowie die physische Haptik und Audioausgabe müssen real
abgenommen werden.

Die Valhalla-Provider-URL ist unter Karte/Navigation konfigurierbar und muss
eine vollständige HTTPS-Adresse ohne eingebettete Zugangsdaten, Query oder
Fragment sein. Der vorläufige FOSSGIS-Endpunkt ist sichtbar als begrenzter
öffentlicher Testdienst ohne SLA gekennzeichnet. Streckenschmiede sendet einen
eindeutigen Client-/User-Agent, drosselt Prozessanfragen auf ungefähr eine pro
Sekunde und hält identische Antworten höchstens eine Stunde in einem auf 64
Einträge begrenzten Speicher-Cache. Das ersetzt keinen Produktionsvertrag;
öffentlicher Produktivbetrieb benötigt einen verlässlich selbst betriebenen
oder beauftragten Valhalla-Dienst. Start, Ziel und Zwischenziele verlassen bei
diesem Provider das Gerät; die Oberfläche weist vor der Nutzung darauf hin.

GPX ist zugleich die erste Interoperabilitätsschicht zu WhatsApp, Dateien und
Komoot. Die App registriert einen GPX-Dokumenttyp und verarbeitet externe
Dokument-URLs über denselben Parser wie den Dateiauswahldialog. `GPXCodec` ist
der einzige Import-/Exportkern: Er begrenzt Datei- und Punktzahl, deaktiviert
externe XML-Entitäten, versteht GPX 1.0/1.1 samt Namespace-Präfixen und hält
Tracksegmente, Routen, Wegpunkte, Namen, Zeit, Höhe sowie bekannte
Herzfrequenz-, Kadenz-, Temperatur-, Leistungs- und Geschwindigkeitsfelder in
einem Foundation-Modell. Die Kartenintegration projiziert daraus bewusst nur
die bevorzugte Track- beziehungsweise ersatzweise Routengeometrie; sie besitzt
keinen zweiten XML-Parser. Tagesfahrten werden über denselben Kern atomar als
GPX 1.1 geschrieben. `RideSampleGPXMapper` übernimmt dabei neben GPS-Zeit,
Position, belastbarer Höhe und Geschwindigkeit nur die bereits zeitlich
gefilterten Puls-, Kadenz-, Leistungs- und Temperaturwerte aus dem
Wiederherstellungsstand. Fahrtdiagramme, TCX/CSV/FIT und Action-Video lesen
damit dieselbe GPX-Rohdatenquelle statt einer parallelen Sensorablage.
Unbekannte Extensions bleiben eine spätere verlustfreie
Roundtrip-Stufe. Eine Kontosynchronisation mit Komoot wird nicht aus
undokumentierten Web-Endpunkten gebaut; bis zu einer offiziellen
Partnervereinbarung bleibt es beim lokalen Dateiaustausch.

`RideFileExporter` ergänzt denselben `GPXDocument`-Rohdatenpfad für
abgeschlossene Fahrten, statt GPX ein zweites Mal zu parsen. TCX bildet eine
Fahrradaktivität mit je einem `Track` pro GPX-Segment, monotoner UTC-Zeit,
Position, Höhe, kumulierter Distanz sowie vorhandenen Puls-, Kadenz-, Tempo-
und Leistungswerten ab. Da TCX eine Zeitreihe behauptet, schlagen fehlende
oder rückwärts laufende Punktzeiten geschlossen fehl. CSV erhält stabile
Spalten für Segment/Punkt, UTC, Position, Höhe und alle bekannten
Sensorfelder; fehlende Messungen bleiben leer. Beide Formate begrenzen
Punktzahl und Größe, validieren Koordinaten und schreiben ausschließlich in
einen normalisierten temporären Exportnamen. Sie verändern weder GPX noch
Archiv. `RideFileImporter` liest TCX-Activities und -Courses mit Namespace-
Präfixen, Trackgrenzen und bekannten Sensorfeldern sowie ausschließlich das
dokumentierte CSV-Spaltenschema zurück in dasselbe `GPXDocument`. Der
Security-Scoped Datei-/Share-Sheet-Pfad wählt anhand der Erweiterung und bei
XML anhand der Wurzel; Karte und Navigation erhalten weiterhin nur das
gemeinsame Dokumentmodell. TCX-/CSV-Dateien bleiben auf 50 MB und 250.000
Punkte begrenzt, XML-Entitäten deaktiviert und unbekannte oder unplausible
CSV-Schemata schlagen geschlossen fehl.

FIT bleibt auf demselben `GPXDocument`, kein zweiter Fahrtspeicher.
`FITActivityEncoder` schreibt ausschließlich öffentlich
dokumentierte Standardnachrichten: `file_id`, Timer-Start/-Stop, einen
`record` je Streckenpunkt, ein `lap` je GPX-Segment sowie genau eine
Cycling-`session` und `activity`. Distanzen springen nicht über Segmentlücken;
Session-Gesamtdistanz und Timerzeit summieren nur innerhalb der Segmente.
Position, UTC, Distanz sowie vorhandene Höhe, Geschwindigkeit, Puls, Kadenz,
Leistung und Temperatur werden mit den FIT-Skalierungen geschrieben; fehlende
Sensorwerte verwenden die definierten Invalid-Werte und werden nicht als Null
erfunden. Fehlende/rückwärts laufende Zeit, Werte außerhalb FIT-Epoche oder
UInt32-Skalierung und übergroße Dateien schlagen geschlossen fehl. Interne
Tests prüfen Header, Datenlänge, beide CRCs, Nachrichtenzahlen, Runden und
Sensorrohwerte. Der Release-Workflow erzeugt zusätzlich eine echte
Referenzdatei und dekodiert sie unabhängig mit Garmins offiziellem FIT
JavaScript SDK 21.217.0. Das SDK ist ausschließlich ein temporäres CI-
Prüfwerkzeug und wird nicht in die iPhone-App eingebunden oder ausgeliefert.
`FITActivityDecoder` liest Activity-Records aus kleinen und großen Byte-
Reihenfolgen, lokale Neudefinitionen, komprimierte Zeitstempel und verkettete
FIT-Dateien. Signatur, Größen und CRCs werden vor der Datennutzung geprüft.
Unbekannte Nachrichten und Developer-Felder werden ausschließlich mit ihrer
deklarierten Größe übersprungen; ohne öffentliches Profil erhalten sie keine
erfundene Bedeutung. Standard-Records liefern Position, UTC, Höhe,
Geschwindigkeit, Puls, Kadenz, Leistung und Temperatur; Lap-Grenzen werden zu
GPX-Segmenten. Unvollständige oder ungültige Positionspaare werden nicht als
Route ausgegeben. Reale Garmin-/Wahoo-/DJI-Dateien, der Import des eigenen FIT
in DJI Mimo und andere Drittanbieter-Apps bleiben separate Abnahmefälle.

Kartenanzeige und Routing sind getrennt. Apple MapKit bleibt die sichere Standarddarstellung. Eine OSM-Darstellung benötigt sichtbare Attribution und einen geeigneten Vector-Tile-Anbieter oder eigene Kacheln. Die öffentlichen `tile.openstreetmap.org`-Server erlauben kein Offline-Prefetch und bieten keine Verfügbarkeitsgarantie; deshalb werden sie nicht als Offline-Backend verwendet.

Die erste Online-Ebenenstufe verwendet einen ausschließlich in den Einstellungen
liegenden, gespeicherten Kartenwähler. Dadurch verdeckt auf der Fahrtkarte kein
Ebenenknopf die Route oder Fahrposition. Apple Standard, Satellit und Hybrid bleiben native MapKit-Stile.
OpenStreetMap Carto wird ausschließlich für die gerade sichtbare interaktive
Ansicht über einen identifizierten, HTTP-Cache-Regeln respektierenden Client
geladen, zeigt die Attribution dauerhaft und bietet keinerlei Prefetch oder
Offline-Download. CyclOSM nutzt denselben begrenzten Client als offene,
fahrradorientierte Online-Ebene und bleibt technisch sowie namentlich von
OpenCycleMap getrennt. OpenCycleMap ist als Thunderforest-Ebene
vorbereitet, aber ohne einen 32-stelligen gültigen Provider-Key deaktiviert.
Ein Schlüssel wird nie in Git eingecheckt; Kosten- und Kontowahl bleiben eine
explizite Produktentscheidung.

### Zoom- und Follow-Modell

Zoom wird als sichtbare Breite/Höhe in Metern statt als anbieterspezifische Kachelstufe gespeichert. Voreinstellungen: **Nah**, **Fahrt**, **Vorausblick**, **Übersicht** und **Benutzerdefiniert**. Jede Ansicht kann ein eigenes Preset haben.

- Pinch/Scroll setzt `manualOverride` und pausiert automatisches Follow.
- Zentrieren aktiviert Follow erneut.
- Auto-Zoom bleibt abschaltbar und verwendet dieselbe gespeicherte
  Meterbreite wie der manuelle Zoom. `MapCameraPolicy` erweitert bei 15 km/h
  den Ausschnitt auf mindestens 1.500 Meter und bei 30 km/h auf mindestens
  2.500 Meter. Liefert der bestätigte `NavigationProgress` ein nächstes
  Manöver, begrenzen feste, referenzgetestete Schwellen den Ausschnitt bei
  1.000/500/200/80 Metern auf höchstens 1.800/1.200/750/500 Meter. Dadurch
  bleibt das Verhalten ohne Navigation unverändert und ungültige oder
  negative Manöverdistanzen beeinflussen die Kamera nicht. Routenkrümmung und
  eine echte Fahrabnahme der Übergänge bleiben spätere Stufen.
- Fahrtrichtung oben nutzt geglätteten Kurs; bei Stillstand wird nicht unruhig gedreht.
- Die Fahrtkarte füllt die verfügbare Aufzeichnungsfläche bis an den oberen Bildschirmrand. Messwerte und Fahrtaktionen liegen als kompakte kontrastreiche Overlays darauf; es gibt keine separate dauerhaft sichtbare „Bereit“- oder GPS-Punkt-Zeile.
- Die Karte behält ihre bildschirmfüllende Geometrie und wird für die Statusleiste niemals nach unten verschoben. Es gibt keinen vollbreiten Statusleistenbalken; ein kleiner, ohne eigene Layoutfläche unter der Uhr liegender Material-Schleier lässt die Karte sichtbar weiterlaufen. Der native MapKit-Kompass wird als eigener `MKCompassButton` links verankert; Outdoor, Indoor und Einstellungen liegen rechts in derselben Zeile. Diese Zeile wird höher und vertikal zwischen Dynamic Island/Statusbereich und dem direkt anschließenden Cockpit ausgemittelt. Die textliche Meldung „Karte verschoben“ entfällt, der orange/weiße Zustand des Zentrieren-Knopfs genügt.
- Die Aufzeichnung startet zunächst als automatische lokale Tagesfahrt. Nach Standortfreigabe wird die atomar gesicherte Sitzung desselben Kalendertags fortgesetzt oder neu begonnen. Auto-Pause trennt Stillstand; ein Tageswechsel exportiert den alten Tag und eröffnet den neuen. Ein großer Startbalken oder eine dauerhafte Fahrt-Aktionsleiste existiert nicht. Ein einzelner kompakter Fahrtknopf sitzt am rechten Kartenrand unter der optionalen Musiksteuerung und öffnet Pause/Fortsetzen, Stoppen/Speichern sowie ein bestätigtes Zurücksetzen von Route, Zeiten und Messwerten. Manueller Stopp wird für den aktuellen Tag gespeichert und verhindert automatische Wiederaufnahme bis zum ausdrücklichen Neustart; Zurücksetzen löscht die aktuelle GPX/Metadaten sicher und beginnt eine leere neue Fahrt. Alle Aktionen nutzen denselben `RideSessionEngine`-Zustand. Planung, Import, Export/Teilen und Kamera-Sync liegen in Einstellungen.
- Im Vorausblick wird die native MapKit-Kamera nach der 2D-/3D-Projektion so verschoben, dass die unveränderte GPS-Koordinate horizontal mittig gegenüber dem früheren unteren-Drittel-Anker um 15 Prozent der Kartenhöhe weiter unten liegt. `MapCameraPolicy` berechnet den Anker aus der tatsächlichen Kartenhöhe und begrenzt ihn knapp oberhalb der reservierten Bedienzone: Marker-Radius plus mindestens 15 Punkte Abstand vor den 84-Punkte-Trefferflächen. Apple- und regelkonforme OSM-Rasterebenen verwenden denselben `MKMapView`-Kamerapfad, damit Zoom, Neigung und Providerwechsel die Position nicht unter die Knöpfe schieben. Fehlt ein Fahrkurs, wird die Bildschirmoberkante als stabile Bezugsrichtung verwendet. Die Nutzerstufe 0–30 Grad wird auf 0–60 Grad MapKit-Pitch abgebildet, sodass 30 Grad eine deutlich geneigte, aber noch fahrbare Perspektive ergibt.
- Die untere Kartensteuerung ist symmetrisch und handschuhtauglich: Minus direkt unten links, Fadenkreuz-Zentrieren unten mittig und Plus direkt unten rechts. Alle drei Knöpfe besitzen eine unsichtbare 84 × 84 Punkte große Trefferfläche bei einem ruhigen 58-Punkte-Kreis. Nur ein aktives Manöverbanner liegt mit eigenem Abstand darüber.
- Outdoor, Indoor und Einstellungen teilen sich rechts oben einen kompakten Modus-Umschalter. Die untere Tab-Leiste entfällt vollständig, damit die Karte bis an den unteren Bildschirmrand reicht.
- „An geplante Straße kleben“ ist eine reine Darstellungshilfe und standardmäßig aus. In der ersten Stufe darf sie nur den sichtbaren Positionspfeil innerhalb einer engen Schwelle auf die aktive Routengeometrie projizieren. Roh-GPS, gespeicherte Spur und Abweichungslogik verwenden immer die unveränderte Messung. Allgemeines Street-Matching gehört in einen austauschbaren Provider und darf niemals still aktiviert werden.
- Das obere Outdoor-Cockpit besitzt genau 1, 2, 4, 6 oder 8 sichtbare Felder. Die Anzahl wird in Einstellungen gewählt; jedes Feld besitzt eine stabile Slot-ID und kann im Hauptbild per Menü unabhängig auf einen verfügbaren Fahrt-/Sensorwert gelegt werden. Klein, Mittel und Groß sind persistente, ausdrücklich wählbare Typografiestufen. Beim Wechsel der Feldanzahl wird 1→Groß, 2/4→Mittel und 6/8→Klein vorgeschlagen; anschließend hat die Nutzerwahl Vorrang. Der erste persistente Stand nutzt acht versionierbare UserDefaults-Slots und stabile `RideDataField`-Kennungen; unbekannte Kennungen fallen auf sichere Slot-Standardwerte zurück. Mehrere benannte Layoutprofile folgen später.
- `MKMapView.showsTraffic` ist eine optionale Apple-Kartenfähigkeit. Sie wird nur für Apple Standard, Satellit und Hybrid zugesagt; externe OSM-Rasterebenen besitzen keine behauptete Apple-Verkehrsabdeckung.
- GPS-Steigung, Puls, Kadenz, Leistung, Pedalbalance, BLE-Umgebungstemperatur und Sensorakku sind reguläre wählbare Datenfelder. Die Steigung zeigt erst nach einer belastbaren mindestens 30 Meter langen Höhenbasis einen geglätteten Prozentwert und bleibt bei ungenauer, veralteter oder unplausibler Messung ohne behauptete Quelle. Eine zusätzliche untere Sensorleiste darf die freie Kartenfläche und die Fahrtaktionen nicht verkleinern.
- Die GPS-Position besitzt im Follow-Modus eine exklusive Schutzzone. Untere Overlays melden ihre reservierte Höhe an `MapCameraPolicy`; der native Kartenpfad verschiebt den unveränderten Positionspunkt bei Bedarf weiter nach oben. Cockpit, Manöverbanner, Kamera, Musik und Bedienelemente dürfen nicht über diese Zone gelegt werden.
- `RideDisplayAwakePolicy` ist die einzige Entscheidung für das optionale
  Wachhalten des Fahrtbildschirms. Der UIKit-Idle-Timer wird nur deaktiviert,
  wenn der Nutzer den Schalter ausdrücklich gesetzt hat, das Fahrtcockpit
  sichtbar ist, die App aktiv im Vordergrund ist und `RideSessionEngine` eine
  laufende oder pausierte Fahrt meldet. Stopp, Inaktivität, Hintergrund oder
  das Verlassen des Hauptbilds
  geben die Auto-Sperre sofort frei. Der Kamera-Sync darf den Timer weiterhin
  nur für seine isolierte Vollbildbelichtung vorübergehend überschreiben und
  stellt den vorherigen Zustand danach wieder her.

Offline- und Integrationsentscheidungen stehen ausführlich in [ROUTES_MAPS_INTEGRATIONS.md](ROUTES_MAPS_INTEGRATIONS.md). MapLibre/PMTiles ist die Zielrichtung für lokale Vektorkarten; öffentliche OSM-Standardkacheln werden nicht vorgeladen.

## Navigation

Die Navigation führt einen Fortschrittszeiger entlang der Route und berechnet
Querabstand sowie plausiblen Vorwärtsfortschritt. GPS-Rauschen allein löst
keine Neuberechnung aus. Eine anhaltende Abweichung erzeugt zuerst eine
Warnung. Nur wenn die Einstellung aktiv ist und der Plan von Apple Fahrrad
stammt, fordert die zweite zeitliche Schutzstufe danach eine neue Route vom
aktuellen Punkt über noch offene Zwischenziele zum Ziel an. GPX bleibt eine
unveränderte Referenzlinie; fehlgeschlagene Neuberechnung verwirft niemals den
bisherigen Plan.

Der erste Haptikpfad ist bewusst nur die iPhone-Abweichungswarnung. Er ist
abschaltbar und zeitlich begrenzt; er gibt keine Abbiegerichtung vor. Manöver
werden auf dem iPhone optional über `NavigationSpeechPolicy` gesprochen. Die
reine Policy verwendet ausschließlich den bereits bestätigten Routenfortschritt
und MapKits lokalisierten Anweisungstext: pro Manöver höchstens eine Ansage bei
250 Metern und eine bei 60 Metern. Eine bestätigte Abweichung hat Vorrang und
wird bis zur Rückkehr genau einmal gesprochen; nicht monotone Messungen und
wiederholte GPS-Punkte erzeugen keine Warteschlange. `NavigationSpeechController`
hält den `AVSpeechSynthesizer` über die vollständige Ansage, verwendet den
iOS-Modus `voicePrompt` und aktiviert `duckOthers` nur nach einem getrennten
Nutzerschalter vorübergehend. Nach Abschluss oder Abbruch wird die Audio-
Session mit `notifyOthersOnDeactivation` freigegeben. Apple-Watch-Haptik bleibt
eine getrennte spätere Stufe. Sicherheitsrelevante Hinweise bleiben kurz; die
Karte darf während der Fahrt keine kleinen Pflichtbedienelemente verlangen.

Primärquellen:

- <https://developer.apple.com/documentation/avfaudio/avspeechsynthesizer>
- <https://developer.apple.com/documentation/avfaudio/avaudiosession/mode-swift.struct/voiceprompt>
- <https://developer.apple.com/documentation/avfaudio/avaudiosession/categoryoptions-swift.struct/duckothers>

## Indoor-Trainingspläne und Geistfahrt

Ein `TrainingPlan` besteht aus geordneten Abschnitten mit Dauer oder Distanz,
Zielbereichen und Übergangsregeln. Die Ausführung erzeugt nur deklarative
Trainerziele; ausschließlich `TrainerCore` prüft FTMS-Fähigkeiten, Grenzen,
Control-Point-Eigentum und Not-Stopp.

Die erste ausführbare Stufe bildet das als reine Foundation-Typen
`IndoorWorkoutPlan`, `IndoorWorkoutStep` und `IndoorWorkoutSession` ab. Drei
stabile integrierte Vorlagen decken Grundlage, Sweet Spot und VO₂max ab. Jeder
Schritt besitzt eine begrenzte Dauer und optionale FTP-, Kadenz- und Pulsziele;
ungültige Pläne starten nicht. Die Sitzung unterscheidet Leerlauf, Lauf,
manuelle Pause, manuellen Stopp und regulären Abschluss. Zeitrücksprünge dürfen
keinen negativen Fortschritt erzeugen, große Ticks können mehrere Schritte
sicher durchlaufen und Restzeit bleibt über Pause/Fortsetzung erhalten.
Die SwiftUI-Ausführung sendet ein FTP-basiertes ERG-Ziel nur nach bewusst
erteilter FTMS-Kontrolle, gemeldeter Power-Fähigkeit, freiem Befehls-Slot und
geklammert auf den vom Trainer gemeldeten Bereich. Ohne diese Voraussetzungen
bleibt es eine Zielanzeige; kein zweiter Codepfad umgeht `SensorHub` und
`FTMSControlCodec`.

Eigene Trainingspläne verwenden dieselben validierten Kernmodelle und liegen
als schema-versionierter JSON-Umschlag atomar in
`Application Support/Streckenschmiede/indoor-workout-plans-v1.json`. Der Store
akzeptiert höchstens 50 Pläne beziehungsweise 1 MiB, verlangt eindeutige Plan-
und Abschnitts-IDs und sperrt die stabilen IDs der integrierten Vorlagen gegen
Überschreiben. Beschädigte, zu große, unbekannt versionierte oder semantisch
ungültige Daten schlagen geschlossen fehl; sie werden nicht stillschweigend
überschrieben. Duplizieren vergibt neue Plan- und Abschnitts-IDs. Die UI
schreibt erst eine vollständig validierte Kandidatenbibliothek atomar und
übernimmt sie danach in den sichtbaren Zustand. Eine Planlöschung benötigt
eine Bestätigung und löscht keine aufgezeichnete Fahrt.

Wiederherstellung einer laufenden Einheit, Distanzabschnitte,
Kalenderfortschritt und reale D100-Abnahme bleiben offen.

Eine Geistfahrt referenziert eine eigene gespeicherte Fahrt und vergleicht
Fortschritt auf derselben Distanzbasis. Angezeigt werden Zeitabstand und
tatsächlich vorhandene Leistung, Kadenz und Puls beider Fahrten. Die
Referenzdaten bleiben lokal, sind keine simulierte Person und senden keine
Trainerkommandos außerhalb derselben `TrainerCore`-Sicherheitsgrenzen.

## Historie und Auswertung

Rohmessungen bleiben unverändert. Zusammenfassungen, Rekorde und Diagrammreihen werden versioniert abgeleitet und können nach Algorithmusänderungen neu berechnet werden. Karten-Vorschaubilder sind Cache, nicht Primärdaten. Löschen einer Fahrt ist ausdrücklich, rückgängig machbar soweit praktisch und entfernt zugehörige HealthKit-Daten nur nach separater Bestätigung und Berechtigung.

Die erste lokale Historienstufe speichert mit `RideArchiveStore` einen
versionierten Metadatensatz pro eindeutiger Fahrt-ID. Der Index liegt atomar
als JSON im Application-Support-Verzeichnis, ist auf 3.650 plausible,
eindeutige Einträge und GPX-Dateinamen begrenzt und verweist ausschließlich auf
sichere `Fahrt-YYYY-MM-DD-HHmmss-<ID>.gpx`-Dateien im Documents-Verzeichnis;
vorhandene `Tagesfahrt-YYYY-MM-DD.gpx` bleiben lesbare Altbestände. Ein erneuter
Export derselben Fahrt ersetzt nur deren Zusammenfassung atomar, mehrere
gestoppte Fahrten desselben Tages bleiben getrennt. Die GPX-Datei bleibt
Rohdatenquelle; Kartenbilder, Diagramme, Sensorzusammenfassungen und eine
spätere SwiftData-/Backup-Schicht dürfen daraus neu abgeleitet werden.

Die Indoor-Streckenbibliothek liest dieselben `RideArchiveEntry`-Metadaten und
die referenzierte Tages-GPX; sie legt keine zweite Fahrtenhistorie an.
Karten-Vorschauen werden aus der GPX-Geometrie erzeugt und bleiben ableitbarer
Cache. Löschen benötigt eine Bestätigung, validiert den sicheren Dateinamen und
entfernt erst die GPX und anschließend atomar den Historieneintrag; bei einem
Dateifehler darf kein falscher Erfolg angezeigt werden.

Die erste Fahrtdetailstufe liest ebenfalls ausschließlich diese referenzierte
GPX und erzeugt mit `RideDetailSeriesBuilder` eine begrenzte, neu ableitbare
Diagrammreihe. Zeit und kumulierte Distanz sind umschaltbare gemeinsame
X-Achsen; Höhe, Geschwindigkeit, Herzfrequenz, Kadenz und Leistung werden nur
angezeigt, wenn die GPX echte Werte oder eine aus zwei gültig zeitgestempelten
Punkten plausibel ableitbare Geschwindigkeit besitzt. Tracksegmentgrenzen
werden nicht durch eine erfundene Distanz oder Geschwindigkeit verbunden,
nicht monotone Zeiten laufen niemals rückwärts und Werte außerhalb defensiver
Grenzen bleiben leer. Zusammenfassungen entstehen vor der auf 1.800 Punkte
begrenzten Darstellung; Anfang und Ende bleiben erhalten. Die Karte verwendet
höchstens 4.000 Koordinaten als UI-Ableitung. GPX und Archivmetadaten bleiben
unverändert und können nach späteren Algorithmusänderungen neu ausgewertet
werden.

`RideStatisticsCore` liest ausschließlich die validierten
`RideArchiveEntry`-Zusammenfassungen und verändert weder Archiv noch GPX.
Kalenderwoche, Monat und Jahr verwenden halb offene lokale Kalenderintervalle;
der freie Bereich normalisiert beide gewählten Tage und schließt den Endtag
vollständig ein. Summen addieren Distanz, Zeiten und Höhenmeter, während der
Durchschnitt aus Gesamtdistanz geteilt durch gesamte Fahrzeit entsteht und
nicht als ungewichtetes Mittel einzelner Fahrten. Kurze Bereiche erzeugen
Tages-, lange Bereiche Monats-Buckets. Rekorde verweisen auf den vollständigen
Historieneintrag und lösen Gleichstände deterministisch zugunsten der jüngeren
Fahrt. Indoor/Outdoor-, Fahrrad- und Sensorquellenfilter werden erst angeboten,
wenn das Fahrtenarchiv diese Zuordnungen migrationsfähig besitzt; die UI darf
sie bis dahin nicht aus Namen oder Messwerten erraten.

## Musik und Audio

Musik ist ein optionales, standardmäßig ausgeschaltetes Cockpit-Modul. Nur die
Einstellungen dürfen es aktivieren. Aktiviert erscheint auf der Fahrtkarte
ausschließlich ein kleiner Doppelnotenknopf. Sein oberer Abstand wird aus
Cockpit-Zeile, Feldanzahl und Typografiestufe berechnet; er darf kein Datenfeld
und keine GPS-Schutzzone überdecken. Antippen öffnet einen vertikal am rechten
Bildschirmrand zentrierten Mini-Player, der bündig am Rand verankert
und auf ungefähr 15 Prozent der Bildschirmbreite beziehungsweise 52–64 Punkte
begrenzt ist. Dessen Quelle-/Playlist-Aktion öffnet ein wegwischbares Blatt von
unten; nach dem Schließen bleibt der seitliche Mini-Player erhalten.
Kontozugangsdaten oder versteckte Kopplungsschritte erscheinen nie im Cockpit.

Die erste Implementierung verwendet auf dem Main Thread
`MPMusicPlayerController.systemMusicPlayer`. Sie übernimmt den Zustand der
Apple-Music-App und bietet Titel/Künstler, Zurück, Play/Pause und Weiter erst
nach `MPMediaLibrary`-Freigabe. `MPMediaQuery.playlists()` liefert danach die
Playlists; eine ausdrücklich gewählte Liste wird als System-Musikwarteschlange
gestartet. Streckenschmiede ersetzt keine Apple-Music-Bibliothek und beginnt
ohne Nutzeraktion keine Wiedergabe.

Weitere Dienste bleiben getrennte Adapter mit ehrlichen Fähigkeiten:

- Spotify App Remote benötigt eine registrierte Spotify-Developer-App,
  Client-ID, Redirect-URI, installierte Spotify-App und ausdrückliche
  Autorisierung. Die Spotify-Bibliothek und Zugangsdaten werden nicht
  nachgebaut oder eingecheckt.
- Amazon Music besitzt derzeit kein öffentliches iOS-SDK; die Web-API ist eine
  geschlossene Beta und verlangt Prüfung/Zertifizierung. Deshalb gibt es keine
  undokumentierte Fernsteuerung.
- Lokale Musik aus Dateien/iCloud Drive spielt ein eigener
  `LocalAudioController`. Der Nutzer wählt genau einen Ordner mit dem
  Dokumentenpicker; die App speichert die vom iOS-Picker gelieferte Security-
  Scoped-URL als Bookmark ohne die auf iOS nicht verfügbaren macOS-Bookmark-
  Optionen, verwendet sie ausschließlich lesend, hält deren Zugriff während
  Index und Wiedergabe ausgewogen und
  behandelt widerrufenen Zugriff sichtbar. `NSFileCoordinator` schützt die
  rekursive Bestandsaufnahme; ein reiner Kern akzeptiert ausschließlich
  MP3/AAC/M4A/M4B/ALAC/CAF/WAV/AIFF, verwirft Traversal und Duplikate und
  begrenzt die Bibliothek auf 5.000 natürlich sortierte Titel. `AVPlayer` und
  eine Playback-Audiositzung übernehmen Wiedergabe, Unterbrechungen,
  Kopfhörerabzug und Background Audio. `MPNowPlayingInfoCenter` sowie
  `MPRemoteCommandCenter` liefern Sperrbildschirm-/Headsetbefehle nur, solange
  die lokale Quelle aktiv ist. Beim Quellenwechsel wird die andere Quelle
  pausiert; Entfernen der Freigabe löscht niemals Musikdateien. Eine beendete
  Navigationsansage gibt die gemeinsame Audiositzung wieder an einen laufenden
  lokalen Titel zurück. Reale iCloud-On-Demand-, Bluetooth-, Headset- und
  Navigationsansagen-Abnahme bleibt verpflichtend.

Primärquellen: Apple `MPMusicPlayerController`, Apple Document Picker und
AVFoundation, Spotify iOS App Remote sowie Amazon Music Developer Program:

- <https://developer.apple.com/documentation/mediaplayer/mpmusicplayercontroller>
- <https://developer.apple.com/documentation/uikit/providing-access-to-directories>
- <https://developer.apple.com/documentation/avfoundation/configuring-your-app-for-media-playback>
- <https://developer.spotify.com/documentation/ios>
- <https://developer.amazon.com/docs/music/get_started_program-overview.html>

## Live Activity und Sperrbildschirm

Eine gestartete Outdoor- oder Indoor-Fahrt erhält genau eine ActivityKit-Live-
Activity. Die WidgetKit-Erweiterung unterstützt Lock Screen sowie Dynamic
Island kompakt, minimal und erweitert. Der dunkle Stil zeigt nur auf einen
Blick notwendige, nicht sensible Werte: Fahrtzustand, Zeit, Distanz und
optional Tempo. Route, Zieladresse, Gesundheitswerte und Teilnehmerpositionen
bleiben standardmäßig verborgen. Die Aktivität wird von derselben
`RideSessionEngine` gestartet, aktualisiert und beendet; nach Relaunch werden
verwaiste Activities abgeglichen. Eine Schnellaktion benötigt App Intent und
darf höchstens Pause/Fortsetzen auslösen, niemals Fahrt löschen oder Not-Stopp
umgehen.

Primärquellen:

- <https://developer.apple.com/documentation/activitykit/displaying-live-data-with-live-activities>
- <https://developer.apple.com/design/human-interface-guidelines/live-activities>

## Freiwillige Gruppenposition

Streckenschmiede liest keine privaten Freunde-/Familienpositionen aus Google
Maps oder Apple „Wo ist?“ aus. Googles dokumentierte Maps-URLs können Maps für
Orte, Karten und Navigation öffnen; die Nutzerfunktion zur Echtzeitfreigabe
liefert jedoch keinen dokumentierten Drittanbieter-Datenstrom. Apples
öffentliches Find-My-Programm adressiert MFi-Zubehör im Find-My-Netzwerk und
ist keine API für die Personenpositionen aus „Wo ist?“.

Die produktive Lösung ist deshalb eine eigene, freiwillige Gruppenfahrt:
zeitlich begrenzte Einladung per Link/QR, ausdrücklicher Beitritt jedes
Teilnehmers, verschlüsselte aktuelle Position mit Zeit/Genauigkeit, sichtbarer
Ablauf, Widerruf und automatische Löschung. Google-/Apple-Links dürfen nur als
ausdrückliche Übergabe zum jeweiligen Dienst dienen und werden nicht gescrapt.

Der vorhandene Kotlin/MQTT-Meshtastic-Server ist dafür keine geeignete Basis:
ihm fehlen Nutzeridentität, Gruppen-ACL, Ablaufzeit, Widerruf und ein auf
personenbezogene Livepositionen ausgelegtes Sicherheitsmodell. Die bevorzugte
erste Infrastruktur ist ein getrennt bereitgestellter, kleiner TLS-/WebSocket-
Dienst mit einem kurzlebigen Raum pro Fahrt. Der Einladungs-QR enthält
Gruppenkennung und clientseitigen Schlüssel; der Dienst speichert höchstens
verschlüsselte letzte Position, Genauigkeit, Zeit und Ablauf je freiwilligem
Teilnehmer, begrenzt die Rate und löscht automatisch. CloudKit bleibt eine
Apple-only-Alternative, setzt aber iCloud-/CloudKit-Entitlements und damit
voraussichtlich ein angepasstes Provisioning-Profil voraus. Game Center wird
nicht als Transport missbraucht: `GKMatch` ist für aktive Multiplayer-Spiele,
nicht für dauerhafte Hintergrund-Ortung vorgesehen.

Der gemeinsame `MKMapView`-Unterbau für Apple- und OSM-Darstellung erkennt
einen Karten-Langdruck und übergibt nur die validierte Koordinate an SwiftUI.
Erst eine ausdrückliche Auswahl erzeugt einen `SavedMapMarker`; Abbrechen
schreibt nichts. `MapMarkerStore` validiert Koordinaten, eindeutige IDs und
Textgrenzen, begrenzt die Datei auf 500 Einträge beziehungsweise 1 MB und
ersetzt sie atomar. Dadurch überstehen Ziel-, Zwischenziel- und unabhängige
Wegpunkt-Marker einen Relaunch, ohne eine zweite Kartenimplementierung.

MapKit liefert für `MKRoute.Step` nur lokalisierten Anweisungstext und keine
öffentliche, sprachunabhängige Manöverart. `RouteManeuverClassifier` bildet
deshalb ausschließlich bekannte deutsche und englische Formulierungen auf
Geradeaus-, Links-/Rechts-, Wende-, Kreisverkehr-, Einfädel- und Zielsymbole
ab. Spezifische Richtungen und Kreisverkehr haben Vorrang vor allgemeineren
Wörtern wie „folgen“. Unbekannte oder neue Apple-Formulierungen bleiben bei
einem neutralen Navigationspfeil; die App darf aus nicht erkanntem Text keine
Abbiegung erfinden. Die Klassifizierung verändert weder gespeicherte Route
noch Fortschritt und kann um weitere getestete Lokalisierungen ergänzt werden.

**Als Ziel** öffnet den vorhandenen Apple-Routenvergleich direkt am gewählten
Kartenpunkt. **Als Zwischenziel** ist nur mit aktiver Route verfügbar und
ergänzt den Punkt am Ende der bestehenden Zwischenzielreihenfolge. Bis zu zwölf
Punkte werden im `RideRoutePlan` selbst gesichert. MapKit berechnet von der
aktuellen GPS-Position für jedes aufeinanderfolgende Punktepaar einen
Fahrradabschnitt bis zum bisherigen Endziel; Geometrie, Entfernung, Zeit und
Manöver aller Abschnitte werden in Reihenfolge zu einer neuen aktiven Route
verbunden. Ein neuer Punkt ersetzt deshalb keinen früheren. Die
Zwischenzielverwaltung verschiebt einzelne Punkte nach oben/unten oder entfernt
sie bestätigt. `RouteIntermediatePlanner` validiert die Änderung; anschließend
wird die gesamte berechnete Fahrradroute mit ihrem gespeicherten Apple- oder
OSM/Valhalla-Provider ab der aktuellen GPS-Position neu berechnet.
`MapMarkerStore.replacingIntermediateMarkers` erhält passende Marker-IDs,
nummeriert sie in neuer Reihenfolge und lässt Ziel sowie unabhängige Wegpunkte
unverändert. Erst wenn Berechnung und beide atomaren Speichervorgänge erfolgreich
sind, werden In-Memory-Route und Marker ersetzt; schlägt die Routensicherung
fehl, wird der vorige Markerstand wiederhergestellt. **Als Wegpunkt**
verändert die Route nicht. Das Beenden einer Navigation verlangt eine ausdrückliche Bestätigung;

Direkte Routenbearbeitung verwendet denselben Pfad und keine zweite
Routenlogik. Ein Langdruck nahe der sichtbaren Apple-Routenlinie wechselt in
einen Ziehzustand und zeigt ausschließlich einen temporären Marker. Beim
Loslassen wird die Ablagekoordinate als weiteres geordnetes Zwischenziel an
`RouteIntermediatePlanner` übergeben. Ziel- und Zwischenziel-Anmerkungen sind
ebenfalls verschiebbar; die Annotation springt vor der asynchronen Berechnung
auf ihren gespeicherten Ausgangspunkt zurück. Erst wenn MapKit sämtliche
Abschnitte berechnet und `RoutePlanStore` sowie `MapMarkerStore` atomar
geschrieben haben, ersetzt der neue Plan den alten Zustand. Eine inzwischen
anderweitig geänderte Route verwirft das verspätete Ergebnis. GPX-Routen sind
nicht ziehbar und werden nie still auf das Wegenetz umgerechnet.

Die Wahl eines neuen Ziels nutzt `MapMarkerStore.replacingRouteMarkers`: Alle
alten Zielmarker werden entfernt, genau ein Ziel bleibt, vorhandene
Zwischenziele werden geordnet und nummeriert übernommen und unabhängige
Wegpunkte bleiben unangetastet. Sind Zwischenziele vorhanden, berechnet MapKit
immer ab der aktuellen GPS-Position über alle Punkte bis zum neuen Ziel neu.
Route und Marker werden wiederum nur gemeinsam veröffentlicht.

Die Einstellungen sind eine native hierarchische `NavigationStack`-Struktur.
Eine kurze Kategorienliste öffnet getrennte `Form`-Seiten für
Fahrrad/Aufzeichnung, Cockpit, Karte/Navigation, Historie/Statistik,
Strecken/Dateien, Musik und App-Informationen. Es gibt kein Hamburger-Overlay
über der Fahrtkarte und keine einzige unbeschränkt wachsende Einstellungsseite.

anschließend werden alle routengebundenen Ziel-/Zwischenzielmarker atomar aus
`MapMarkerStore` entfernt, während unabhängige Wegpunkte erhalten bleiben. Ein
Fehler lässt die aktive Route bestehen und versucht den vorherigen Markerstand
wiederherzustellen. Unabhängige Wegpunkte werden in einer eigenen
Einstellungsansicht aus demselben `MapMarkerStore` gelesen. Umbenennen
normalisiert Namen auf 1 bis 80 Zeichen; Umbenennen und bestätigtes Löschen
akzeptieren ausschließlich Marker vom Typ `waypoint`, speichern atomar und
lassen Ziel, Zwischenziele sowie `RoutePlanStore` unangetastet. Backup bleibt
ein getrennter Folgeschritt.

Primärquellen:

- <https://developers.google.com/maps/documentation/urls/get-started>
- <https://support.google.com/maps/answer/15437054>
- <https://developer.apple.com/find-my/>
- <https://developer.apple.com/documentation/gamekit/gkmatch>
- <https://developer.apple.com/app-store/review/guidelines/>

## Kamera

Verbindliches erstes Modell ist die **DJI Osmo Action 5 Pro**. Die detaillierte Entscheidung und das optische Protokoll stehen in [CAMERA_SYNC.md](CAMERA_SYNC.md).

Primär wird das Video nach der Fahrt mit der unabhängig aufgezeichneten Streckenschmiede-Spur verbunden. Ein gefilmter Start-QR liefert den Zeitversatz; ein Endcode oder weitere Checkpoints ermöglichen eine lineare Driftkorrektur. AVFoundation-Timecode und Aufnahmemetadaten sind zusätzliche Anker. Der standardkonforme Cycling-FIT-Export ermöglicht den von DJI dokumentierten Import in Mimo; Protokollstruktur und Dekodierung werden automatisiert geprüft, der reale Mimo-Import bleibt offen.

Die erste Videoeingangsstufe verwendet ausschließlich den iOS-Dateiauswahldialog
und den zeitlich begrenzten Security-Scoped-Zugriff auf das gewählte Original.
Sie kopiert oder verändert die Datei nicht. `CameraVideoInspector` liest mit
AVFoundation Dauer, orientierte Abmessungen, nominelle Bildrate,
Formatbeschreibung/Codec, gemeinsames Aufnahmedatum und vorhandene
Timecode-Tracks; Dateigröße kommt aus dem Dateisystem. Der reine
`CameraVideoInspection`-Kern begrenzt unplausible Metadaten und entscheidet
sichtbar zwischen Timecode+QR, QR mangels Timecode und zwingendem QR-Pfad über
60 fps. Erst nach erfolgreichem Scan und ausdrücklicher Bestätigung erzeugt
`RideVideoLinkAdapter` ein `RideVideoLink` mit widerrufbarem Security-Scoped-
Bookmark; die Inspektion allein behauptet keine Fahrtverknüpfung.

`RideVideoLinkStore` hält die Links in einer versionierten atomaren JSON-Datei
unter Application Support. Jeder Eintrag enthält Fahrt-ID, Erstellungszeit,
Bookmark, begrenzte Medienmetadaten, höchstens 128 monotone QR-Anker, linearen
Scale/Offset, eine optionale auf ±30 Sekunden begrenzte manuelle
Offsetkorrektur, Drift, RMS und Qualitätsstufe. Der Store ist auf 500 Links und
acht MiB begrenzt, lehnt beschädigte oder doppelte IDs geschlossen ab und
ersetzt dieselbe Medienfingerprint-/Fahrt-Kombination statt sie zu duplizieren.
Eine Verknüpfung ist nur für genau eine lokal vorhandene Fahrt zulässig; bei
mehreren erkannten Fahrt-IDs oder fehlendem plausiblen Alignment speichert die
UI nichts. Das Lösen in den Fahrtdetails entfernt nur Bookmark und Metadaten,
nie die Video-Originaldatei.

Die verknüpfte Wiedergabe löst dieses Bookmark erst beim ausdrücklichen Öffnen
aus den Fahrtdetails auf, hält den Security-Scoped-Zugriff genau für die
Lebensdauer des `AVPlayer` und erneuert ein veraltetes Bookmark atomar. Für
jeden Video-PTS berechnet `RideVideoPlaybackTimeline` dieselbe gespeicherte
Abbildung `rideTime = a × videoPTS + b + manualCorrection`. Die Korrektur ist
eine getrennte, in 0,1-Sekunden-Schritten vorschau- und zurücksetzbare
Feinjustierung und verändert weder QR-Anker noch den automatisch berechneten
Offset, Drift oder Restfehler. Erst ausdrückliches Speichern ersetzt denselben
`RideVideoLink` atomar. Zeitgestempelte GPX-Punkte verwenden
den archivierten Sitzungsstart als monotone Nullreferenz; Karte, Höhe, Tempo,
Puls, Trittfrequenz, Leistung und Temperatur werden höchstens zwischen zwei
Punkten mit maximal 15 Sekunden Abstand interpoliert. Größere GPS-Lücken sowie
Videoteile vor oder nach der Fahrt liefern bewusst keine erfundene Position
oder Telemetrie. Der Player verändert oder kopiert das Original nicht. Echte
Action-5-Pro-/iCloud-Wiedergabe, Audiowege und die optische Synchronität
bleiben auf dem iPhone zu prüfen.

`CameraSyncPayload` ist der reine, UI-unabhängige Protokollkern. Version 1
bildet Version, kanonische kleingeschriebene Fahrt-UUID, Ereignis, Sequenz,
UTC mit Millisekunden, monotone Fahrtzeit sowie optionale E7-Koordinaten und
Zentimeter-Genauigkeit in genau dieser Reihenfolge mit `|` zu einer
kanonischen UTF-8-Folge. Die ersten acht Byte des SHA-256-Digests werden als
16 kleingeschriebene Hex-Zeichen mitgeführt. Decoder akzeptieren nur bekannte
Versionen, vollständige Koordinatenpaare, plausible Bereiche, kanonische Zeit
und UUID sowie eine passende Prüfsumme. Der Datenschutzmodus lässt alle drei
Standortfelder weg; er schreibt keine Platzhalterkoordinate. Dieser Kern ist
separat von Core Image und SwiftUI referenzvektorgeprüft, damit die spätere
Vision-Erkennung exakt denselben Validator wiederverwendet.

Die optische Aufnahmeansicht ist eine isolierte Vollbildstufe: drei Sekunden
Ausrichtungszeit, danach mindestens fünf vollständige Sekunden unveränderter
QR-Belichtung. `CameraSyncCaptureTimeline` definiert diese Zeiten als reines,
getestetes Modell; SwiftUI erfindet keine zweite Zeitlogik. Während der Stufe
bleibt das Display wach. Eine ausdrücklich aktivierte Helligkeitsanhebung
merkt den vorherigen Wert und stellt ihn ebenso wie den vorherigen Idle-Timer-
Zustand beim Schließen oder Verlassen der aktiven App wieder her. Nach fünf
Sekunden bleibt der Code sichtbar, bis der Nutzer schließt oder denselben Code
erneut mit Vorlauf zeigt; so vernichtet ein verspäteter Kamerastart keinen
Anker. UTC und monotone Fahrtzeit werden erst an der Zustandsgrenze vom
Countdown zur QR-Belichtung aufgenommen. Eine Wiederholung erhält eine neue
Sequenz und einen neuen Zeitanker, sodass der sichtbare Code immer zu seinem
tatsächlichen ersten Videoframe passt.

`CameraSyncAlignment` ist der reine Kern für die spätere Videoanalyse. Er
ordnet jedem validierten QR-/Timecode-Anker dessen `videoPTS` und monotone
Fahrtzeit zu und passt `rideTime = a × videoPTS + b`. Zwei Anker liefern den
exakten Offset-/Drift-Fit; bei mehreren Ankern sucht ein auf 128 Werte
begrenzter deterministischer Konsens-Fit zunächst eine mehrheitlich passende
Teilmenge und verfeinert sie per kleinster Quadrate. Fahrt-IDs dürfen nicht
gemischt werden, beide Zeitreihen müssen streng monoton sein und mindestens
eine Sekunde überspannen. Restfehler oberhalb 250 ms werden nicht still
eingerechnet. Eine Drift über 5.000 ppm oder ein RMS-Restfehler über 125 ms
kennzeichnet das Ergebnis als manuell zu prüfen, anstatt falsche Genauigkeit
zu behaupten. Diese reine Rechenstufe verarbeitet noch keine Videodatei und
ersetzt weder Vision-Erkennung noch reale Action-5-Pro-Abnahme.

Der optionale `CameraAdapter` darf weder Fahrt- noch Trainer-Session besitzen. Eine direkte Kamerasteuerung wird erst aktiviert, wenn eine offiziell dokumentierte oder anderweitig rechtlich nutzbare Schnittstelle und echte Hardwaretests vorliegen. Bis dahin ist der DJI GPS Bluetooth Remote Controller der offizielle Start-/Stop-/GNSS-Weg. Kameraereignisse verwenden immer monotone Fahrtzeit; Systemzeitänderungen dürfen die Zuordnung nicht zerstören.

Eine spätere rückwärts gerichtete Cockpit-Vorschau ist ein eigener
`CameraPreviewAdapter`, kein Sonderfall eines Zahlenfelds. Sie darf nur bei
einer dokumentierten, autorisierten und real hardwaregeprüften Videoquelle als
Feldoption erscheinen, kennzeichnet Latenz und Verbindungsabbruch und erhält
keinen Zugriff auf Fahrt- oder Trainerzustand. Ihr Rahmen bleibt im oberen
Cockpit und darf die exklusive GPS-Schutzzone niemals schneiden.

Für Indoor-Real-Life-Video ist zunächst MP4 plus zeitgestempeltes, gleichnamiges GPX der portable Austauschweg. Tacx-RLV/PGMF ist eine zusätzliche Binärformatstufe und wird gemäß [RLV_COMPATIBILITY.md](RLV_COMPATIBILITY.md) nur mit defensivem Parser, Referenzdateien und Lizenzhinweisen ergänzt.

## Abnahme und Beweisführung

Jedes Modul erhält Unit- oder Referenzvektortests. Zusätzlich gelten:

Der CI-Lauf baut außerdem die Simulator-App, setzt eine synthetische GPS-
Position, startet den Outdoor-Hauptreiter und erzeugt einen echten iPhone-
Screenshot. Der Screenshot wird als Artefakt und neben dem OTA-Paket als
`ui-outdoor.png` bereitgestellt, damit visuelle Regressionen nicht erst durch
Nutzerfotos sichtbar werden. Das ersetzt keine echte Geräte- oder Fahrtprüfung.
Der eigenständige Screenshot-Artefaktupload und das unsigned Diagnosepaket
sind Best-Effort-Ausgaben: Ein vorübergehender Ausfall dieses separaten GitHub-
Artefaktdienstes darf nach erfolgreichem Build den Signaturpfad nicht sperren.
Die lokal erzeugte Aufnahme bleibt Bestandteil des späteren Pages-Pakets.
Signiertes OTA-Paket und Pages-Artefakt sind dagegen zwingend und stoppen den
Release bei jedem Uploadfehler.
Der erste vollständige Nachweis dieser Trennung ist CI-Lauf 113: Version
2.13.2 wurde nach erfolgreichem Simulator-, Geräte-, Archiv-, Signatur- und
Pages-Pfad öffentlich erneut abgerufen. Paket-Info und `release.json` meldeten
Build 113 und Bundle `de.p1337.LoRaLab`; der erneut berechnete SHA-256
`a7273597b6c17d3377736253fbb401ffbcd0786bb1c0010092e0f8d325b7451e`
stimmte exakt überein. Neue Funktionsstände benötigen denselben Nachweis und
heben reale Geräte-/Hardwareabnahmen nicht auf.
Der Click-Kern-Stand wurde nach erfolgreichem Selbsttest auf
`streckenschmiede-ios` und anschließend auf `master` in CI-Lauf 117 vollständig
signiert und veröffentlicht. Der öffentliche Wiederabruf bestätigte Version
2.14.0, Build 117, Bundle `de.p1337.LoRaLab`, eingebettetes Profil,
ausführbare App und Drittanbieterhinweise, 4.377.927 Byte sowie SHA-256
`e2b2bc5ca15586284efca99403fd1cf8600cb29176048edd3be9c23400582cff`.
Der darauf aufbauende Stand einschließlich Marker-Lebenszyklus,
Wegpunktverwaltung, geordneten, sortier- und einzeln entfernbaren
Mehrfach-Zwischenzielen, bestätigtem Routenabbruch, entprellter
Abweichungswarnung, Kamera-Uhr-Alignment, eingebettetem Changelog und dem
zustandsbehafteten Vorwärtsfortschritt wurde in CI-Lauf 131 erneut vollständig
gebaut, signiert und über Pages veröffentlicht. Der unabhängige HTTPS-
Wiederabruf bestätigte Version 2.21.0, Build 131, Bundle
`de.p1337.LoRaLab`, Manifest-Installationslink, eingebettetes Profil,
ausführbare App, Changelog und Drittanbieterhinweise, 4.536.521 Byte sowie
SHA-256
`65de8084214506e43dc25c5f734760fedacf109568a3b69d35cafec01cecbdab`.
Dieser Nachweis bestätigt Build, Signatur und Distribution, nicht die noch
offene physische iPhone-/Click-/D100-/Kamera-Abnahme.
Die konservative deutsche/englische Manöversymbolklassifizierung wurde in
CI-Lauf 132 zusätzlich durch Referenzfälle, Simulatorstart, Geräte-Compile,
Archiv, Apple-Signatur und OTA-/Pages-Deployment geprüft. Der unabhängige
Wiederabruf bestätigte Version 2.22.0, Build 132, Bundle `de.p1337.LoRaLab`,
eingebettetes Profil, Mach-O-Programm, Changelog und Drittanbieterhinweise,
4.539.399 Byte sowie SHA-256
`d15f9bde1e8db463779cfa2a068b49899f44e72bc5dacd7ae460177751a7df8e`.
Regionale Apple-Anweisungstexte bleiben auf einer echten Fahrt zu prüfen.
Die kontrollierte automatische Neuberechnung wurde in CI-Lauf 133 zusätzlich
mit Verzögerungs-, Drosselungs-, GPS-Lücken-, Provider- und
Zwischenzielreferenzfällen sowie Simulatorstart, Geräte-Compile, Archiv,
Apple-Signatur und OTA-/Pages-Deployment geprüft. Der unabhängige HTTPS-
Wiederabruf bestätigte Version 2.23.0, Build 133, Bundle `de.p1337.LoRaLab`,
eingebettetes Profil, Mach-O-Programm, Changelog und Drittanbieterhinweise,
4.549.201 Byte sowie SHA-256
`fd5f2eeb67a2555d3a38fe84779bbf81983943fa4197136cdf54fc873073331a`.
Eine echte Abweichungs- und Mehrpunktfahrt bleibt zwingend offen.
Die begrenzte iPhone-Abweichungshaptik wurde in CI-Lauf 134 zusätzlich mit
Eintritts-, 30-Sekunden-Begrenzungs-, nicht monotonen Zeitstempel-, Rückkehr-,
erneuter Abweichungs- und Nutzerschalterfällen sowie Simulatorstart,
Geräte-Compile, Archiv, Apple-Signierung und OTA-/Pages-Deployment geprüft.
Der unabhängige HTTPS-Wiederabruf bestätigte Version 2.24.0, Build 134, Bundle
`de.p1337.LoRaLab`, eingebettetes Profil, Mach-O-Programm und Changelog,
4.552.024 Byte sowie SHA-256
`f772ef7f50441628b503999b9fa95fd4813238a46d5bda0f7be98bdd0372b048`.
Die physische Haptik auf dem echten iPhone bleibt zwingend offen.
Die begrenzte iPhone-Sprachführung wurde in CI-Lauf 135 zusätzlich mit
Distanzschwellen-, Rundungs-, Einmaligkeits-, Manöverwechsel-, Abweichungs-,
nicht monotonen Zeitstempel- und Deaktivierungsfällen sowie Simulatorstart,
Geräte-Compile, Archiv, Apple-Signierung und OTA-/Pages-Deployment geprüft.
Der unabhängige HTTPS-Wiederabruf bestätigte Version 2.25.0, Build 135, Bundle
`de.p1337.LoRaLab`, eingebettetes Profil, Mach-O-Programm und Changelog,
4.561.440 Byte sowie SHA-256
`defeec961168dafafebcd9a385b5cf76537c962d8ce6212456539d6a97ac4054`.
Aussprache, Bluetooth-Audio, Musikabsenkung und Fahrbetrieb müssen auf dem
echten iPhone geprüft werden.
Die GPS-Steigung wurde in CI-Lauf 137 zusätzlich mit Mindestweg,
positiver/negativer Neigung, Höhenungenauigkeit, unplausiblem Sprung und
GPS-Lücke sowie Simulatorstart, Geräte-Compile, Archiv, Apple-Signierung und
OTA-/Pages-Deployment geprüft. Der unabhängige HTTPS-Wiederabruf bestätigte
Version 2.26.0, Build 137, Bundle `de.p1337.LoRaLab`, eingebettetes Profil,
Mach-O-Programm und Changelog, 4.566.233 Byte sowie SHA-256
`633ae3ada92e560a26b337bcb32af3a9f6ff8f72a0e42f04fcb984f433787a2b`.
Die Vergleichsfahrt gegen ein kalibriertes Neigungs-/Höhenmessgerät bleibt
zwingend offen.
Der gemeinsame GPX-1.0/1.1-Kern wurde in CI-Lauf 138 zusätzlich mit
Namespace-, Tracksegment-, Route-, Wegpunkt-, Zeit-, Höhen-, bekannten
Extension-, XML-Escaping-, Fehler- und Export/Import-Roundtrip-Fällen sowie
Simulatorstart, Geräte-Compile, Archiv, Apple-Signierung und OTA-/Pages-
Deployment geprüft. Der unabhängige HTTPS-Wiederabruf bestätigte Version
2.27.0, Build 138, Bundle `de.p1337.LoRaLab`, eingebettetes Profil,
Mach-O-Programm und Changelog, 4.589.909 Byte sowie SHA-256
`79859afce44a5bc7fc389e1d6b18a59701d9e35d785bb69aed031310317e4f62`.
WhatsApp-/Komoot-/Dateien-App-zu-App-Austausch und unabhängige GPX-Werkzeuge
bleiben real zu prüfen.
Der eigene Dateien-/iCloud-Musikplayer wurde in CI-Lauf 140 zusätzlich mit
Formatfilter, Traversal-Abwehr, Deduplizierung, natürlicher Sortierung,
Bibliotheksgrenze, Simulatorstart, Geräte-Compile, Background-Audio-
Konfiguration, Archiv, Apple-Signierung und OTA-/Pages-Deployment geprüft. Der
unabhängige HTTPS-Wiederabruf bestätigte Version 2.28.0, Build 140, Bundle
`de.p1337.LoRaLab`, eingebettetes Profil, Mach-O-Programm, CodeResources,
Changelog und die Background-Modi `location`, `bluetooth-central`, `audio`,
4.641.737 Byte sowie SHA-256
`9fc51c43b30cb4789bc57425fbb886c25d3e15fef904eb9e49ed6895639514b2`.
Ordnerwahl, iCloud-On-Demand, Wiedergabe, Unterbrechung, Sperrbildschirm,
Bluetooth-/Headsetbefehle und Zusammenspiel mit Navigationsansagen müssen auf
dem echten iPhone geprüft werden.
Die Fahrtdetailstufe wurde nach dem korrekt geschlossenen 60-Minuten-Timeout
von Lauf 141 in CI-Lauf 142 mit der belegten 90-Minuten-Grenze vollständig
referenzgetestet, im Simulator gestartet, für das Gerät kompiliert, archiviert,
Apple-signiert und über Pages veröffentlicht. Der unabhängige HTTPS-Wiederabruf
bestätigte Version 2.29.0, Build 142, Bundle `de.p1337.LoRaLab`, eingebettetes
Profil, Mach-O-Programm, CodeResources, Changelog, Manifest/Installationslink,
4.674.499 Byte und SHA-256
`dd1c44856554bf22ce97402e88f0c5640149aa0167d868a694f2776dda8f0005`.
Diagramm- und iCloud-Musikwiedergabe müssen weiterhin auf dem echten iPhone
geprüft werden.
Die lokale Statistik-/Rekordstufe wurde in CI-Lauf 143 zusätzlich mit
Kalenderwochen-/Monats-/Jahresgrenzen, inklusiven freien Endtagen,
Tages-/Monats-Buckets, gewichteten Summen und deterministischen Rekorden sowie
Simulatorstart, Geräte-Compile, Archiv, Apple-Signierung und OTA-/Pages-
Deployment geprüft. Der unabhängige HTTPS-Wiederabruf bestätigte Version
2.30.0, Build 143, Bundle `de.p1337.LoRaLab`, eingebettetes Profil,
Mach-O-Programm, CodeResources, Changelog, Background-Modi,
Manifest/Installationslink, 4.713.930 Byte und SHA-256
`398bf9b4d5577cc75d2f077b8b355f65e6c1d001d8ffd4b710a3a6935cfcf990`.
Statistikoberfläche, Dynamic Type und VoiceOver bleiben auf dem echten iPhone
zu prüfen.
Der TCX-/CSV-Fahrtexport wurde in CI-Lauf 146 zusätzlich mit getrennten
Segmenten, vorhandenen Sensorwerten, fehlenden und nicht monotonen Zeiten,
XML-Wohlgeformtheit, stabilen CSV-Spalten und sicherem atomarem Schreiben
sowie Simulatorstart, Geräte-Compile, Archiv, Apple-Signierung und OTA-/Pages-
Deployment geprüft. Der unabhängige HTTPS-Wiederabruf bestätigte Version
2.31.0, Build 146, Bundle `de.p1337.LoRaLab`, eingebettetes Profil,
Mach-O-Programm, CodeResources, Changelog, Background-Modi,
Manifest/Installationslink, 4.728.633 Byte und SHA-256
`c632a3cf1a9503b3655fe46de9e95ff3e53c9c8d5af69d500218aa0a88f45cc9`.
Import, FIT und echter Austausch mit Drittanbieter-Apps bleiben offen.
Der TCX-/CSV-Routenimport wurde in CI-Lauf 148 zusätzlich mit Activity- und
Course-Strukturen, Namespace-Präfixen, Segmenten, bekannten Sensorfeldern,
CSV-Export/Import-Roundtrip und geschlossenen Fehlerfällen sowie
Simulatorstart, Geräte-Compile, Archiv, Apple-Signierung und OTA-/Pages-
Deployment geprüft. Der unabhängige HTTPS-Wiederabruf bestätigte Version
2.32.0, Build 148, Bundle `de.p1337.LoRaLab`, registrierte GPX-/TCX-/CSV-
Dokumenttypen, eingebettetes Profil, Mach-O-Programm, CodeResources,
Changelog, Manifest/Installationslink, 4.744.069 Byte und SHA-256
`749a4a6099c585b0a3168ef0f9545f4594a33def40e5e870bb578f8ece2c5bb4`.
Echter App-zu-App-/Drittanbieteraustausch bleibt offen. Der FIT-Export wurde in
CI-Lauf 150 mit interner Struktur, Datenlänge, Header-/Datei-CRC,
Segment-Runden, Sensorwerten und geschlossenen Fehlerfällen sowie unabhängig
durch Garmins offizielles FIT JavaScript SDK 21.217.0 geprüft. Simulator,
Geräte-Compile, Archiv, Apple-Signierung, IPA-Export und Pages bestanden. Der
öffentliche Wiederabruf bestätigte Version 2.33.0, Build 150, Bundle
`de.p1337.LoRaLab`, eingebettetes Profil, Mach-O-Programm, CodeResources,
Changelog, Manifest/Installationslink, 4.753.116 Byte und SHA-256
`1aca3a1ad82474311a33f13616066450c40ace41ae49e295a42f2e71154de7b4`.
Der reale FIT-Import in DJI Mimo und andere Drittanbieter-Apps bleibt offen.
Der FIT-Activity-Import wurde in CI-Lauf 152 zusätzlich mit dem zuvor durch
Garmins offizielles SDK validierten Referenzexport, Segment-/Sensor-Roundtrip,
CRC- und Strukturfehlerfällen geprüft. Simulator, Geräte-Compile, Archiv,
Apple-Signierung, IPA-Export und Pages bestanden. Der öffentliche Wiederabruf
bestätigte Version 2.34.0, Build 152, Bundle `de.p1337.LoRaLab`, registrierten
FIT-Dokumenttyp, eingebettetes Profil, Mach-O-Programm, CodeResources,
Changelog, Manifest/Installationslink, 4.761.833 Byte und SHA-256
`91d39da1e44b75670d064ed733aeaa63bd3949ac2dfda0201c2afcbd486bc1db`.
Reale Garmin-/Wahoo-/DJI-Dateien und der iPhone-Share-Sheet-Austausch bleiben
offen.
Die erste ausführbare Indoor-Trainingsstufe wurde in CI-Lauf 153 mit stabilen
Vorlagen, Zielskalierung, Plan-/Schrittgrenzen, Intervallübergängen,
Pause/Fortsetzung, Überspringen, manuellem Stopp und regulärem Abschluss
geprüft. Simulator, Geräte-Compile, Archiv, Apple-Signierung, IPA-Export und
Pages bestanden. Der öffentliche Wiederabruf bestätigte Version 2.35.0,
Build 153, Bundle `de.p1337.LoRaLab`, eingebettetes Profil, Mach-O-Programm,
CodeResources, Changelog, Manifest/Installationslink, 4.801.124 Byte und
SHA-256
`98a5f7a15e8235e8ed94767ff23aa23034a1ce29a08c929c5fc54a6c1ca90206`.
Reale iPhone-Bedienung und FTMS-/D100-Zielwirkung bleiben offen.
Die direkte Routenbearbeitung, der eindeutige Zielaustausch und die gegliederte
Einstellungsnavigation wurden in CI-Lauf 155 mit allen Referenztests,
Simulator/App-Start, Geräte-Compile, Archiv, Apple-Signierung, IPA-Export und
Pages geprüft. Der öffentliche Wiederabruf bestätigte Version 2.37.0, Build
155, Bundle `de.p1337.LoRaLab`, eingebettetes Profil, Mach-O-Programm,
CodeResources, Changelog, Manifest/Installationslink, 4.858.702 Byte und
SHA-256
`0d972f76be2afe2d57456efb59f6c1320f2a96dd1e631b1c9dd66f940b0eb77d`.
Das Ziehen der Route und ihrer Marker muss weiterhin auf einem echten iPhone
abgenommen werden.
Die geschlossene Display-Wachhaltepolicy wurde in CI-Lauf 156 zusätzlich mit
allen Schalter-, Vordergrund-, Fahrt- und Cockpitzuständen sowie Simulatorstart,
Geräte-Compile, Archiv, Apple-Signierung, IPA-Export und Pages geprüft. Der
öffentliche HTTPS-Wiederabruf bestätigte Version 2.38.0, Build 156, Bundle
`de.p1337.LoRaLab`, eingebettetes Profil, Mach-O-Programm, CodeResources,
Changelog, Manifest/dynamischen Installationslink, 4.862.749 Byte und SHA-256
`1c923a5873c058ec6ae72b529c9334e8e3c71a282ef39998b47c7dd0b082d948`.
Das tatsächliche Sperr-, OLED- und Akkuverhalten bleibt auf einem echten iPhone
zu prüfen.
Die geschwindigkeits- und manöverabhängige Auto-Zoom-Policy wurde in CI-Lauf
157 für beide Geschwindigkeitsgrenzen, vier Annäherungsstufen, bereits engere
Nutzerwahl und ungültige Distanzen geprüft. Simulator, Geräte-Compile, Archiv,
Apple-Signierung, IPA-Export und Pages bestanden. Der öffentliche HTTPS-
Wiederabruf bestätigte Version 2.39.0, Build 157, Bundle `de.p1337.LoRaLab`,
eingebettetes Profil, Mach-O-Programm, CodeResources, Changelog,
Drittanbieterhinweise, Manifest/dynamischen Installationslink, 4.863.889 Byte
und SHA-256
`161fa13b1d6321fa784e9d9787f864e4dd120887c10897790fa68bf709583cc1`.
Die Kartenruhe und die Zoomübergänge vor realen Manövern bleiben auf einem
echten iPhone zu prüfen.
Der OSM/Valhalla-Routingprovider wurde in CI-Lauf 159 für seine drei
Fahrradprofile, Fahrradtyp-Zuordnung, Mehrpunktgrenzen, Polyline6,
Alternativen, deutsche Manöver, Provider-/Profilpersistenz, strikte
HTTPS-Endpunktvalidierung und beschädigte Antworten geprüft. Simulator,
unsigned Geräte-Compile, Archiv, Apple-Signierung, IPA-Export und Pages
bestanden. Der öffentliche HTTPS-Wiederabruf bestätigte Version 2.40.0, Build
159, Bundle `de.p1337.LoRaLab`, eingebettetes Profil, Mach-O-Programm,
CodeResources, Changelog, Drittanbieterhinweise, Manifest/dynamischen
Installationslink, 4.919.125 Byte und SHA-256
`57b5557558f5c2225b4ff342df1eae5c3d39ba072e14f0fadb2f1483319d8bc9`.
Die reale iPhone-Navigationsfahrt, regionale OSM-Datenqualität und ein
belastbarer Produktions-Routingdienst bleiben zu prüfen.
Die Kamera-Videoprüfpolicy wurde in CI-Lauf 160 für Timecode, fehlenden
Timecode, 120 fps und ungültige Metadaten geprüft. Simulator, unsigned
Geräte-Compile, Archiv, Apple-Signierung, IPA-Export und Pages bestanden. Der
öffentliche HTTPS-Wiederabruf bestätigte Version 2.41.0, Build 160, Bundle
`de.p1337.LoRaLab`, eingebettetes Profil, Mach-O-Programm, CodeResources,
Changelog, Drittanbieterhinweise, Manifest/dynamischen Installationslink,
4.947.942 Byte und SHA-256
`7b79a941b39c082d0c8350cc08c98589eda783b4e79402f6900fdf9941b0f6b3`.
Echte Action-5-Pro-Dateien, Fotos-/OTG-Auswahl, Vision-QR-Erkennung und die
dauerhafte Fahrtverknüpfung bleiben zu prüfen.

Die optische Videoerkennung bleibt absichtlich begrenzt und deterministisch:
`CameraVideoScanPlan` erzeugt höchstens 240 eindeutige Präsentationszeiten,
prüft die ersten und letzten 15 Sekunden im Halbsekundentakt und verteilt das
verbleibende Budget adaptiv über den Mittelteil. Damit werden die verbindlichen
Start-/Endcodes zuverlässig gesucht, ohne ein mehrstündiges 4K-Video
unkontrolliert vollständig zu dekodieren; optionale Checkpoints in sehr langen
Clips sind Stichproben und werden nicht garantiert. `CameraVideoQRScanner`
verwendet für jeden gefundenen Code unverändert `CameraSyncPayload` samt
Prüfsumme, verwirft fremde Nutzdaten, dedupliziert die mehrsekündige Sichtung
auf den frühesten PTS und hält verschiedene Fahrt-IDs getrennt.
`CameraVideoQRScanResult` übergibt mindestens zwei Anker ausschließlich an den
vorhandenen robusten `CameraSyncAlignment`-Kern und zeigt Offset, Drift,
Restfehler und Prüfbedarf. Das Security-Scoped Original bleibt unverändert;
nach ausdrücklicher Bestätigung speichert der begrenzte `RideVideoLinkStore`
die widerrufbare Medienreferenz samt Metadaten, Ankern und Alignment. Die
Fahrtdetails zeigen und lösen diese Referenz; das Original bleibt unverändert.
CI-Lauf 161 bestand Scanplan-/Deduplizierungs-/Alignmentreferenztest,
Simulatorstart, unsigned Geräte-Compile, Archiv, Apple-Signierung, IPA-Export
und Pages. Der öffentliche HTTPS-Wiederabruf bestätigte Version 2.42.0,
Build 161, Bundle `de.p1337.LoRaLab`, eingebettetes Profil, Mach-O-Programm,
Changelog, Drittanbieterhinweise, Manifest/dynamischen Installationslink,
4.989.429 Byte und SHA-256
`dab156d1fc8b2785af5e4678d9da15c80c6b3ff622d5fe16355f0f58482046d6`.
Echte Action-5-Pro-Dateien, Berechtigungswiederherstellung und zeitgekoppelte
Wiedergabe bleiben offen.
CI-Lauf 162 bestand zusätzlich den reinen `RideVideoLink`-Speichertest,
Swift-Syntax, Simulatorstart, unsigned Geräte-Compile, Archiv,
Apple-Signierung, IPA-Export und Pages. Der öffentliche HTTPS-Wiederabruf
bestätigte Version 2.43.0, Build 162, Bundle `de.p1337.LoRaLab`, eingebettetes
Profil, Mach-O-Programm, Changelog, Drittanbieterhinweise,
Manifest/dynamischen Installationslink, 5.030.413 Byte und SHA-256
`1cc1c79511336317ef1d686b440c40047e696fcf111d05ea2f9f5c10ad3408c3`.
CI-Lauf 163 bestand zusätzlich die zeitgekoppelte Action-Video-Wiedergabe mit
Offset-/Drift-, GPX-/Sensor-, Interpolations-, GPS-Lücken-, Rand- und
Fehlerfällen sowie Simulatorstart, unsigned Geräte-Compile, Archiv,
Apple-Signierung, IPA-Export und Pages. Der öffentliche HTTPS-Wiederabruf
bestätigte Version 2.44.0, Build 163, Bundle `de.p1337.LoRaLab`, eingebettetes
Profil, Mach-O-Programm, Changelog, Drittanbieterhinweise,
Manifest/dynamischen Installationslink, 5.065.857 Byte und SHA-256
`4c31793b250c12a605a3c2d21640b98db2809fd697eb19ddf1427729fa0c08d2`.
Die echte Action-5-Pro-/iCloud-Wiedergabe und optische Synchronität bleiben
auf dem iPhone zu prüfen.
CI-Lauf 164 bestand zusätzlich die begrenzte Übernahme frischer
BLE-/FTMS-Sensorwerte in den atomaren Fahrtstand und die GPX mit
Frische-/Plausibilitäts-, GPS-Punkt-, Relaunch- und Roundtrip-Fällen sowie
Simulatorstart, unsigned Geräte-Compile, Archiv, Apple-Signierung, IPA-Export
und Pages. Der öffentliche HTTPS-Wiederabruf bestätigte Version 2.45.0,
Build 164, Bundle `de.p1337.LoRaLab`, 5.071.520 Byte und SHA-256
`9d522cb375ae7a974de7feeed6ad06c4652288f2c92551f5342f7e1aec82cb21`.
Die echte Sensoraufzeichnung und das Verhalten bei realem Verbindungsverlust
bleiben auf dem iPhone zu prüfen.
CI-Lauf 166 bestand zusätzlich die abwärtskompatible, auf ±30 Sekunden
begrenzte und atomar gespeicherte manuelle Action-Video-Offsetkorrektur mit
wirksamem Offset, Zurücksetzen und Store-Roundtrip sowie Simulatorstart,
unsigned Geräte-Compile, Archiv, Apple-Signierung, IPA-Export und Pages. Der
öffentliche HTTPS-Wiederabruf bestätigte Version 2.46.0, Build 166, Bundle
`de.p1337.LoRaLab`, 5.082.863 Byte und SHA-256
`c075febb2012a74bd84d6b2a1760c1ae873d0057820a8ff69a988510ddc076b1`.
Die echte Action-5-Pro-/iCloud-Wiedergabe, Berechtigungswiederherstellung und
optische Synchronität bleiben auf dem iPhone zu prüfen.
CI-Lauf 167 bestand zusätzlich `RouteActivationConfirmation` mit getrennten
Kartenwahl-/Startstufen, Abbruch, verbrauchtem Entwurf und frischer Kartenwahl
bei einer neuen Route sowie Simulatorstart, unsigned Geräte-Compile, Archiv,
Apple-Signierung, IPA-Export und Pages. Der öffentliche HTTPS-Wiederabruf
bestätigte Version 2.47.0, Build 167, Bundle `de.p1337.LoRaLab`, 5.088.560 Byte
und SHA-256
`66643338aece612a5d2911202e731f9f64403c41aea9fba9c8570dfd447857c7`.
Die Bedienfolge und anschließende Navigation bleiben auf dem echten iPhone zu
prüfen.
CI-Lauf 168 bestand zusätzlich die vollständige FTMS-Indoor-Bike-Dekodierung
von Gesamtenergie, Energie pro Stunde/Minute, MET sowie verstrichener und
verbleibender Zeit einschließlich reservierter Ungültigwerte, das neue
Kalorien-Cockpitfeld, Simulatorstart, unsigned Geräte-Compile, Archiv,
Apple-Signierung, IPA-Export und Pages. Der öffentliche HTTPS-Wiederabruf
bestätigte Version 2.48.0, Build 168, Bundle `de.p1337.LoRaLab`, 5.090.424 Byte
und SHA-256
`6350175ba48beb1658b039cbeb1cba1afb6285ab2ef1f4f42864697c6bf7279f`.
Der Nachweis gilt nur für echte vom Trainer gemeldete Energie; die D100-
Ausgabe, ein Trainer-Neustart sowie Outdoor-/HealthKit-Kalorien bleiben auf
echter Hardware beziehungsweise mit der HealthKit-Zielkonfiguration zu
prüfen.
CI-Lauf 169 bestand zusätzlich die reine Auswahl-/Fallback-Referenzmatrix für
mehrere gleichartige Sensorquellen, Speicherung und beschädigte Einstellungen,
Swift-Syntax, Simulatorstart, unsigned Geräte-Compile, Archiv,
Apple-Signierung, IPA-Export und Pages. Der öffentliche HTTPS-Wiederabruf
bestätigte Version 2.49.0, Build 169, Bundle `de.p1337.LoRaLab`, 5.114.643 Byte
und SHA-256
`dafe637b8f8a4ed72471d16b0513f5597fb2dbb3a66124943a5f5cc7994d19c5`.
Die Auswahl und Umschaltung mit mehreren physischen BLE-Sensoren ist damit
noch nicht als Hardwaretest nachgewiesen.
Der unsigned Geräte-Compile und das anschließende manuell signierte Archiv
verwenden denselben temporären Derived-Data-Pfad. Dadurch bleibt der getrennte
Compile-Nachweis erhalten, ohne auf dem langsamen Intel-Runner alle Release-
Objekte absichtlich ein zweites Mal neu zu erzeugen. Build 141 zeigte dennoch,
dass Xcode den signierten Archive-Pfad nach erfolgreichem Simulator- und
unsigned Geräte-Build länger als die bisherige 60-Minuten-Gesamtgrenze
fortsetzen kann. Das Job-Limit beträgt deshalb 90 Minuten und bleibt eine harte
Fehlergrenze; ein Timeout gilt weiterhin als fehlgeschlagener Release und darf
die letzte verifizierte Pages-Version nicht überschreiben.

1. reproduzierbarer Xcode-Projekt-/Paket-Build,
2. Simulator-Smoke-Test ohne erfundene Hardwareergebnisse,
3. echter iPhone-Test für Hintergrund/GPS/Bluetooth,
4. echte Watch-/HealthKit-Abnahme,
5. reale Sensor-/D100-/Click-Matrix,
6. signierte IPA mit gültigem eingebettetem Profil und Code-Signatur,
7. nach Deployment erneut abgerufene IPA, Manifest, Hash und funktionierender `itms-services`-Link.

### Release-Versionierung

Die von XcodeGen erzeugte `Info.plist` referenziert
`$(MARKETING_VERSION)` und `$(CURRENT_PROJECT_VERSION)` ausdrücklich. Der
signierte CI-Archivlauf setzt die Buildnummer auf die GitHub-Run-Nummer. Damit
ein OTA-Update nicht versehentlich wieder als Build `1` ausgeliefert wird,
müssen `release.json`, die öffentliche IPA und deren `Info.plist` nach jedem
Deployment dieselbe neue Versions-/Buildkombination ausweisen.

## Primärquellen für Entscheidungen

- Apple Multidevice Workouts: <https://developer.apple.com/documentation/healthkit/building-a-multidevice-workout-app>
- Apple Workout Route: <https://developer.apple.com/documentation/healthkit/creating-a-workout-route>
- Garmin FIT Protocol: <https://developer.garmin.com/fit/protocol/>
- Garmin FIT Activity File: <https://developer.garmin.com/fit/file-types/activity/>
- Garmin FIT Activity Encoding: <https://developer.garmin.com/fit/cookbook/encoding-activity-files/>
- Garmin FIT JavaScript SDK: <https://github.com/garmin/fit-javascript-sdk>
- Apple MapKit Cycling: <https://developer.apple.com/documentation/mapkit/mkdirectionstransporttype/cycling>
- Valhalla Route API: <https://valhalla.github.io/valhalla/api/route/api-reference/>
- Bluetooth Assigned Numbers: <https://www.bluetooth.com/specifications/assigned-numbers/>
- Bluetooth Fitness Machine Service 1.0.1: <https://www.bluetooth.com/specifications/specs/fitness-machine-service-1-0-1/>
- Bluetooth Heart Rate Service: <https://www.bluetooth.com/wp-content/uploads/Files/Specification/HTML/HRS_v1.0/out/en/index-en.html>
- Bluetooth Cycling Speed and Cadence Service: <https://www.bluetooth.com/wp-content/uploads/Files/Specification/HTML/CSCS_v1.0/out/en/index-en.html>
- Apple Core Bluetooth State Restoration: <https://developer.apple.com/documentation/corebluetooth/central-manager-state-restoration-options>
- OpenStreetMap Tile Usage Policy: <https://operations.osmfoundation.org/policies/tiles/>

