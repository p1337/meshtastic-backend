## MQTT TODO

This is poorly structured and currently mostly private to @geeksville

## Misc geeksville todo

https://github.com/protocolbuffers/protobuf/releases/download/v3.15.8/protoc-3.15.8-linux-x86_64.zip
	"initializeCommand": "sudo apt-get update; sudo apt-get install -y openjdk-11-jdk python3-distutils; wget https://github.com/protocolbuffers/protobuf/releases/download/v3.15.8/protoc-3.15.8-linux-x86_64.zip -O /tmp/protoc.zip; cd /tmp; unzip protoc.zip; chmod a+x bin/protoc; sudo cp bin/protoc /usr/local/bin",

	"postCreateCommand": "git submodule update --init"

## RAK board

* rak wireless board, add support
* release bin
* add readme link

## device TODO

* DONE: fix "No suitable channel found for decoding, hash was 0xb1!" (not a bug, was configured as ham)
* suppress sleep (so is_router can work correctly) when we have an active mqtt connection.

## Service TODO

* expose recent messages
* find internal eventbus idea (coroutine based?)
* DONE geoJSON
* don't let untrusted users see $SYS
* don't decrypt duplicate messages
* add crashlytics
* add common exception catching wrappers
* setup cloud logging https://docs.spring.io/spring-cloud-gcp/docs/1.2.7.RELEASE/reference/html/#stackdriver-logging
* Use an internal eventbus to launch coroutines anytime we see a new cleartext message (Use this to refactor
  ToJSONDaemon and DBMaintenanceDaemon)
* DONE fix kermit docker containers
* DONE use my custom mqtt server (and passwords) as mqtt.meshtastic.org
* DONE hub.meshtastic.org for the web service
* DONE stop running ezdevice process on kermit (document process first)
* DONE run meshtastic backend on kermit
* DONE test on esp32
* DONE announce ready for brave users
* figure out how to do riot bridge
* figure out how to do global channel ids
* take break for RAK board tasks
* increase DNS interval for lug.geeksville and mqtt.meshtastic.org (to decrease # of DNS queries clients need to make)
* DONE change to java 11
* DONE setup mqtt.meshtastic.org and
* DONE use https://kotlinlang.org/docs/jvm-spring-boot-restful.html#explore-the-project-build-file
* DONE make kubernetes container - https://cloud.google.com/community/tutorials/kotlin-springboot-container-engine
* have server deduplicate redundant messages before publishing as cleartext
* REJECTED use a free GKE autopilot cluster
* make MQTT to pushover daemon - or just use https://github.com/jpmens/mqttwarn
  and https://dan.langille.org/2018/04/15/using-mtqq-to-create-a-notification-network-mosquitto-mqttwarn-hare-and-hared/
* APRS to MQTT daemon
* change meshub password and remove from build (to prevent impersonation)
* add crashlytics (or similar) with remote log viewing
* thank ttgo, discourse and intellij
* Unify model.Channel with android code!
* Split APRS and pushover MQTT daemons into their own projects
* Change to use "bootBuildImage" to create docker images
  per https://www.baeldung.com/dockerizing-spring-boot-application

## APRS TODO

* add a real ham radio flag
* http://www.aprs-is.net/javAPRSSrvr/
* http://www.aprs-is.net/Connecting.aspx

## Python TODO

* add test case of preencrypting in the python tool (and sending through a node that lacks keys)

## Android TODO

* Have android app serve as a MQTT forwarder if needed (by sending ToRadio.wants_mqtt)
* Give place in android app for users to select which channel they are sending on (and which channels they are watching)

## Device TODO

* In MQTT:onPublish use the global channel ID to find the PSK/channel - not the (much weaker) channel hash
* DONE leave encrypted messages as forwarded (need fixes on both tx and rx sides)
* DONE have sim provide a fake wifi connection status saying connected
* DONE don't start MQTT if we don't have wifi connected
* DONE have plugin send uplinks to mesh
* have plugin send downlinks from mesh
* DONE don't decrypt messages before uplinking them to MQTT (move out of plugin)
* make a named "GlobalPub" secondary channel, enable uplink (only) for that channel. Short name on purpose.
* add python option for --mqtt-enable, create publicuplink channel
* optionally send positions on the PublicUplink channel
* DONE attempt reconnect to server if internet connectivity changes
* DONE don't bother contacting server if we don't have any uplink/downlink channels
* DONE test on ESP32
* DONE no need for python gateway to web initially: because both the simulator and ESP32 can talk wifi directly
* if simmesh_name is set in preferences, create the MQTTSimInterface using that as the global channel_id
* figure out how to use MQTT for simulator mesh network, use a special simmesh_name global channel_id? (because this
  would allow all nodes in simnet_xxx to subscribe only to those packets)
* figure out legality of hosting public mqtt servers with chat msgs
* mqtt.meshtastic.org should have VERY basic auth at launch (to prevent abuse)
* DONE do initial development inside of portduino
* DONE do as much possible on the device side (so we can eventually just have ESP32 talk directly to server)
* DONE add mqtt_server to radio prefs
* eventually add a MQTTPacket on the ToRadio & FromRadio links
* LATER: an android gateway would be useful
# Streckenschmiede – verbindlicher Arbeitsplan

Stand: 4. November 2026. Dieses Dokument ist die verbindliche Produkt- und Abnahmeliste. Ein Haken bedeutet nur dann „fertig“, wenn die zugehörigen Nachweise im Repository oder in einem verlinkten CI-Lauf vorhanden sind. Ein Build allein ersetzt keinen Test auf einem echten iPhone und mit echter Hardware.

## Status

- `[ ]` offen
- `[~]` begonnen, aber noch nicht vollständig abgenommen
- `[x]` umgesetzt und für den angegebenen Umfang nachgewiesen
- `[?]` benötigt eine Geräte-, Konto- oder Produktentscheidung

## Bereits nachgewiesen

- [x] Native iOS-Grund-App mit genau zwei Hauptmodi: **Outdoor** und **Indoor**.
- [x] Einfacher GPS-Track, Distanzberechnung und GPX-Export im Vordergrund.
- [x] GPX-Import und Darstellung einer importierten Strecke mit Start/Ziel in Apple MapKit.
- [x] Allgemeine BLE-Gerätesuche ohne Sensor-Dekodierung oder Trainersteuerung.
- [x] Vorhandene Werkbeleg-/LoRaLab-Signier- und OTA-Pipeline rekonstruiert; sie verwendet die drei bestehenden Secret-Namen und übernimmt Team und Bundle-ID aus dem vorhandenen Profil.
- [x] Fitmeter Bike anhand Herstellerseite, aktueller App-Store-Beschreibung und der bereitgestellten Referenzbilder als Mindestumfang ausgewertet.
- [x] Vorhandene ClickBridge-Arbeit in `origin/codex/clickbridge-ios` geprüft. Decoder, BLE-Lebenszyklus, Tests und Lizenzhinweise sollen wiederverwendet werden; die dort dokumentierte Hardwareabnahme ist weiterhin offen.

## P0 – verlässliche Fahrtaufzeichnung

- [~] `RideSessionEngine` ist als einzige Quelle für Tagesbeginn, Auto-Pause, Fortsetzen, Tagesabschluss, Zeiten, Metriken und Wiederherstellung eingeführt; Compiler- und echter Relaunch-Test stehen noch aus.
- [~] Background-Location-Modus und fortlaufende GPS-Updates während einer automatischen Tagesfahrt sind konfiguriert; Freigabestufe „Immer“, energieangepasste Genauigkeit und echte Sperrbildschirm-Abnahme bleiben offen.
- [~] Core Location hält Live-Position, Tempo und Kurs dauerhaft aktuell, verarbeitet Autorisierungswechsel und Fehler-Callback und speist nach Freigabe die automatische Tagesfahrt; echter Relaunch-Test mit erteilter, verweigerter und ausgeschalteter Standortfreigabe bleibt offen.
- [ ] Aufzeichnung bei gesperrtem Display und App im Hintergrund testen.
- [~] Laufende Tagesfahrt wird spätestens alle fünf Sekunden sowie bei Zustands-/App-Wechsel atomar zwischengespeichert; derselbe Kalendertag wird nach Relaunch automatisch fortgesetzt, ein älterer abgeschlossen. Echter Abbruch-/Telefonneustart-Test bleibt offen.
- [~] Alte, ungenaue, nicht monotone und über 126 km/h implizierende GPS-Punkte sowie Sprünge ab 300 m werden verworfen; Tunnel-/Empfangslücken und reale Grenzfälle bleiben zu testen.
- [~] GPS-Auto-Pause mit einstellbarer Geschwindigkeit und Verzögerung, Wiederanfahr-Hysterese sowie verbindlichem Vorrang der manuellen Pause ist implementiert und durch Zustandsmaschinentests belegt; echte Stop-and-go-, Hintergrund- und Tunnelabnahme fehlt.
- [~] Gesamtzeit, Fahrzeit sowie manuelle und automatische Pausenzeit werden getrennt geführt und im Cockpit angezeigt. Ein kompakter Fahrtknopf am rechten Kartenrand öffnet Pause/Fortsetzen, Stoppen und Speichern sowie bestätigtes Zurücksetzen von Route, Zeiten und Messwerten auf 0. Der manuelle Stopp bleibt für den aktuellen Tag über einen Relaunch erhalten und eine neue Fahrt beginnt ausdrücklich; echte Fahrtabnahme fehlt.
- [~] Erste GPS-Live-Werte: aktuelle, durchschnittliche und maximale Geschwindigkeit, Distanz, Zeit, Höhe sowie Auf-/Abstieg. Die auswählbare Live-Steigung nutzt mindestens 30 Meter Wegstrecke, eine lineare Höhenanpassung im begrenzten Fenster, Glättung, Genauigkeitsfilter und geschlossene Grenzen für GPS-Lücken beziehungsweise unplausible Werte; positive/negative Steigung, schlechte Höhenmessung, Sprung und Lücke sind referenzgetestet. Nach Pause oder Wiederherstellung wird bewusst über eine neue 30-Meter-Basis kalibriert. BLE-Herzfrequenz, Trittfrequenz, Leistung, Pedalbalance, Umgebungstemperatur und Sensorakku können im Cockpit gewählt werden; die vom FTMS-Trainer gemeldete Gesamtenergie ist ohne Schätzung als Kalorienfeld verfügbar. Outdoor-/HealthKit-Kalorien, vollständige Quellenpriorität, echte Steigungs-Vergleichsfahrt und Sensorabnahme bleiben offen.
- [~] Datenherkunft je Wert ist im Cockpit als kompaktes GPS-/Fahrt-/BLE-/FTMS-Kennzeichen sichtbar und über ein reines Quellenmodell getestet; VoiceOver nennt bei Sensorwerten zusätzlich den Gerätenamen. Apple-Watch- und Schätzquellen, freie Prioritätswahl sowie protokollierte Quellenwechsel bleiben offen.
- [~] Der Abroll-Durchmesser ist je Fahrradprofil von 250 bis 900 mm editierbar; der daraus berechnete Radumfang speist die BLE-CSC-Geschwindigkeit. Einheiten km/mi, kg/lb, °C/°F sowie echte Mess-/Sensorabnahme bleiben offen.

## P0 – modernes Fahrt-Cockpit und Karten

- [~] Die beiden Hauptmodi heißen **Outdoor** und **Indoor** und verwenden eigene Template-Vektoren: Baum mit perspektivischer Strecke sowie Fahrrad-Vorderteil am dreieckigen Hometrainer-Ständer. Asset-Compiler- und echte Umschalter-Abnahme fehlen.
- [~] Bildschirmfüllende schwarze/orange Karten-Cockpitansicht beginnt oben und legt Live-Werte kompakt über die Karte; Anpassbarkeit, vollständige Dynamic-Type- und Geräteabnahme bleiben offen.
- [~] Das Kartenbild bleibt ohne Layoutversatz bis hinter Status-/Top-Bereich bestehen; der vollbreite graue Balken ist entfernt und nur unter der Uhr liegt ein kleiner durchscheinender dunkler Material-Schleier ohne eigene Layoutfläche. Kompass links und kompakter Modus-Umschalter rechts teilen sich die höher gesetzte, vertikal zwischen Dynamic Island/Statusbereich und Datenfeldern ausgemittelte Zeile. Simulator-Screenshot sowie kleine-iPhone-Abnahme des neuen Uhr-Schleiers fehlen.
- [~] Automatische Tagesaufzeichnung ersetzt den großen manuellen Startbalken: Bei Standortfreigabe wird dieselbe lokale Fahrt begonnen oder atomar fortgesetzt, Auto-Pause trennt Stillstand und ein Tageswechsel rollt in eine neue GPX-Datei. Der kleine Fahrtknopf unter der optionalen Musiksteuerung bietet Pause/Fortsetzen, Stoppen/Speichern, ausdrücklichen Neustart und bestätigtes Zurücksetzen. Hintergrund-, Tageswechsel- und reale Stop-and-go-Abnahme fehlen.
- [~] Garmin-artige Datenfelder: In Einstellungen sind 1, 2, 4, 6 oder 8 Felder sowie Klein, Mittel oder Groß wählbar; 1 Feld schlägt Groß, 2/4 Mittel und 6/8 Klein vor, die Nutzerwahl bleibt danach frei. Jedes sichtbare Feld lässt sich im Outdoor-Hauptbild per Menü dauerhaft auf Tempo, Distanz, Ø/Maximum, Fahrt-/Gesamt-/Pausenzeit, Höhe, Auf-/Abstieg, Puls, Kadenz, Leistung, Pedalbalance, Umgebungstemperatur, Sensorakku oder vom Trainer gemeldete Kalorien umstellen. Ein Quellenkennzeichen unterscheidet GPS, Fahrtsitzung, BLE und FTMS, ohne eine weitere Zeile zu belegen. Mehrere benannte/speicherbare Cockpit-Layouts, Apple-Watch-/Schätzquellen, freie Quellenpriorität und echte Geräte-/Dynamic-Type-Abnahme fehlen.
- [~] Live-Karte mit aktueller Position, gefahrenem Track und geplanter GPX-Linie im Fahrtbild; Abweichung und echte Navigation fehlen noch.
- [~] Gespeicherte Kartenwahl liegt ausschließlich in **Einstellungen > Karte & Navigation**, damit kein Ebenenknopf die Fahrkarte verdeckt: Apple Standard, Satellit und Hybrid sowie interaktives Online-OpenStreetMap und CyclOSM mit sichtbarer Attribution sind implementiert. OpenCycleMap ist als getrennte Thunderforest-Option vorhanden, bleibt ohne gültigen Provider-Key ausgeblendet; reale Geräte-, Last- und Sperrtestfahrt fehlen.
- [~] Kartenorientierung mit Norden oben, Fahrtrichtung oben und separat abschaltbarer 3D-Perspektive ist vorhanden; die sichtbare Neigung ist von 0 bis 30 Grad einstellbar und erzeugt intern bis 60 Grad MapKit-Pitch. Der native Kompass liegt links, damit er nicht vom Modus-Umschalter verdeckt wird. Stillstand, Kompassglättung und reale Geräteabnahme fehlen.
- [~] Apple-Verkehr ist in Einstellungen zuschaltbar und wird nur für die nativen Apple-Kartenstile zugesagt; OSM/CyclOSM erhalten keine irreführende Apple-Verkehrskennzeichnung. Simulator- und echte Geräteabnahme fehlen.
- [~] Follow-Modus mit eindeutigem Fadenkreuz-Zentrieren-Knopf unten mittig; Verschieben/Pinch schaltet auf freie Karte, Zentrieren stellt den Vorausblick mit Position knapp oberhalb der unteren Kartenknöpfe wieder her. Reale Gestenabnahme steht aus.
- [~] Live-Karten-Zoom per Gesten und auf 84 Punkte beziehungsweise Faktor 1,5 vergrößerten Tasten: Minus unten links, Zentrieren unten mittig, Plus unten rechts; Standardbereich 250 m bis 10 km und Presets Nah/Fahrt/Voraus/Übersicht sind implementiert, reale Handschuhabnahme fehlt.
- [~] Puls, Kadenz, Leistung, Pedalbalance, BLE-Umgebungstemperatur und Sensorakku stehen im oberen Daten-Cockpit; die untere Sensorleiste entfällt für mehr freie Kartenfläche. Reale Geräte- und Dynamic-Type-Abnahme fehlt.
- [~] Dauerhaft gespeicherter Live-Karten-Zoom und optionaler Auto-Zoom: Ohne nahes Manöver erweitert das Tempo den Ausschnitt wie bisher; ab 1.000 m vor dem nächsten bestätigten Manöver wird er in vier getesteten Stufen bis höchstens 500 m enger. Ungültige Distanzen werden ignoriert, Auto-Zoom bleibt abschaltbar und der manuelle Standard-Zoom unverändert. Eine echte Navigationsfahrt zur Prüfung der Übergänge fehlt.
- [~] Fahrtrichtung/Vorausblick verankert den orangefarbenen Positionspfeil bei aktivem Follow-Modus horizontal mittig gegenüber dem früheren unteren-Drittel-Anker um 15 Prozent der Kartenhöhe weiter unten. Apple- und OSM-Karten verwenden denselben aus der echten Kartenhöhe berechneten Anker; die Sicherheitsgrenze setzt ihn knapp oberhalb der Kartenknöpfe. Auf kompakten Displays wandert er automatisch nach oben und hält mindestens 15 Punkte Abstand vor den 84-Punkte-Trefferflächen sowie zusätzlich reservierten Platz vor dem aktiven Manöverbanner. Datenfelder und weitere Overlays bleiben außerhalb dieser GPS-Schutzzone. Die 3D-Neigung wirkt auch im Stand. Glättung, Stillstands-, kleine-iPhone- und echte Fahrabnahme fehlen.
- [~] Minus, Zentrieren und Plus besitzen 84-Punkte-Trefferflächen, erscheinen als ruhige 58-Punkte-Kreise direkt unten links, mittig und rechts. Die dauerhafte Aktionsleiste und untere Tabbar entfallen; Route, Import, Export, Teilen und Kamera liegen in Einstellungen. Nur ein aktives Manöver darf oberhalb der Kartenknöpfe erscheinen. Kleine iPhones, Dynamic Type und Handschuhe müssen real geprüft werden.
- [~] Outdoor/Indoor und Einstellungen liegen in einem kompakten Umschalter rechts oben über der Karte. Symbol-, Simulator- und reale Geräteabnahme fehlen.
- [~] Einstellungen beginnen mit einer nativen Kategorienliste und getrennten Unterseiten für Fahrrad/Aufzeichnung, Cockpit, Karte/Navigation, Historie/Statistik, Strecken/Dateien, Musik und App-Informationen; die frühere lange Einzelseite entfällt. Simulator-, Dynamic-Type- und echte Geräteabnahme fehlen.
- [~] „An geplante Straße kleben“ ist standardmäßig aus und verändert eingeschaltet nur den sichtbaren Kartenpfeil innerhalb 50 m der aktiven Routengeometrie; Roh-GPS, Aufzeichnung und Abweichungsprüfung bleiben unverändert. Allgemeines Street-Matching ohne aktive Route benötigt einen regelkonformen Routing-/Map-Matching-Provider und bleibt offen.
- [~] Optionales Bildschirm-Wachhalten ist unter **Einstellungen > Cockpit > Display** implementiert und greift nur bei ausdrücklich aktiviertem Schalter, aktiver laufender oder pausierter Fahrt, sichtbarem Fahrtcockpit und Vordergrund-App. Bei Stopp, Verlassen des Fahrtcockpits, inaktiver App oder Hintergrund wird die iPhone-Auto-Sperre unverzüglich wieder freigegeben; eine reine Policy ist für alle Zustandskombinationen referenzgetestet. Echte iPhone-/Akku-Abnahme, Helligkeits-/OLED-schonender Nachtmodus und Live Activity/Lock-Screen-Status fehlen.
- [ ] Dunkle **Live Activity** mit eigener Streckenschmiede-Gestaltung für eine laufende Fahrt: Lock Screen, Dynamic Island kompakt/minimal/erweitert, Distanz, Fahrzeit, Tempo, Pause/Aufzeichnung und genau eine sichere Schnellaktion. Sie startet nur mit einer Fahrt, endet zuverlässig bei Stop/Relaunch und zeigt keine private Route auf dem frei einsehbaren Sperrbildschirm.

## P0 – Routenplaner und Zielnavigation

- [~] Zielwahl über Apple-Adress-/POI-Suche ab aktueller GPS-Position sowie per Langdruck-Kartenpunkt ist implementiert. Nach Routenauswahl und Kartenwahl zeigt eine getrennte letzte Startbestätigung Ziel, Distanz, Zeit, Anbieter und Karte; erst die ausdrückliche Bestätigung aktiviert oder ersetzt die Route, Abbrechen erhält eine bestehende Route. Der Zustandsautomat ist referenzgetestet; Favoriten, Kontakte nach ausdrücklicher Freigabe und echte iPhone-Bedienabnahme fehlen.
- [~] Bis zu zwölf Langdruck-Zwischenziele werden bei aktiver Route in Einfügereihenfolge im Routenplan gespeichert. Jeder neue Punkt berechnet die Apple- oder OSM/Valhalla-Fahrradabschnitte von der aktuellen GPS-Position über alle bisherigen und das neue Zwischenziel bis zum bisherigen Endziel neu; ältere V1-Routen übernehmen beim ersten Ergänzen ihre gespeicherten Zwischenzielmarker. In Einstellungen lassen sich Zwischenziele einzeln nach oben/unten sortieren oder bestätigt entfernen; erst erfolgreiche Neuberechnung und Persistenz ersetzen Route und nummerierte Marker. Reine Provider-/Persistenztests sind vorhanden, echte Mehrpunkt-Fahrabnahme fehlt.
- [~] Eine aktive Apple- oder OSM/Valhalla-Fahrradroute lässt sich direkt halten und ziehen; beim Loslassen entsteht am gezogenen Linienpunkt ein weiteres geordnetes Zwischenziel. Ziel- und Zwischenzielmarker sind ebenfalls verschiebbar. Ein neu gewähltes Ziel ersetzt alle alten Zielmarker, erhält aber alle Zwischenziele in ihrer Reihenfolge und unabhängige Wegpunkte. Erst erfolgreiche vollständige Neuberechnung mit gespeichertem Provider/Profil und atomare Speicherung ersetzen den sichtbaren Stand; GPX wird nicht still verändert. Referenztests für Zielaustausch und Markerbestand sind vorhanden, echte iPhone-Gesten-/Mehrpunktabnahme fehlt.
- [~] Profile **Radwege bevorzugt**, **Ausgewogen** und **Straße/schnell** steuern beim OSM/Valhalla-Provider Straßen-, Hügel- und Oberflächengewichtung. Auswahl, Request-Kodierung und Speicherung sind referenzgetestet; reale Streckenvergleiche auf dem iPhone fehlen.
- [~] Versionierte, atomar gespeicherte Fahrradprofile mit aktivem Rad, freiem Namen, 28 Typen und originalen Code-Schattenbildern: Rennrad, Gravel, Cyclocross, Triathlon, Bahn/Fixie, Hardtail/Fully/Enduro/Dirt/Fatbike, Trekking, City, Reise, Hybrid, Lastenrad, Falt-, BMX-, Liege-, Tandem-, Hand-, Cruiser- und Kinderrad sowie E-Rennrad, E-Gravel, E-MTB, E-City/Trekking, E-Lastenrad und Andere. UI-/Roundtrip-Selbsttest folgt im nächsten signierten Build; Gewicht, E-Bike-Konfiguration, Sensorzuordnung und Routingpräferenzen je Profil bleiben offen.
- [~] Die drei OSM-Profile bündeln zunächst Straßenanteil, Hügel und schlechte Oberflächen in geprüften Voreinstellungen. Getrennte Feinregler für diese Werte sowie Hauptstraßen, Fähren, Treppen und unbefestigte Wege fehlen.
- [~] Apple-MapKit-Fahrradrouting nutzt `.cycling`, Distanz, erwartete Zeit, Hinweise und verfügbare Alternativen; Regionsverfügbarkeit, echte Route und Fehlerfälle auf dem iPhone bleiben zu testen.
- [~] OSM-basiertes Valhalla-Routing ist als austauschbarer Provider mit `bicycle_type`, `use_roads`, `use_hills` und `avoid_bad_surfaces`, deutschen Manövern, Polyline6, Mehrpunktstrecken und kontrollierter Neuberechnung implementiert. Reine Codec-/Profiltests und eine manuelle Testserver-Anfrage sind erfolgreich; signierter iPhone-Build, reale Navigation und Last-/Fehlerabnahme fehlen.
- [~] Die Valhalla-HTTPS-Adresse ist konfigurierbar. Der voreingestellte FOSSGIS-Endpunkt ist sichtbar als begrenzter Testdienst ohne SLA gekennzeichnet, mit Clientkennung, Drosselung und einstündigem Speicher-Cache. Vor öffentlichem Produktivbetrieb muss ein eigener oder beauftragter Dienst gewählt und betrieben werden.
- [~] Von Apple oder bei Zweipunktanfragen von Valhalla gelieferte Alternativrouten werden gemeinsam auf der Karte dargestellt, über große nummerierte Routenpunkte oder die Detailzeile ausgewählt und mit Distanz, Fahrzeit sowie Hinweisen verglichen; Mehrpunktalternativen bleiben providerbedingt aus, Auf-/Abstieg und Untergrundhinweise fehlen.
- [~] Apple-Manöver, Entfernung zur nächsten Anweisung, Restdistanz und anteilige Restzeit werden kompakt über der Fahrtkarte angezeigt und durch Geometrietests belegt. Ein konservativer, separat getesteter Klassifizierer zeigt für häufige deutsche und englische Apple-Texte passende Symbole für Geradeaus, leicht/normal/scharf links/rechts, Wenden, Kreisverkehr, Einfädeln und Ankunft; unbekannter Text bleibt neutral. Weitere Lokalisierungen, Höhenprofil, Manöver-/Apple-Watch-Haptik und echte Fahrabnahme fehlen.
- [~] Querabstand zur Route wird laufend berechnet. Die sichtbare Warnung verlangt mehrere monotone GPS-Messungen und zehn anhaltende Sekunden außerhalb 60 Metern, bleibt durch eine 40-Meter-Hysterese stabil und kann weder durch eine einzelne Messung noch eine GPS-Lücke über 30 Sekunden ausgelöst werden. Ein zustandsbehafteter Vorwärtskorridor verhindert an synthetisch geprüften Kreuzungen/Schleifen Sprünge auf spätere Routenabschnitte, lässt GPS-Rauschen nicht rückwärts laufen und nimmt nach mehr als 30 Sekunden Messlücke global wieder auf. Optional folgt für Apple- und OSM/Valhalla-Fahrradrouten nach fünf weiteren Sekunden eine kontrollierte Neuberechnung ab Roh-GPS über alle noch nicht passierten Zwischenziele zum Ziel; Provider und Profil bleiben erhalten, laufende Anfragen werden nicht dupliziert, Fehler 60 Sekunden gedrosselt und die alte Route bleibt bis zu vollständig erfolgreicher Berechnung/Persistenz aktiv. GPX wird nie still ersetzt. Eine getrennt abschaltbare iPhone-Warnhaptik löst erst mit der bestätigten sichtbaren Abweichung aus und erinnert bei fortbestehender Warnung höchstens alle 30 Sekunden; nicht monotone Messungen, Rückkehr und erneute Abweichung sind referenzgetestet. Akustische Warnung, physische Haptikabnahme sowie echte Kreuzungs-, Abweichungs- und Mehrpunktfahrt fehlen.
- [~] iPhone-Sprachansagen sind getrennt aktivierbar und standardmäßig aus: Jedes MapKit-Manöver wird höchstens einmal bei 250 m und einmal unmittelbar davor bei 60 m gesprochen; eine bestätigte Routenabweichung genau einmal bis zur Rückkehr. Lautstärke und das nur vorübergehende Absenken anderer Audiowiedergabe sind getrennte Einstellungen. Referenztests decken Distanzschwellen, Rundung, Einmaligkeit, Manöverwechsel, Abweichung, nicht monotone Zeitstempel und Deaktivierung ab; echte iPhone-/Bluetooth-Audio-/Musikabnahme und Apple-Watch-Haptik fehlen.
- [ ] GPX-Route kann als Navigationsroute ohne Neuberechnung verfolgt oder auf das Wegenetz angepasst werden.
- [~] Die aktive Apple-, OSM/Valhalla- oder GPX-Route samt Provider-/Profilkennung und Manövern wird versioniert, begrenzt und atomar lokal gespeichert, nach App-Neustart wiederhergestellt und kann ausdrücklich beendet werden; eine benannte Routenbibliothek und der echte Relaunch-/Navigationstest auf dem iPhone fehlen.
- [ ] Für Offline-Karten nur einen Provider oder eigene Vektorkacheln verwenden, der Offline-/Prefetch ausdrücklich erlaubt; `tile.openstreetmap.org` nicht vorladen.
- [ ] MapLibre-Native-Prototyp mit explizit offline erlaubten PMTiles/MBTiles; Gebiet, Zoomspanne, Größe, Fortschritt, Stand, Attribution und Löschen anzeigen.
- [ ] Umschaltbaren OSM-Fahrradstil erst nach eindeutiger Provider-, Lizenz-, Offline- und Kostenentscheidung integrieren; „OpenBikeMap“ ist als Anbieterbezeichnung zu präzisieren.

## P0 – Apple Watch, HealthKit und Apple Fitness

- [?] Das aus der signierten IPA 2.7.0 (Build 89) ausgelesene Ad-hoc-Profil enthält keine HealthKit-Entitlements. Für Workout-/Fitness-Integration ist einmalig ein kompatibles Provisioning-Profil mit HealthKit-Capability erforderlich; das vorhandene Distribution-Zertifikat kann grundsätzlich weiterverwendet werden, sofern Apple-Profil und Bundle-ID passen.
- [ ] HealthKit-Capability, verständliche Zwecktexte und granulare Freigabeoberfläche ergänzen.
- [ ] watchOS-Begleit-App mit großen Live-Werten, Herzfrequenz, Start, Pause, Fortsetzen, Runde und Stop.
- [ ] Bei vorhandener Watch eine primäre `HKWorkoutSession` auf der Watch starten und zum iPhone spiegeln; ohne Watch eine iPhone-Workout-Session verwenden.
- [ ] Nie zwei Workouts für dieselbe Fahrt speichern; Session-Eigentümer und Wiederverbindung eindeutig behandeln.
- [ ] Outdoor- und Indoor-Radfahren korrekt unterscheiden.
- [ ] Workout und `HKWorkoutRoute` speichern, damit Strecke und Training in Apple Health/Fitness ankommen.
- [ ] Von HealthKit unterstützte Messreihen mit Zeitbezug speichern: aktive Energie, Fahrraddistanz, Herzfrequenz, Fahrradgeschwindigkeit, Trittfrequenz und Leistung.
- [ ] FTP lesen/anzeigen und nur dann schreiben, wenn Quelle und HealthKit-Regeln dies erlauben; keine erfundenen Werte.
- [ ] Gewicht, Alter und weitere notwendige Profildaten nur nach Freigabe lesen und ausschließlich für nachvollziehbare Berechnungen verwenden.
- [ ] Apple-Fitness-Integration über das gespeicherte HealthKit-Workout und die zulässigen Energie-/Trainingsdaten; keine direkte, nicht existierende „Fitness-API“ vortäuschen.
- [ ] Ringe nur mit echten Daten unterstützen: Outdoor/Indoor-Cycling-Workout mit Fahrtzeit, Fahrraddistanz, aktiver Energie und Route korrekt speichern. Apple Fitness entscheidet über Bewegungs-/Trainingsgutschrift; Streckenschmiede setzt oder manipuliert Ringe nicht direkt und erfindet keine Kalorien.
- [ ] HealthKit-Autorisierung, abgelehnte Einzelrechte, gesperrtes Gerät, Watch-Trennung und späteren Sync testen.

## P0 – Bluetooth- und Fahrradsensoren

- [~] `SensorHub` unterstützt mehrere gleichzeitige Verbindungen, Wiederverbindung und Core-Bluetooth-State-Restoration. Zeitlich frische Werte für Puls, Kadenz, Leistung und Umgebungstemperatur werden gemeinsam mit akzeptierten GPS-Punkten im atomaren Fahrtstand und anschließend in GPX gespeichert; schnelle Werte verfallen nach fünf Sekunden, Temperatur nach fünf Minuten. Eine globale bevorzugte Quelle je Messgröße ist persistent wählbar und fällt bei Trennung oder fehlendem Wert deterministisch auf den jüngsten verbundenen Sensor zurück. Dauerhafte Zuordnung pro Fahrrad, geordnete Ersatzprioritäten und echte Hardwareabnahme fehlen.
- [~] Heart Rate Service (`0x180D`): Puls, RR-Intervalle und Sensor-Kontaktstatus werden defensiv dekodiert; reale Brustgurt-/Watch-Abnahme fehlt.
- [~] Cycling Speed and Cadence Service (`0x1816`): Rad-/Kurbelumdrehungen, Geschwindigkeit und Trittfrequenz einschließlich Zeitüberlauf sind implementiert; der Umfang des aktiven Fahrradprofils wird übernommen und setzt den Revolutionszustand beim Wechsel sicher zurück. Distanzquelle und Hardwaretest fehlen.
- [~] Cycling Power Service (`0x1818`): Leistung, Balance und optionale Rad-/Kurbelwerte werden dekodiert; Drehmoment-/Extremkraftfelder, Quellenwahl und Hardwaretest fehlen.
- [~] Fitness Machine Service (`0x1826`): Indoor-Bike-Livewerte einschließlich Gesamtenergie, Energie pro Stunde/Minute, MET, verstrichener und verbleibender Zeit, Target-Features, unterstützte Widerstands-/Steigungs-/Leistungsbereiche, Status und Control Point sind implementiert. Reservierte Energie-/Zeitwerte werden verworfen; weitere FTMS-Messfelder und echte Hardwareabnahme fehlen.
- [~] Battery Service (`0x180F`) und Device Information Service (`0x180A`) werden gelesen und pro Gerät angezeigt; echte Geräteabnahme fehlt.
- [~] Environmental Sensing (`0x181A`): Temperature (`0x2A6E`) wird als vorzeichenbehafteter 0,01-°C-Wert defensiv dekodiert, pro Gerät angezeigt und als Cockpit-Feld angeboten; weitere Umgebungswerte und echte Hardwareabnahme fehlen.
- [ ] Location and Navigation Service (`0x1819`) nur nach Capability-Prüfung; keine Doppelzählung gegenüber GPS/Route.
- [~] Mehrere Sensoren desselben Typs werden parallel gehalten; pro Messgröße ist **Automatisch** oder genau eine bevorzugte entdeckte Quelle wählbar. Geordnete Mehrfachprioritäten, Zuordnung je Fahrrad und reale Mehrsensor-Abnahme fehlen.
- [~] Trennung der aktiven Quelle aktualisiert das sichtbare Quellengerät und fällt ohne künstlichen Nullwert auf den jüngsten verbundenen Sensor mit Messwert zurück; ohne Ersatz bleibt der Wert ehrlich leer. Eine ausdrückliche Quellenwechsel-Historie und reale Verlust-/Reconnect-Abnahme fehlen.
- [ ] Apple-Watch-Sensoren und direkt mit der Watch gekoppelte Fahrrad-Leistungs-/Kadenz-/Geschwindigkeitssensoren über die Workout-Session übernehmen.
- [ ] Reine ANT+-Geräte ehrlich als nicht nativ iPhone-kompatibel kennzeichnen; Unterstützung nur über BLE-Dualmodus oder einen konkret getesteten externen ANT+-BLE-Bridge-Adapter.
- [ ] Proprietäre Radar-, Licht-, Reifendruck-, E-Bike- und elektronische-Schaltsysteme über getrennte Adapter ergänzen, sobald öffentlich dokumentierte oder rechtlich nutzbare Protokolle und Testhardware vorliegen.
- [~] CI-Referenzvektoren prüfen Puls, RR, CSC, Leistung, Balance, positive/negative BLE-Umgebungstemperatur, FTMS-Livewerte, FTMS-Control-Point-Kommandos/-Antworten, Sicherheitsgrenzen und Batterie einschließlich gekürzter Pakete. Der Click-Kern ergänzt TrainerHUD-/synthetische Referenzvektoren, alle deklarierten Tasten, Fehlpakete, zwei getrennte Controller, Reconnect, Sitzung und die ausschließlich bestätigte 2–64-Gangwunsch-Grenze; physische Testmatrix fehlt.

## P0 – D100, Click V2 und Indoor-Training

- [~] Van Rysel D100 als FTMS-Trainer verbinden, Features und Werte auslesen; generischer FTMS-Pfad und explizite Trainerwahl sind implementiert, reale D100-Abnahme fehlt.
- [~] Exklusive FTMS-Steuerberechtigung wird angefordert, pro App nur einem gewählten Trainer zugeordnet und bei Status `0xFF`, fehlender Bestätigung oder Trennung verworfen; Wiedererlangen mit echter Hardware bleibt zu testen.
- [~] Widerstand, Ziel-Leistung/ERG und Steigung über Ziel-Inklination oder Indoor-Bike-Simulation werden nur bei gemeldeter Fähigkeit und innerhalb des Gerätebereichs gesendet; reale D100-Wirkung und Grenzwerte sind nicht abgenommen.
- [~] Ein Befehl gleichzeitig, fünf Sekunden Timeout, sichere Simulationsgrenze von −10 bis +15 Prozent und sichtbarer Not-Stopp sind implementiert; automatische Neutralstellung und reale Fehler-/Verbindungstests fehlen.
- [~] Der ClickBridge-Core aus `origin/codex/clickbridge-ios` ist mit MIT-Hinweisen übernommen: strikter Wire-Decoder, begrenzte Schreib-Whitelist, Sitzungsautomat und Gangwünsche bleiben von CoreBluetooth/FTMS getrennt. Der bestehende einzelne `SensorHub` erkennt Click-Werbung/Service, entdeckt GATT mit Frist, verlangt Notify und Indicate, sendet nur `RideOn`/Device-Info und verwirft Fehlpakete geschlossen; reale Hardwareabnahme fehlt.
- [~] Zwei feste Links-/Rechts-Zuordnungen werden automatisch aus belegten Herstellerdaten erkannt, in `UserDefaults` gespeichert und in der Indoor-Gerätezeile änderbar. Akku, Firmware/Hardware, getrennte Entprellung/lange Tastendrücke, sichtbare letzte Eingabe, begrenzte Schreibwarteschlange und maximal acht Reconnect-Versuche sind angebunden; zwei reale Click V2 und 60-Minuten-Abnahme fehlen.
- [~] Ein reines virtuelles Gangmodell unterstützt 2 bis 64 streng steigende Übersetzungen und übernimmt einen Gang erst nach passender `TrainerCore`-Bestätigung. Übersetzung in ein erlaubtes FTMS-Ziel, Einstellungen, Cockpit-Anzeige, Persistenz und echte D100-/Click-Abnahme fehlen.
- [ ] Linken Click über mindestens 60 Minuten auf den historisch dokumentierten firmwareabhängigen Ausfall testen.
- [~] Indoor-Cockpit zeigt Leistung, Kadenz, Herzfrequenz, vom FTMS-Trainer gemeldete Gesamtenergie und FTMS-Steuerung für Widerstand/ERG/Steigung; Gang, eigene sitzungsübergreifende Energie-/Zeitbilanz, Intervalle und anpassbare Felder fehlen.
- [~] Der Indoor-Bereich verlinkt eine lazy geladene Bibliothek aller lokal gespeicherten Fahrten. Jede Karte zeigt die defensiv gelesene und auf höchstens 2.000 Vorschaupunkte reduzierte GPX-Linie, Datum, Distanz, Fahrt-/Pausenzeit, Ø/Maximum, Auf-/Abstieg und Punktzahl. Mehrere gestoppte Fahrten desselben Tages bleiben durch Fahrt-ID und eindeutige GPX getrennt. Abgeschlossene Einträge werden erst nach Bestätigung transaktional aus Historie und GPX gelöscht; bei einem Fehler wird zurückgerollt, die laufende Fahrt bleibt geschützt. Namen, persistierte Sensorzusammenfassungen, Simulatorbild und echte Löschabnahme fehlen.
- [~] Strukturierte Workouts besitzen drei lokale Vorlagen mit Einrollen, Grundlage beziehungsweise Sweet-Spot-/VO₂-Intervallen, Erholung und Ausrollen. Die große Schrittansicht zeigt Restzeit/Fortschritt, FTP-Leistung, Kadenz und optional Puls und unterstützt Start, Pause, Fortsetzen, Überspringen sowie bestätigten Stopp. ERG-Ziele werden nur bei bereits erteilter FTMS-Kontrolle, gemeldeter Leistungsfähigkeit und innerhalb des Trainerbereichs gesendet; echte D100-Abnahme und frei fahren als eigener Schrittmodus fehlen.
- [~] Die Trainingsplan-Bibliothek bietet Grundlage 45, Sweet Spot 3 × 8 und VO₂max 4 × 4 mit stabilen IDs und validierten Zielgrenzen. Eigene Einheiten lassen sich mit geordneten Zeitabschnitten sowie optionalen FTP-, Kadenz- und Pulszielen anlegen, bearbeiten, duplizieren, löschen und atomar lokal speichern. Wiederherstellung einer laufenden Einheit, Distanzabschnitte, Kalender/Planfortschritt und Herzfrequenzzonen aus einem freigegebenen Profil fehlen.
- [ ] Indoor-„Geistfahrt“ gegen eine eigene gespeicherte Referenzfahrt: Fortschritt entlang derselben Distanz/Route, Zeitabstand, bisherige und aktuelle Leistung/Kadenz/Puls, persönliche Bestzeit und Datenschutz vollständig lokal; Trainerziele laufen weiterhin ausschließlich über `TrainerCore` und seine Sicherheitsgrenzen.

## P1 – Strecken, Historie, Statistik und Rekorde

- [ ] Persistente Streckenbibliothek mit Karten-Vorschau, Name, Distanz, erwarteter Zeit, Auf-/Abstieg und Auswahlstatus.
- [~] Erste versionierte, atomare und lokale Fahrten-Historie mit eindeutiger Fahrt-ID, Datum, Distanz, Gesamt-/Fahrt-/Pausenzeit, Durchschnitt, Maximum, Auf-/Abstieg, Punktzahl und einzeln teilbarer GPX. Mehrere gestoppte Fahrten desselben Tages bleiben getrennt. Die Indoor-Bibliothek erzeugt Karten-Vorschauen aus derselben GPX ohne zweite Historie und besitzt getestetes transaktionales Löschen; eigenes Foto, Höhenwert, Sensorzusammenfassung und echte Geräteabnahme fehlen noch.
- [~] Die Fahrtdetailansicht lädt dieselbe lokale GPX wie Historie und Indoor-Bibliothek, zeigt eine interaktive Karte sowie umschaltbare Zeit-/Distanzdiagramme für Höhenprofil, Geschwindigkeit, Herzfrequenz, Trittfrequenz und Leistung. Tracksegmentgrenzen werden nicht mit einer erfundenen Distanz verbunden, unplausible Sensor-/Geschwindigkeitswerte geschlossen verworfen und höchstens 1.800 repräsentative Diagrammpunkte gerendert; Referenztests prüfen Ableitung, Grenzen und Reduktion. Echte iPhone-, große-Datei-, Dynamic-Type- und VoiceOver-Abnahme fehlt.
- [~] Statistik nach Woche, Monat, Jahr und frei gewähltem inklusiven Datumsbereich fasst Fahrten, Distanz, Fahr-/Pausenzeit, gewichtetes Durchschnittstempo, Maximum sowie Auf-/Abstieg aus der lokalen Historie zusammen. Die Distanz wird bei kurzen Bereichen pro Tag und bei langen Bereichen pro Monat gruppiert; Referenztests prüfen exklusive Periodengrenzen, inklusive freie Endtage, gewichteten Schnitt und Zeitzonenstabilität. Echte iPhone-/Dynamic-Type-/VoiceOver-Abnahme und benannte Vergleichszeiträume fehlen.
- [~] Persönliche Rekorde für längste Distanz, längste Fahrzeit, schnellsten Schnitt, höchstes Tempo und meisten Aufstieg werden deterministisch aus gültigen lokalen Historieneinträgen abgeleitet. Indoor/Outdoor-, Fahrrad- und Sensorquellenfilter bleiben offen, bis diese Zuordnungen migrationsfähig im Fahrtenarchiv gespeichert werden.
- [ ] Manuelle Fahrten ergänzen und bestehende Fahrten korrigieren, ohne rohe Originaldaten zu verlieren.
- [ ] iCloud-/Datei-Backup mit Konfliktstrategie und lokalem Betrieb ohne Konto.

## P1 – Import, Export und Teilen

- [~] Streckenschmiede ist als `com.topografix.gpx`-Dokument-App registriert und verarbeitet GPX aus Dateiauswahl sowie „Öffnen mit“/Share Sheet aus WhatsApp, Dateien, Komoot und anderen Apps über denselben Parser. Compiler-, Simulator-, Signatur- und OTA-Pfad sind in Build 138 nachgewiesen; echter App-zu-App-Test steht aus.
- [~] Ein gemeinsamer, auf 50 MB und 250.000 Punkte begrenzter GPX-Kern importiert GPX 1.0/1.1 mit Namespaces, getrennten Tracksegmenten, Routen, Wegpunkten, Namen, Zeit, Höhe sowie bekannten Herzfrequenz-/Kadenz-/Temperatur-/Leistungs-/Geschwindigkeits-Extensions. Für Navigation gilt Track vor Route; ungültige Koordinaten werden nicht übernommen. Der Tagesexport schreibt GPX 1.1 atomar mit Zeit, belastbarer Höhe, vorhandener GPS-Geschwindigkeit und zeitlich frischen Puls-/Kadenz-/Leistungs-/Temperaturwerten. Referenztests prüfen beide Versionen, Metadaten, Extensions, Frische-/Plausibilitätsgrenzen, die GPS-Punkt-Zuordnung, XML-Escaping, ungültige Eingaben und Export/Import-Roundtrip; Erhalt unbekannter Extensions, unabhängige Beispielwerkzeuge, echte Sensoraufzeichnung und App-zu-App-Test fehlen.
- [~] Fahrtdetails exportieren die unveränderte lokale GPX zusätzlich als
  TCX, CSV und FIT. TCX erhält Tracksegmentgrenzen, Zeit, Position, Höhe, kumulierte
  Distanz, Puls, Kadenz, Geschwindigkeit und Leistung und schlägt bei
  fehlenden oder rückwärts laufenden Zeitstempeln geschlossen fehl. CSV
  verwendet stabile Spalten einschließlich Temperatur und lässt fehlende
  Messungen leer. Der gemeinsame begrenzte Datei-/Share-Sheet-Pfad importiert
  TCX-Activities/Courses samt Segmenten und bekannten Sensorfeldern sowie das
  dokumentierte CSV-Schema wieder in dasselbe GPX-Dokumentmodell. FIT schreibt
  eine Standard-Activity mit Datei-ID, Timerereignissen, einem Record je Punkt,
  einem Lap je Segment sowie Session-/Activity-Abschluss; Position, Distanz,
  Höhe, Tempo, Puls, Kadenz, Leistung und Temperatur werden nur bei vorhandenen
  Werten geschrieben. Der reine Kern ist einschließlich CSV-Roundtrip und
  FIT-Struktur/CRC referenzgetestet; die CI dekodiert die FIT-Referenz zusätzlich
  mit Garmins offiziellem JavaScript SDK. Der Import liest FIT-Activity-Records
  mit beiden Byte-Reihenfolgen, lokalen Neudefinitionen, komprimierten
  Zeitstempeln, Laps, CRC-Prüfung und bekannten Positions-/Zeit-/Höhen-/Tempo-/
  Puls-/Kadenz-/Leistungs-/Temperaturfeldern. Unbekannte Nachrichten und
  Developer-Felder werden größengetreu übersprungen. Reale Garmin-/Wahoo-/DJI-
  Dateien, unbekannte Fremdfeldbedeutungen und DJI-Mimo-/Drittanbieter-
  Austausch bleiben offen.
- [ ] Teilen als Datei und als datenschutzbewusste Karte/Bildzusammenfassung ohne Zwangskonto.
- [~] GPX besitzt einen internen Export/Import-Roundtrip. TCX-/CSV-/FIT-Export
  besitzt Segment-, Sensor-, Fehler-, XML- und atomare Dateischreibtests;
  TCX-Activity/Course, Namespace-Präfixe, Sensorfelder und CSV-Export/Import-
  Roundtrip sind referenzgetestet. FIT wird zusätzlich durch den offiziellen
  Garmin-Decoder auf Integrität, Nachrichten, Runden und Sensorwerte geprüft;
  der eigene FIT-Export/Import-Roundtrip prüft Segmente und Sensorwerte sowie
  geschlossene CRC-/Strukturfehler. Echter App-zu-App-Austausch fehlt.
- [x] Komoot-, Offlinekarten-, GPX-Dateihandler- und Standortfreigabegrenzen in `Streckenschmiede/ROUTES_MAPS_INTEGRATIONS.md` dokumentiert.
- [~] Komoot-Austausch bleibt ausschließlich offizieller GPX-Import/-Export über iOS-Dateien/Share Sheet; der gemeinsame GPX-Kern und Tagesexport sind implementiert. Echter Komoot-App-zu-App-Test fehlt; Kontosync bleibt einer offiziell vereinbarten Partner-API vorbehalten.

## P1 – optionale Musiksteuerung

- [~] Musiksteuerung ist standardmäßig aus und ausschließlich in **Einstellungen > Musik** aktivierbar. Im Outdoor-Cockpit erscheint ein kleiner Doppelnotenknopf am rechten Bildschirmrand und kann deshalb kein Datenfeld überdecken. Antippen öffnet dort eine vertikal zentrierte, bündig verankerte und auf ungefähr 15 Prozent der Bildschirmbreite begrenzte Symbolleiste; Quelle/Playlist öffnet ein wegwischbares Blatt von unten, danach bleibt der seitliche Player verfügbar. Compiler-, Simulator- und echte Gerätabnahme stehen aus.
- [~] Apple-Music-/Mediathek-Playlists werden nach ausdrücklicher Medienfreigabe im unteren Blatt gelesen, alphabetisch angezeigt und über den System-Musikplayer gestartet. Zuletzt gewählte Playlist, leere/Cloud-nicht-verfügbare Titel und echte Gerätabnahme fehlen noch.
- [ ] Spotify App Remote als getrennten Adapter ergänzen. Voraussetzung sind eine registrierte Spotify-Developer-App, Client-ID, Redirect-URI, Spotify-App auf dem Gerät und ausdrückliche Autorisierung; keine Zugangsdaten im Repository.
- [ ] Amazon Music erst integrieren, wenn Amazon den Zugriff auf die derzeit geschlossene Beta freigibt, die App zertifiziert ist und eine belastbare iOS-Schnittstelle bereitsteht; keine undokumentierte Fernsteuerung.
- [~] Eigener lokaler Player für MP3/AAC/M4A/ALAC/WAV/AIFF aus einem vom Nutzer gewählten Dateien-/iCloud-Drive-Ordner: Ausschließlich lesend verwendetes Security-Scoped Bookmark, koordinierter rekursiver Bibliotheksindex mit 5.000-Titel-Grenze, Wiedergabeliste, Titelauswahl, Fortschritt, Unterbrechungs-/Kopfhörerbehandlung, Background Audio, Sperrbildschirm-/Headset-Befehle und nachvollziehbarer Rechteentzug sind implementiert. Reale iCloud-On-Demand-, Hintergrund-, Bluetooth-/Headset-, Sperrbildschirm- und Navigationsansagen-Abnahme fehlt.
- [ ] Musiklautstärke und Navigationsansagen gegeneinander testen; Anweisungen dürfen Musik nur nach einer ausdrücklichen Einstellung absenken oder unterbrechen.

## P1 – Gruppenfahrt und freiwillige Live-Position

- [ ] Zeitlich begrenzte Fahrtgruppe per Einladungslink/QR, ausdrücklicher Beitritt und jederzeitiger Widerruf.
- [ ] Verschlüsselte Live-Positionen mit Zeit, Genauigkeit und optional Akku/ETA; veraltete oder ungenaue Werte sichtbar kennzeichnen.
- [ ] Automatische Löschung nach der Tour, Teilnehmer blockieren/entfernen und keine stille Standortfreigabe.
- [ ] Keine Auslese privater Google-Maps- oder Apple-„Wo ist?“-Positionen; nur eigene, dokumentierte Freigabe verwenden.
- [ ] Eigene Streckenschmiede-Gruppenfahrt als belastbaren Weg umsetzen: zeitlich begrenzte Einladung/QR oder Link, ausdrückliche Freigabe jedes Teilnehmers, verschlüsselte Übertragung, Ablaufzeit, Blockieren und sofortiges Beenden.
- [ ] Google-Maps-Orte und Routen nur über offizielle Maps-URLs öffnen/übergeben. Die Google-Maps-Standortfreigabe bietet derzeit keinen dokumentierten Drittanbieter-Livestream für Freunde; Freigabelinks dürfen höchstens ausdrücklich im Browser/Google Maps geöffnet, nicht automatisiert ausgelesen oder gescrapt werden.
- [ ] Apple „Wo ist?“ nicht als Personenquelle versprechen: Das öffentliche Find-My-Entwicklerprogramm dient MFi-Zubehör, nicht dem Auslesen der Standorte von Freunden/Familie. Eine spätere Apple-Integration nur nach einer ausdrücklich dokumentierten Personenfreigabe-API.
- [?] Infrastrukturentscheidung für die eigene Gruppenfahrt: Der vorhandene Kotlin/MQTT-Meshtastic-Dienst besitzt keine geeigneten Konten-, Gruppen-, Ablauf- oder Ende-zu-Ende-Rechte und wird nicht zweckentfremdet. Bevorzugter OTA-kompatibler Kandidat ist ein kleiner TLS-/WebSocket-Dienst mit kurzlebigem Gruppenraum, verschlüsselten Positionspaketen, 24-Stunden-TTL, Widerruf und Rate-Limit. CloudKit benötigt voraussichtlich eine neue iCloud-Berechtigung im Provisioning-Profil; Game Center ist auf Multiplayer-Spiele ausgelegt und kein Hintergrund-Standortdienst.
- [ ] **Niedrige Priorität:** CloudKit als wartungsarme Apple-only-Gruppeninfrastruktur prototypisch prüfen. Das aus der öffentlich signierten IPA 2.7.0 (Build 89) ausgelesene eingebettete Profil enthält weder iCloud-/Ubiquity- noch Game-Center-Entitlements. Vor Codeänderungen sind daher ein kompatibles Profil, Container-Besitz, Hintergrundverhalten, Freigabe-ACL, Ablauf/Löschung und die Auswirkung auf die bestehende OTA-Signierung nachzuweisen; bis dahin bleibt der unabhängige Gruppenraum der primäre Weg.
- [?] Game Center nur als optionale Einladung und Gamification einer echten Gruppen-Challenge prüfen, nicht als alleinigen Standorttransport. Eine aktive `GKMatch`-Sitzung kann Livepakete tragen, garantiert aber keine dauerhafte Hintergrundposition oder robuste Wiederaufnahme; ein Hybrid benötigt weiterhin den sicheren Gruppenraum.

## P2 – optionale Wetter- und Zusatzkarten

- [~] Gespeicherte Marker per Langdruck auf Apple- und OSM-Karte bieten **Als Ziel**, **Als Zwischenziel** oder **Als Wegpunkt**. Eine validierte, auf 500 Einträge begrenzte und atomare lokale V1-Datei erhält Ziel-, Zwischenziel- und unabhängige Wegpunkt-Marker über Relaunchs; Ziel öffnet den vorhandenen Apple-Routenvergleich am Kartenpunkt. Bis zu zwölf Zwischenziele bleiben geordnet im aktiven Routenplan, werden beim Ergänzen vollständig neu geroutet und lassen sich in Einstellungen nach oben/unten sortieren oder bestätigt einzeln entfernen. Marker werden dabei passend nummeriert; Ziel und unabhängige Wegpunkte bleiben erhalten. Navigation beenden verlangt eine Bestätigung, entfernt Ziel- und Zwischenzielmarker atomar und erhält unabhängige Wegpunkte; ein Selbsttest belegt diese Trennung. Unabhängige Wegpunkte lassen sich in Einstellungen auflisten, auf 1–80 Zeichen validiert umbenennen und nach Bestätigung atomar löschen, ohne aktive Route oder routengebundene Marker zu verändern. iCloud-/Datei-Backup fehlt.
- [?] DWD-Wetter und Regenradar als optionale, niedrige Priorität für eine mögliche Pro-Stufe prüfen. Vor Umsetzung sind ausschließlich offizielle DWD-Daten, Lizenz/Attribution, Aktualisierungsrate, Kachel-/Downloadregeln, Kosten, Offline-Grenzen und Datenschutz festzulegen.

## P2 – Kamera und Medien

- [x] Erstes Kameramodell festgelegt: DJI Osmo Action 5 Pro. Offizielle Fähigkeiten für Timecode, GPS Bluetooth Remote Controller, Mimo und FIT-Import dokumentiert.
- [x] Unabhängiges Synchronisierungskonzept mit Start-/End-QR, optionalen Checkpoints, Timecode-/Metadaten-Fallback und Driftkorrektur in `Streckenschmiede/CAMERA_SYNC.md` festgelegt.
- [x] `CameraSyncPayload` v1 besitzt eine kanonische Feldreihenfolge, einen
  festen SHA-256-Prüfvektor, strikt validierten JSON-Roundtrip und lehnt
  manipulierte Prüfsummen, unbekannte Versionen, unvollständige oder ungültige
  Koordinaten ab. Der Datenschutzmodus lässt Koordinaten und Genauigkeit
  vollständig weg; der Referenztest läuft vor jedem signierten Build.
- [~] Vollbild-QR-Generator mit Fahrt-ID, UTC, monotoner Fahrtzeit,
  SHA-256-Prüfsumme und optionaler GPS-Position implementiert. Der
  Aufnahmebildschirm blendet Systemleisten aus, zählt drei Sekunden vor,
  garantiert per getestetem Zeitmodell mindestens fünf Sekunden QR-Belichtung,
  hält das Display wach und erhöht die Helligkeit nur nach aktivierter Option;
  ursprüngliche Helligkeit und Sperrverhalten werden bei Schließen/App-Wechsel
  wiederhergestellt. Der Zeitanker entsteht erst am Beginn der QR-Belichtung;
  Wiederholungen erhalten eine neue Sequenz und können deshalb keinen
  Countdown- oder Altcode-Offset einführen. Simulator-, echte Action-5-Pro- und Vision-
  Wiedererkennungstests stehen aus.
- [~] Der reine `CameraSyncAlignment`-Kern berechnet aus mindestens zwei
  monotonen Ankern die lineare Zuordnung `rideTime = a × videoPTS + b`,
  meldet Drift in ppm und schließt bei mehreren Ankern einzelne zeitliche
  Ausreißer über einen begrenzten Konsens-Fit aus. Gemischte Fahrt-IDs,
  doppelte Videopositionen, nicht monotone Fahrtzeiten, zu kurze Spannen und
  fehlender Konsens schlagen geschlossen fehl; hohe Drift oder hohe
  Restfehler verlangen eine manuelle Prüfung. Videoimport, Vision-Erkennung,
  automatische Ankeranalyse und gespeicherte manuelle Feinjustierung sind
  vorhanden; reale Action-5-Pro-Langzeitclips fehlen.
- [~] Action-5-Pro-Video über den iOS-Dateiauswahldialog öffnen und mit AVFoundation prüfen: Dauer, orientierte Auflösung, nominelle Bildrate, Codec, Dateigröße, Aufnahmedatum und vorhandene Timecode-Tracks werden ohne Kopie/Änderung des Originals validiert und angezeigt. Mehr als 60 fps oder fehlender Timecode verweisen sichtbar auf Start-/End-QR; reine Policytests decken Timecode, fehlenden Timecode, 120 fps und ungültige Metadaten ab. Ein bestätigter `RideVideoLink` speichert inzwischen eine widerrufbare Dateien-/iCloud-Leseberechtigung; Fotos-Auswahl, echte Action-5-Pro-/OTG-Dateien und Geräteabnahme fehlen.
- [~] QR-Codes werden mit Apple Vision aus höchstens 240 begrenzten
  Videoframes erkannt: Anfang und Ende werden im Halbsekundentakt, lange
  Mittelteile adaptiv in Stichproben geprüft. Ausschließlich strikt validierte
  Streckenschmiede-Nutzdaten werden übernommen, wiederholte Frames desselben
  Codes auf den frühesten PTS dedupliziert, Codes verschiedener Fahrten
  sichtbar getrennt und mindestens zwei plausible Anker direkt mit dem
  robusten Offset-/Driftkern ausgewertet. Der reine Scanplan-/Deduplizierungs-
  und Alignmenttest ist vorhanden; echte Action-5-Pro-Clips, Licht-/Winkel-
  und lange Checkpoint-Abnahme fehlen.
- [~] `RideVideoLink` speichert Fahrt-ID, widerrufbare Medienreferenz,
  begrenzte Metadaten, Anker, Offset, Drift, Restfehler und Qualitätsstufe
  versioniert und atomar. Mehrere Fahrt-IDs, unbekannte lokale Fahrten und
  unplausible Anker werden nicht verknüpft. Fahrtdetails zeigen die Links und
  lösen sie nach Bestätigung, ohne das Original zu löschen. Die verknüpfte
  Wiedergabe stellt das Bookmark wieder her, bildet Video-PTS mit Offset/Drift
  auf Fahrtzeit ab und führt Kartenpunkt, Tempo, Höhe, Puls, Trittfrequenz,
  Leistung und Temperatur mit. Eine getrennte manuelle Offsetkorrektur lässt
  sich in 0,1-Sekunden-Schritten bis ±30 Sekunden sofort vorprüfen,
  ausdrücklich speichern und zurücksetzen, ohne QR-Alignment oder
  Originalvideo zu verändern. GPS-Lücken über 15 Sekunden sowie Videozeit
  vor/nach der Fahrt werden sichtbar und nicht interpoliert. Echte
  Action-5-Pro-/iCloud-Wiedergabe, optische Synchronität und
  Berechtigungswiederherstellung müssen auf dem iPhone geprüft werden.
- [~] FIT-Export für DJI Mimo schreibt Fahrtzeit, Position, Distanz, Höhe,
  Geschwindigkeit, Puls, Kadenz, Leistung und Temperatur, soweit vorhanden,
  in eine standardkonforme Cycling-Activity; interne Struktur-/CRC-Tests und
  die unabhängige Dekodierung mit dem offiziellen Garmin FIT JavaScript SDK
  sind Release-Gates. Echter Import in DJI Mimo mit Action-5-Pro-Workflow fehlt.
- [ ] DJI GPS Bluetooth Remote Controller als offiziell unterstützten externen Start-/Stop-/GNSS-Weg dokumentieren und mit echter Hardware testen.
- [ ] Geräte-API und Lizenz-/Netzwerkanforderungen weiter prüfen; keine geratenen Bluetooth-/WLAN-Kommandos senden. Direkte Streckenschmiede-Steuerung bleibt optional.
- [ ] Aufnahme starten/stoppen, Status, Akku und Speicher aus Streckenschmiede nur anzeigen/steuern, wenn das Gerät dies über eine belastbar nutzbare Schnittstelle erlaubt.
- [ ] Timecode-Grenzen testen: über 60 fps und Pre-Rec benötigen den optischen QR-Fallback.
- [~] Kamerazeit und Fahrtzeit synchronisieren; gespeicherter Offset/Drift und
  GPX-/Sensor-Timeline treiben inzwischen die verknüpfte Wiedergabe. Eine
  begrenzte, rücksetzbare und atomar gespeicherte manuelle Feinjustierung ist
  vorhanden; mehrere segmentierte Clips und reale Action-5-Pro-Abnahme fehlen.
- [ ] Kameraausfall darf Fahrt, Navigation und Sensoraufzeichnung niemals beenden.
- [ ] Optionalen Cockpit-Feldtyp **Kamera** für eine rückwärts gerichtete Videoquelle über einen getrennten `CameraPreviewAdapter` entwickeln. Das Feld erscheint nur bei einer dokumentierten, autorisierten und hardwaregeprüften Quelle, muss Latenz/Verbindungsabbruch sichtbar machen und darf die GPS-Schutzzone nie überdecken; keine undokumentierte DJI-BLE-/WLAN-Auslese.

## P2 – RLV / Real-Life-Video

- [x] RLV-Formatlandschaft, portablen MP4+GPX-Korridor sowie Tacx-RLV/PGMF-Blöcke und Lizenzgrenzen in `Streckenschmiede/RLV_COMPATIBILITY.md` dokumentiert.
- [ ] Portable RLV-Paare importieren: gleichnamiges MP4/AVI plus GPX mit Zeit und Höhe; H.264/H.265 zuerst.
- [ ] Video-/GPX-Offset sowie Drift mit denselben QR-/Timecode-Ankern wie Action 5 Pro bestimmen.
- [ ] Tacx `.rlv`/`.pgmf` defensiv lesen, MIT-Hinweise erhalten und mit eigenen/lizenzierten Referenzdateien gegen Incyclist sowie GoldenCheetah prüfen.
- [ ] Steigungen ausschließlich über `TrainerCore`, FTMS-Fähigkeiten, Wertebereiche und Not-Stopp anwenden.
- [ ] Tacx-Export erst nach Roundtrip-Nachweis; fremde RLV-Videos nie ungefragt kopieren oder verteilen.

## Qualität, Datenschutz und Veröffentlichung

- [~] CI-Selbsttests decken Sitzungszustände, getrennte Zeiten, GPS-Sprungfilter, atomare Relaunch-Wiederherstellung samt Sensorwerten, BLE-/FTMS-Sensorfrische und -Plausibilität, Sensor-zu-GPS-Zuordnung und GPX-Roundtrip, robuste GPS-Steigung mit Mindestweg, positiver/negativer Neigung, Genauigkeits-/Plausibilitätsgrenze und GPS-Lücke, dauerhafte Vordergrund-Liveposition versus Hintergrund-Aufzeichnung, Auto-Pause einschließlich manuellem Vorrang, die ausschließlich für eine aktive Vordergrundfahrt erlaubte Display-Wachhaltepolicy, Fahrradprofil-Roundtrip/Radumfang, Fahrtenhistorie einschließlich sicherem GPX-Löschen, Fahrtdetailreihen mit Tracksegment-, Zeit-, Distanz-, Sensorgrenz- und Reduktionsfällen, Zeitraumstatistik mit Grenzen, Buckets, gewichteten Summen und Rekorden, TCX-/CSV-Export und -Import mit Segment-, Namespace-, Sensor-, Roundtrip-, Fehler- und Dateischreibfällen, FIT-Export mit Struktur, CRC, Segment-Runden, Sensorwerten, geschlossenen Fehlerfällen und unabhängiger Dekodierung durch Garmins offizielles FIT JavaScript SDK sowie FIT-Import mit Export/Import-Roundtrip, Segment-, Sensor-, CRC- und Strukturfehlerfällen, Cockpit-Feldzahl/-Typografie und Quellenklassen, lokale Musikdateifilterung, Traversal-Abwehr, Deduplizierung, natürliche Sortierung und Bibliotheksgrenze, Routenfortschritt/Restwerte/Manöver/Querabstand einschließlich deutscher/englischer Manöversymbole und neutralem Fallback, getrennte Kartenwahl und ausdrückliche Routenstartbestätigung, zustandsbehafteten monotonen Fortschritt an einer sich selbst kreuzenden Route samt GPS-Lücken-Wiederaufnahme, zeitlich entprellte Abweichung mit Hysterese, GPS-Lücke und nicht monotonem Zeitstempel, kontrollierte Neuberechnungsverzögerung/-drosselung samt geschlossenem Providerverhalten und Erhalt noch offener Zwischenziele, begrenzte Abweichungshaptik und Sprachansagen mit Distanzschwellen/Einmaligkeit/Deaktivierung, geordnete Mehrfach-Zwischenziele einschließlich Altformat-Migration, Obergrenze, Sortieren und Einzellöschen, atomaren Roundtrip und Validierung der aktiven Route einschließlich Provider-/Profilkennung, OSM/Valhalla-Profile, Fahrradtyp-Zuordnung, Polyline6, Alternativen, Manöver, Endpunktvalidierung und beschädigte Antworten, validierte und atomar persistierte Kartenmarker einschließlich Neunummerierung und Erhalt fremder Marker, ausschließlich sichere vollständig aufgelöste HTTPS-Kachel-URLs, BLE-/FTMS-Paketparser einschließlich Gesamtenergie, Energieraten, MET und Zeitfeldern samt reservierter Ungültigwerte, den defensiven Click-V2-Protokoll-/Sitzungs-/Gangwunsch-Kern sowie Kamera-Sync-Nutzdaten einschließlich Manipulations-/Datenschutzfällen, die garantierte QR-Vorlauf-/Belichtungsdauer, die Zeitanker-Erzeugung exakt am Belichtungsbeginn und robusten Offset-/Drift-Fit mit Ausreißer-, Konsens- und Fehlordnungsfällen ab; reale Sensoraufzeichnung sowie FIT-Drittanbieter-/DJI-Mimo- und OSM-Routingtest auf dem iPhone fehlen.
- [~] Der Apple-Build startet den Outdoor-Hauptreiter auf einem iPhone-Simulator mit gesetzter Testposition, erzeugt einen echten Screenshot und veröffentlicht ihn als Build-Artefakt sowie `ui-outdoor.png` zur visuellen Prüfung. Automatisierte Screenshots für Indoor, Einstellungen, Routenplaner, Navigation und Wiederherstellung fehlen.
- [~] Ein gebündeltes ausführliches Changelog ist in Einstellungen sichtbar und nennt Funktionsstände, signierte Referenzstände und offene Hardware-/HealthKit-Grenzen. Automatische Prüfung des eingebetteten Ressourcenstands und eine eigene Changelog-Ansicht im Simulator-Screenshot fehlen.
- [x] Der signierte Release-Job besitzt nach den belegten Timeouts von Build 111 und 141 eine 90-Minuten-Grenze, verwendet für Geräte-Compile und Archiv denselben Derived-Data-Pfad und behandelt nur die zusätzlichen Diagnose-Uploads fehlertolerant. Build 141 bestand Fahrtdetail-Referenztest, Simulator und unsigned Geräte-Compile, wurde jedoch nach 60 Minuten im noch laufenden signierten Archiv korrekt abgebrochen und veröffentlichte nichts. Build 137 bestand einschließlich robuster GPS-Steigung, kontrollierter Neuberechnungsverzögerung/-drosselung mit Erhalt offener Zwischenziele, entprellter und auf 30 Sekunden begrenzter Abweichungshaptik, begrenzter iPhone-Sprachführung, deutscher/englischer Manöversymbolklassifizierung mit neutralem Fallback, zustandsbehaftetem Kreuzungs-/Schleifenfortschritt, geordneter Mehrfach-Zwischenziele, Wegpunktverwaltung, Kartenmarker-, Routenabbruch-, Kamera-Alignment-, Click-Kern- und SensorHub-Tests, Simulator samt Screenshot, unsigned Geräte-Compile, Apple-Signierung, IPA-Export sowie OTA-/Pages-Deployment vollständig; der Signaturpfad bleibt bei einem Fehler zwingend geschlossen.
- [ ] Reale iPhone-Testfahrten: mindestens 30 und 120 Minuten, Display an/aus, Hintergrund, Telefonat, Bluetooth-Abbruch, GPS-Lücke und Akkumessung.
- [ ] Reale Watch-Testfahrt mit gespiegelter Session und anschließendem Health-/Fitness-Nachweis.
- [ ] Barrierefreiheit, VoiceOver, Kontrast, Dynamic Type und Bedienung mit Handschuhen prüfen.
- [ ] Standort- und Gesundheitsdaten standardmäßig lokal; kein Tracker, keine Werbung, kein Zwangskonto.
- [ ] OSM-Attribution und Providerbedingungen in Karte, App und Dokumentation einhalten.
- [x] Signierter Geräte-Build für den aktuellen Referenzstand 2.13.2 (Build 113) mit Apple-Code-Signatur, eingebettetem gültigem Profil und arm64 in CI-Lauf 113 geprüft; das ersetzt keine echte Installation oder Fahrt.
- [x] OTA-Manifest, IPA-URL, HTTPS-Abruf, Hash und dynamischer Installationslink für 2.13.2 (Build 113) nach Deployment erneut geprüft. Die öffentliche IPA ist 4.376.638 Byte groß; Bundle `de.p1337.LoRaLab`, Version/Build und SHA-256 `a7273597b6c17d3377736253fbb401ffbcd0786bb1c0010092e0f8d325b7451e` stimmen zwischen Paket, Manifest und `release.json` überein.
- [x] Aktueller signierter Referenzstand 2.26.0 (Build 137): CI-Lauf 137 bestand Syntax, alle Selbsttests einschließlich robuster GPS-Steigung, kontrollierter Neuberechnung, entprellter/gedrosselter Abweichungshaptik, begrenzter Sprachführung, zustandsbehaftetem Kreuzungs-/Schleifenfortschritt, GPS-Lücken-Wiederaufnahme und geordneter Mehrfach-Zwischenziele, Simulator, Geräte-Compile, Archiv, Apple-Code-Signatur, Export und Pages. Der erneute öffentliche Abruf bestätigte 4.566.233 Byte, Bundle `de.p1337.LoRaLab`, Version/Build, eingebettetes Profil, ausführbare App, Changelog, Manifest/Installationslink und SHA-256 `633ae3ada92e560a26b337bcb32af3a9f6ff8f72a0e42f04fcb984f433787a2b`; reale iPhone-/Steigungs-/Haptik-/Audio-, Kreuzungs-/Mehrpunktnavigation-, Click-/D100- und Kamera-Hardwareabnahme bleibt offen.
- [x] Aktueller signierter Referenzstand 2.28.0 (Build 140): CI-Lauf 140 bestand Syntax, alle Selbsttests einschließlich lokaler Audioformat-/Pfad-/Deduplizierungs-/Sortier-/Grenzfälle, Simulatorstart, Geräte-Compile, Background-Audio-Info.plist, Archiv, Apple-Code-Signatur, Export und Pages. Der erneute öffentliche Abruf bestätigte 4.641.737 Byte, Bundle `de.p1337.LoRaLab`, Version/Build, eingebettetes Profil, Mach-O, CodeResources, Changelog, Manifest/Installationslink und SHA-256 `9fc51c43b30cb4789bc57425fbb886c25d3e15fef904eb9e49ed6895639514b2`; reale iCloud-/Dateien-, Hintergrund-, Sperrbildschirm-, Bluetooth-/Headset- und Navigationsansagen-Abnahme bleibt offen.
- [x] Aktueller signierter Referenzstand 2.29.0 (Build 142): CI-Lauf 142 bestand Syntax, sämtliche Referenztests einschließlich Fahrtdetail-Tracksegmenten, Zeit/Distanz, Sensorgrenzen und Reduktion, Simulatorstart, unsigned Geräte-Compile, Archiv, Apple-Code-Signatur, Export und Pages. Der erneute öffentliche Abruf bestätigte 4.674.499 Byte, Bundle `de.p1337.LoRaLab`, Version/Build, eingebettetes Profil, Mach-O, CodeResources, Changelog mit Dateien-/iCloud-MP3-Player, Manifest/Installationslink und SHA-256 `dd1c44856554bf22ce97402e88f0c5640149aa0167d868a694f2776dda8f0005`; echte iPhone-Diagramm- sowie iCloud-/Dateien-, Hintergrund-, Sperrbildschirm-, Bluetooth-/Headset- und Navigationsansagen-Abnahme bleibt offen.
- [x] Aktueller signierter Referenzstand 2.30.0 (Build 143): CI-Lauf 143 bestand Swift-Syntax, sämtliche Referenztests einschließlich Zeitraumgrenzen, inklusive freie Endtage, Tages-/Monats-Buckets, gewichtete Summen und persönliche Rekorde, Simulatorstart samt Screenshot, unsigned Geräte-Compile, Profil-/Identitätsprüfung, Archiv, Apple-Code-Signatur, IPA-Export und Pages. Der erneute öffentliche Abruf bestätigte 4.713.930 Byte, Bundle `de.p1337.LoRaLab`, Version/Build, Background-Modi, eingebettetes Profil, Mach-O, CodeResources, Changelog, Manifest/Installationslink und SHA-256 `398bf9b4d5577cc75d2f077b8b355f65e6c1d001d8ffd4b710a3a6935cfcf990`; echte iPhone-Statistik-/Dynamic-Type-/VoiceOver- sowie iCloud-/Dateien-/Headset-Abnahme bleibt offen.
- [x] Aktueller signierter Referenzstand 2.31.0 (Build 146): CI-Lauf 146 bestand Swift-Syntax, sämtliche Referenztests einschließlich TCX-/CSV-Segment-, Sensor-, Fehler-, XML- und atomaren Schreibfällen, Simulatorstart samt Screenshot, unsigned Geräte-Compile, Profil-/Identitätsprüfung, Archiv, Apple-Code-Signatur, IPA-Export und Pages. Der erneute öffentliche Abruf bestätigte 4.728.633 Byte, Bundle `de.p1337.LoRaLab`, Version/Build, Background-Modi, eingebettetes Profil, Mach-O, CodeResources, Changelog, Manifest/Installationslink und SHA-256 `c632a3cf1a9503b3655fe46de9e95ff3e53c9c8d5af69d500218aa0a88f45cc9`; echter TCX-/CSV-Drittanbieter-, iCloud-/Dateien-/Headset- und iPhone-Test bleibt offen.
- [x] Aktueller signierter Referenzstand 2.32.0 (Build 148): CI-Lauf 148 bestand Swift-Syntax, sämtliche Referenztests einschließlich TCX-Activity/Course, Namespace-Präfixen, Segmenten, bekannten Sensorwerten, CSV-Export/Import-Roundtrip und geschlossenen Fehlerfällen, Simulatorstart samt Screenshot, unsigned Geräte-Compile, Profil-/Identitätsprüfung, Archiv, Apple-Code-Signatur, IPA-Export und Pages. Der erneute öffentliche Abruf bestätigte 4.744.069 Byte, Bundle `de.p1337.LoRaLab`, Version/Build, GPX-/TCX-/CSV-Dokumenttypen, Background-Modi, eingebettetes Profil, Mach-O, CodeResources, Changelog, Manifest/Installationslink und SHA-256 `749a4a6099c585b0a3168ef0f9545f4594a33def40e5e870bb578f8ece2c5bb4`; echter TCX-/CSV-Drittanbieter-, iCloud-/Dateien-/Headset- und iPhone-Test bleibt offen.
- [x] Aktueller signierter Referenzstand 2.33.0 (Build 150): CI-Lauf 150 bestand Swift-Syntax, sämtliche Referenztests einschließlich FIT-Header/-Länge, beider CRCs, Standardnachrichten, Segment-Runden, Sensorwerten und geschlossenen Fehlerfällen sowie die unabhängige Integritäts-/Inhaltsdekodierung durch Garmins offizielles FIT JavaScript SDK 21.217.0, Simulatorstart samt Screenshot, unsigned Geräte-Compile, Profil-/Identitätsprüfung, Archiv, Apple-Code-Signatur, IPA-Export und Pages. Der erneute öffentliche Abruf bestätigte 4.753.116 Byte, Bundle `de.p1337.LoRaLab`, Version/Build, Background-Modi, eingebettetes Profil, Mach-O, CodeResources, Changelog mit FIT-Export, Manifest/Installationslink und SHA-256 `1aca3a1ad82474311a33f13616066450c40ace41ae49e295a42f2e71154de7b4`; echter DJI-Mimo-/FIT-Drittanbieter-, iCloud-/Dateien-/Headset- und iPhone-Test bleibt offen.
- [x] Aktueller signierter Referenzstand 2.34.0 (Build 152): CI-Lauf 152 bestand Swift-Syntax, sämtliche Referenztests einschließlich des durch Garmins offizielles SDK validierten FIT-Referenzexports, FIT-Export/Import-Roundtrip, Segment-/Sensorerhalt und geschlossenen CRC-/Strukturfehlerfällen, Simulatorstart samt Screenshot, unsigned Geräte-Compile, Profil-/Identitätsprüfung, Archiv, Apple-Code-Signatur, IPA-Export und Pages. Der erneute öffentliche Abruf bestätigte 4.761.833 Byte, Bundle `de.p1337.LoRaLab`, Version/Build, registrierten FIT-Dokumenttyp, Background-Modi, eingebettetes Profil, Mach-O, CodeResources, Changelog, Manifest/Installationslink und SHA-256 `91d39da1e44b75670d064ed733aeaa63bd3949ac2dfda0201c2afcbd486bc1db`; echter Garmin-/Wahoo-/DJI-FIT-, iCloud-/Dateien-/Headset- und iPhone-Test bleibt offen.
- [x] Aktueller signierter Referenzstand 2.35.0 (Build 153): CI-Lauf 153 bestand Swift-Syntax, sämtliche Referenztests einschließlich stabiler Indoor-Vorlagen, FTP-Zielskalierung, Plan-/Schrittvalidierung, großer Intervall-Zeitsprünge, Pause/Fortsetzung, Überspringen, manuellem Stopp und regulärem Abschluss, Simulatorstart samt Screenshot, unsigned Geräte-Compile, Profil-/Identitätsprüfung, Archiv, Apple-Code-Signatur, IPA-Export und Pages. Der erneute öffentliche Abruf bestätigte 4.801.124 Byte, Bundle `de.p1337.LoRaLab`, Version/Build, Background-Modi, eingebettetes Profil, Mach-O, CodeResources, Changelog, Manifest/Installationslink und SHA-256 `98a5f7a15e8235e8ed94767ff23aa23034a1ce29a08c929c5fc54a6c1ca90206`; echte iPhone-, D100-/ERG-, iCloud-/Dateien-/Headset-Abnahme bleibt offen.
- [x] Aktueller signierter Referenzstand 2.37.0 (Build 155): CI-Lauf 155 bestand Swift-Syntax, sämtliche Referenztests einschließlich positionsrichtigem Einfügen gezogener Routenpunkte, eindeutigem Zielaustausch mit Erhalt aller Zwischenziele und unabhängiger Wegpunkte, Simulatorstart samt Screenshot, unsigned Geräte-Compile, Profil-/Identitätsprüfung, Archiv, Apple-Code-Signatur, IPA-Export und Pages. Der erneute öffentliche Abruf bestätigte 4.858.702 Byte, Bundle `de.p1337.LoRaLab`, Version/Build, eingebettetes Profil, Mach-O, CodeResources, Changelog, Manifest/Installationslink und SHA-256 `0d972f76be2afe2d57456efb59f6c1320f2a96dd1e631b1c9dd66f940b0eb77d`; echte iPhone-Ziehgesten-/Mehrpunktnavigation-/Dynamic-Type-Abnahme bleibt offen.
- [x] Aktueller signierter Referenzstand 2.38.0 (Build 156): CI-Lauf 156 bestand Swift-Syntax, sämtliche Referenztests einschließlich der geschlossenen Display-Wachhaltepolicy, Simulatorstart samt Screenshot, unsigned Geräte-Compile, Profil-/Identitätsprüfung, Archiv, Apple-Code-Signatur, IPA-Export und Pages. Der erneute öffentliche Abruf bestätigte 4.862.749 Byte, Bundle `de.p1337.LoRaLab`, Version/Build, eingebettetes Profil, Mach-O, CodeResources, Changelog, Manifest/dynamischen Installationslink und SHA-256 `1c923a5873c058ec6ae72b529c9334e8e3c71a282ef39998b47c7dd0b082d948`; echte iPhone-/Akkulaufzeit-/OLED-Abnahme des Wachhaltens bleibt offen.
- [x] Aktueller signierter Referenzstand 2.39.0 (Build 157): CI-Lauf 157 bestand Swift-Syntax, sämtliche Referenztests einschließlich der geschwindigkeits- und manöverabhängigen Auto-Zoom-Policy mit vier Annäherungsstufen und ungültigen Distanzen, Simulatorstart samt Screenshot, unsigned Geräte-Compile, Profil-/Identitätsprüfung, Archiv, Apple-Code-Signatur, IPA-Export und Pages. Der erneute öffentliche Abruf bestätigte 4.863.889 Byte, Bundle `de.p1337.LoRaLab`, Version/Build, eingebettetes Profil, Mach-O, CodeResources, Changelog, Drittanbieterhinweise, Manifest/dynamischen Installationslink und SHA-256 `161fa13b1d6321fa784e9d9787f864e4dd120887c10897790fa68bf709583cc1`; die echten iPhone-Navigationsübergänge und die Kartenruhe bleiben offen.
- [x] Aktueller signierter Referenzstand 2.40.0 (Build 159): CI-Lauf 159 bestand Swift-Syntax, sämtliche Referenztests einschließlich des OSM/Valhalla-Providers mit drei Fahrradprofilen, Fahrradtyp-Zuordnung, Mehrpunktgrenzen, Polyline6, Alternativen, deutschen Manövern, Provider-/Profilpersistenz, HTTPS-Endpunktvalidierung und beschädigten Antworten, Simulatorstart samt Screenshot, unsigned Geräte-Compile, Profil-/Identitätsprüfung, Archiv, Apple-Code-Signatur, IPA-Export und Pages. Der erneute öffentliche Abruf bestätigte 4.919.125 Byte, Bundle `de.p1337.LoRaLab`, Version/Build, eingebettetes Profil, Mach-O, CodeResources, Changelog, Drittanbieterhinweise, Manifest/dynamischen Installationslink und SHA-256 `57b5557558f5c2225b4ff342df1eae5c3d39ba072e14f0fadb2f1483319d8bc9`; reale OSM-Navigation auf dem iPhone und ein belastbarer Produktions-Routingdienst bleiben offen.
- [x] Aktueller signierter Referenzstand 2.41.0 (Build 160): CI-Lauf 160 bestand Swift-Syntax, sämtliche Referenztests einschließlich der Kamera-Videoprüfpolicy für Timecode, fehlenden Timecode, 120 fps und ungültige Metadaten, Simulatorstart samt Screenshot, unsigned Geräte-Compile, Profil-/Identitätsprüfung, Archiv, Apple-Code-Signatur, IPA-Export und Pages. Der erneute öffentliche Abruf bestätigte 4.947.942 Byte, Bundle `de.p1337.LoRaLab`, Version/Build, eingebettetes Profil, Mach-O, CodeResources, Changelog, Drittanbieterhinweise, Manifest/dynamischen Installationslink und SHA-256 `7b79a941b39c082d0c8350cc08c98589eda783b4e79402f6900fdf9941b0f6b3`; echte Action-5-Pro-Datei-/Fotos-/OTG-, Vision-QR- und Fahrtverknüpfungsabnahme bleibt offen.
- [x] Aktueller signierter Referenzstand 2.42.0 (Build 161): CI-Lauf 161 bestand Swift-Syntax, sämtliche Referenztests einschließlich des begrenzten Kamera-QR-Scanplans mit Randabdeckung, 240-Frame-Obergrenze, Deduplizierung und Alignmentübergabe, Simulatorstart samt Screenshot, unsigned Geräte-Compile, Profil-/Identitätsprüfung, Archiv, Apple-Code-Signatur, IPA-Export und Pages. Der erneute öffentliche Abruf bestätigte 4.989.429 Byte, Bundle `de.p1337.LoRaLab`, Version/Build, eingebettetes Profil, Mach-O, Changelog, Drittanbieterhinweise, Manifest/dynamischen Installationslink und SHA-256 `dab156d1fc8b2785af5e4678d9da15c80c6b3ff622d5fe16355f0f58482046d6`; echte Action-5-Pro-Datei-, Licht-/Winkel-, Fotos-/OTG- und Fahrtverknüpfungsabnahme bleibt offen.
- [x] Aktueller signierter Referenzstand 2.43.0 (Build 162): CI-Lauf 162 bestand Swift-Syntax, sämtliche Referenztests einschließlich `RideVideoLink`-Roundtrip, Ersatz, getrennten Fahrten, Entfernen und beschädigten Daten, Simulatorstart samt Screenshot, unsigned Geräte-Compile, Profil-/Identitätsprüfung, Archiv, Apple-Code-Signatur, IPA-Export und Pages. Der erneute öffentliche Abruf bestätigte 5.030.413 Byte, Bundle `de.p1337.LoRaLab`, Version/Build, eingebettetes Profil, Mach-O, Changelog, Drittanbieterhinweise, Manifest/dynamischen Installationslink und SHA-256 `1cc1c79511336317ef1d686b440c40047e696fcf111d05ea2f9f5c10ad3408c3`; echte Action-5-Pro-/iCloud-Datei-, Berechtigungswiederherstellungs- und zeitgekoppelte Wiedergabeabnahme bleibt offen.
- [x] Aktueller signierter Referenzstand 2.44.0 (Build 163): CI-Lauf 163 bestand Swift-Syntax, sämtliche Referenztests einschließlich zeitgekoppelter Action-Video-Offset-/Drift-Abbildung, GPX-/Sensorinterpolation, sichtbarer GPS-Lücken und Rand-/Fehlerfällen, Simulatorstart samt Screenshot, unsigned Geräte-Compile, Profil-/Identitätsprüfung, Archiv, Apple-Code-Signatur, IPA-Export und Pages. Der erneute öffentliche Abruf bestätigte 5.065.857 Byte, Bundle `de.p1337.LoRaLab`, Version/Build, eingebettetes Profil, Mach-O, Changelog, Drittanbieterhinweise, Manifest/dynamischen Installationslink und SHA-256 `4c31793b250c12a605a3c2d21640b98db2809fd697eb19ddf1427729fa0c08d2`; echte Action-5-Pro-/iCloud-Datei-, Berechtigungswiederherstellungs- und optische Wiedergabeabnahme bleibt offen.
- [x] Aktueller signierter Referenzstand 2.45.0 (Build 164): CI-Lauf 164 bestand Swift-Syntax, sämtliche Referenztests einschließlich Sensorfrische/-plausibilität, Zuordnung zum GPS-Punkt, atomarer Relaunch-Wiederherstellung und GPX-Sensor-Roundtrip, Simulatorstart samt Screenshot, unsigned Geräte-Compile, Profil-/Identitätsprüfung, Archiv, Apple-Code-Signatur, IPA-Export und Pages. Der erneute öffentliche Abruf bestätigte 5.071.520 Byte, Bundle `de.p1337.LoRaLab`, Version/Build, Manifest/dynamischen Installationslink und SHA-256 `9d522cb375ae7a974de7feeed6ad06c4652288f2c92551f5342f7e1aec82cb21`; echte Brustgurt-/Kadenz-/Leistungs-/Temperatur-/FTMS-Aufzeichnung auf dem iPhone bleibt offen.
- [x] Aktueller signierter Referenzstand 2.46.0 (Build 166): CI-Lauf 166 bestand Swift-Syntax, sämtliche Referenztests einschließlich begrenzter manueller Action-Video-Offsetkorrektur, wirksamem Offset und Store-Roundtrip, Simulatorstart samt Screenshot, unsigned Geräte-Compile, Profil-/Identitätsprüfung, Archiv, Apple-Code-Signatur, IPA-Export und Pages. Der erneute öffentliche Abruf bestätigte 5.082.863 Byte, Bundle `de.p1337.LoRaLab`, Version/Build, Manifest/dynamischen Installationslink und SHA-256 `c075febb2012a74bd84d6b2a1760c1ae873d0057820a8ff69a988510ddc076b1`; echte Action-5-Pro-/iCloud-Wiedergabe, Berechtigungswiederherstellung und optische Synchronität auf dem iPhone bleiben offen.
- [x] Aktueller signierter Referenzstand 2.47.0 (Build 167): CI-Lauf 167 bestand Swift-Syntax, sämtliche Referenztests einschließlich der getrennten Kartenwahl und ausdrücklichen Routenstartbestätigung mit Abbruch-/Entwurfsfällen, Simulatorstart samt Screenshot, unsigned Geräte-Compile, Profil-/Identitätsprüfung, Archiv, Apple-Code-Signatur, IPA-Export und Pages. Der erneute öffentliche Abruf bestätigte 5.088.560 Byte, Bundle `de.p1337.LoRaLab`, Version/Build, Manifest/dynamischen Installationslink und SHA-256 `66643338aece612a5d2911202e731f9f64403c41aea9fba9c8570dfd447857c7`; echte iPhone-Bedienung und Navigationsfahrt bleiben offen.
- [x] Aktueller signierter Referenzstand 2.48.0 (Build 168): CI-Lauf 168 bestand Swift-Syntax, sämtliche Referenztests einschließlich vollständiger FTMS-Energie-/MET-/Zeitdekodierung, reservierter Ungültigwerte und des neuen Kalorien-Cockpitfelds, Simulatorstart samt Screenshot, unsigned Geräte-Compile, Profil-/Identitätsprüfung, Archiv, Apple-Code-Signatur, IPA-Export und Pages. Der erneute öffentliche Abruf bestätigte 5.090.424 Byte, Bundle `de.p1337.LoRaLab`, Version/Build, Manifest/dynamischen Installationslink und SHA-256 `6350175ba48beb1658b039cbeb1cba1afb6285ab2ef1f4f42864697c6bf7279f`; reale D100-Ausgabe, Trainer-Neustart sowie Outdoor-/HealthKit-Kalorien bleiben offen.
- [ ] Keine Erfolgsmeldung für Gesamtumfang vor echter Geräte-, Sensor-, HealthKit-, Signatur- und OTA-Abnahme.

## Technische Primärquellen

- Fitmeter-Mindestumfang: <https://fitmeter.net/bike/> und <https://apps.apple.com/de/app/fitmeter-bike-fahrrad-tacho/id1088672024>
- Apple Workout/Watch-Spiegelung: <https://developer.apple.com/documentation/healthkit/building-a-multidevice-workout-app>
- HealthKit-Workout-Route: <https://developer.apple.com/documentation/healthkit/creating-a-workout-route>
- HealthKit-Fahrradwerte: <https://developer.apple.com/documentation/healthkit/hkquantitytypeidentifier>
- Apple MapKit Fahrradrouting: <https://developer.apple.com/documentation/mapkit/mkdirectionstransporttype/cycling>
- Valhalla-Routingprofile: <https://valhalla.github.io/valhalla/api/route/api-reference/>
- Bluetooth-SIG Assigned Numbers: <https://www.bluetooth.com/specifications/assigned-numbers/>
- Bluetooth Fitness Machine Service 1.0.1: <https://www.bluetooth.com/specifications/specs/fitness-machine-service-1-0-1/>
- OSM-Kachelrichtlinie: <https://operations.osmfoundation.org/policies/tiles/>
