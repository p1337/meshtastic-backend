# BikeXercise – Changelog

## Real Video: eigene aufgezeichnete Fahrten direkt nachfahren

- Real Video öffnet eine nach Fahrt gruppierte Bibliothek eigener GPS-Fahrten mit den zugehörigen gespeicherten Videos. Datum, Fahrtdistanz, Clipanzahl und verfügbare Videodauer. Auswahl lädt die GPX-Strecke und das verknüpfte Video automatisch; manueller Dateiimport bleibt ein separater Ausweichweg.
- Vorhandene iPhone-MP4-Aufnahmen werden zusätzlich im nach Fahrt-ID organisierten lokalen Videoordner anhand der beim Abschluss geschriebenen JSON-Zeitanker erkannt. Fehlende Videoverknüpfungen werden damit in der Bibliothek wieder zugänglich, ohne eine falsche Zuordnung anhand von Dateinamen oder Datum zu raten. Kamera-SD-Originale erfordern weiterhin eine verfügbare Datei und einmaligen Kamera-Sync.
- Bei Teilaufnahmen nur GPS-Zeitbereich mit tatsächlicher Videoabdeckung trainieren. Mehrere Clips werden als getrennte nachfahrbare Abschnitte angezeigt; keine erfundene Videofortsetzung über fehlende Aufnahmen. Zeitabgleich übernimmt gespeicherte Skalierung und Offset einschließlich manueller Korrektur.
- Trainer-/Demogeschwindigkeit steuert die zurückgelegte Distanz; Videotempo folgt der ursprünglichen lokalen Fahrtgeschwindigkeit, Positionskorrekturen erfolgen über den Zeitanker. Im Stand pausiert das Video. Lange GPS-Zeitlücken werden explizit als näherungsweise gekennzeichnet. Keine zusätzliche Widerstandssteuerung in diesem Schritt. Bild proportional ohne Beschnitt.
- Automatischer Bibliotheks-Refresh bei gesicherten Clips. Selbsttest der Distanz-/Video-Zuordnung läuft bei jedem iOS-Build. Reale Wiedergabe mit D100 sowie ältere lokale Aufnahmen auf dem iPhone müssen geprüft werden.


## Actioncam: Ziehen, Andocken und vergrößerte Datenfelder

- Kameraminiatur, angedocktes Bild und frei platzierte Vorschau lassen sich innerhalb des bestehenden Outdoor-Cockpits per Ziehgeste zwischen der oberen Docking-Zone, den Datenfeldern und dem Kartenbereich bewegen. Ein verschiebbarer Platzierungsindikator und markierte Schnappzonen geben Rückmeldung vor dem Loslassen. Kein separates Vollbildfenster.
- Kamerafeld kann ein, zwei oder vier (2 × 2) echte Datenfeldplätze belegen. Verdeckte Messwertkonfigurationen bleiben gespeichert; beim Verkleinern oder Herausziehen erscheinen sie wieder. Beim Verschieben in einen anderen Slot wird der vorherige Messwert wiederhergestellt und der Zielwert gemerkt. Größe im Kontextmenü wählbar.
- Obere und freie Vorschau behalten 16:9 als Standardfläche; gesamtes Quellbild proportional einpassen, ohne verzerren oder erzwungenen Kameramodus. Position, Feldgröße, Ausrichtung und Spiegelung bleiben gespeichert. Karte und GPS-Aufnahme bleiben unabhängig.
- Schnappzonen- und Gestentest am iPhone ausstehend; Grid-Block-Selbsttests decken sämtliche Feldzahlen und Slotpositionen ab.


## Actioncam: dauerhafte Verbindung und gekoppelte Fahrtaufnahme

- Ein bestätigtes direktes Kamerasystem bleibt als gewünschte Verbindung gespeichert. Bereits vorhandenes Kamera-WLAN wird bevorzugt; nach einem fehlgeschlagenen Videohandshake alternierend erneute gezielte Bluetooth-Suche nach der zuletzt gekoppelten Kamera. Begrenztes Retry-Intervall, keine neue Kamera willkürlich auswählen.
- Dauerhafte, vom Nutzer genehmigte iOS-WLAN-Konfiguration statt joinOnce. Keine Löschung der WLAN-Konfiguration beim Transportfehler, App-Wechsel oder Schließen der Kameraansicht. Bereits bestehende iOS-WLAN-Verbindung bleibt nutzbar; automatischer WLAN-Beitritt benötigt weiterhin das passende Apple-Provisionierungsprofil.
- Bestehenden Videoempfang beim App-Wechsel nicht absichtlich trennen. Vorhandene legitime GPS-Hintergrundlaufzeit nutzen; begrenzte UIKit-Hintergrundzeit zur Sicherung einer laufenden Aufnahme. Wenn iOS den Prozess suspendiert, sind ununterbrochener Stream und Aufnahme nicht garantiert. Nach Rückkehr veraltetes Bild verwerfen und Verbindung automatisch wiederherstellen.
- Fahrt und Kameraaufnahme standardmäßig gekoppelt, auch beim Verbinden während einer Fahrt. Auto-Pause beendet nicht die Aufnahme. Fahrtende sichert MP4 und stoppt durch die Automatik gestartete, bestätigte Kameraaufnahme, sofern Fernsteuerung erreichbar. Bei Verbindungsverlust neuer Clip zur gleichen Fahrt; manuelles Stoppen verhindert Auto-Neustart in derselben Fahrt. Kameraaufnahme über vorhandenes bestätigtes Bluetooth, bei reinem Livebild lokale iPhone-Aufnahme. Kamera-Einstellungen enthalten Abschalter für die Automatik.
- Vergrößern erfolgt in der bestehenden Navigation. Kamera-Verbindung/Einstellungen nur als separates Einstellungsblatt, kein Vollbild-Video-Modal. Automatische Wiederverbindung mit expliziter Abbruchmöglichkeit.
- Hardware- und Hintergrundtest auf iPhone erforderlich; Protokoll- und Retry-/Aufnahmelogik werden in CI geprüft.

## Actioncam: Bildausrichtung für jede Montage

- Dauerhaft gespeicherte Bildausrichtung Auto, 0°, 90° rechts, 180° und 90° links/270°. Direkte ±90°-Schaltflächen und Spiegelung in der Livebild-Einstellung. Im angedockten Kamerabild sowie im Kontextmenü des Kamera-Datenfelds ist die Orientierungsauswahl ohne Umweg erreichbar.
- Alle Livebild-Ansichten verwenden dieselbe Ausrichtung; keine Neuverbindung oder Änderung der Karte. Die Video-Unterebene wird gedreht, bei 90°/270° mit vertauschten Fit-Achsen. Spiegelung bleibt horizontal in Bildschirmkoordinaten.
- Auto wertet optionale standardisierte H.264 Display-Orientation-SEI aus (Typ 47, Drehung in 90°-Schritten, Flip-Flags, Wiederholungs- und Cancel-Signal). Ohne auswertbare Metadaten bleibt die Senderorientierung erhalten; keine spekulative Horizonterkennung. Manuelle Auswahl überschreibt Auto. Ob die konkrete DJI-Firmware dieses Signal sendet, ist noch nicht bestätigt.
- Die Einstellung verändert ausschließlich die Vorschau. Originaldateien der Kamera und der lokale H.264-MP4-Aufzeichnungsstrom bleiben unverändert. Transporttests für manuelle Drehung, Metadaten, Wiederholungszustand und fehlerhafte SEI. iPhone-Sichtprüfung noch erforderlich.
- Buildkorrektur für die vorherige Kamera-Overlay-Vermeidung: CoreGraphics explizit importiert, nächste sichtbare Markerposition mit einfachen typisierten Ausdrücken berechnet.

## Actioncam: iOS-WLAN-Rückkehr und Kopplungsstabilität

- Bei fehlender Hotspot-Konfiguration im Apple-Signaturprofil bleibt die ausgelesene Kamera-SSID im Assistenten sichtbar. Das Kamerapasswort kann ausdrücklich in die lokale, nach 90 Sekunden ablaufende Zwischenablage übernommen werden; es wird nicht gespeichert. Sobald der Kameranetzzugang nach Rückkehr erkannt wird, startet die Vorschauprüfung automatisch. Bereits verbundenes Kameranetz benötigt keine weitere Systemabfrage.
- BLE wird bei bestehender WLAN-Verbindung sofort und sonst nach der iOS-WLAN-Anforderung freigegeben, spätestens vor dem Datalink. Normaler Bluetooth-Verbindungsabbau während der WLAN-Phase wird nicht als fehlgeschlagene Kopplung interpretiert. Ein tatsächlich empfangenes H.264-Bild bleibt das einzige Erfolgskriterium.
- Apple-HotspotConfiguration fehlt im derzeitigen Ad-Hoc-Profil; diese Capability muss vor einer vollständig automatischen WLAN-Ersteinrichtung am App-ID-Profil ergänzt werden. Hardwaretest erforderlich.

## Actioncam: direkte Ein-Klick-Verbindung zur Action 5 Pro (experimentell)

- Standardbutton startet Bluetooth-Medienkopplung, automatisch bekannte oder einzige Kamera auswählen; erstmalige Freigabe am Gerät bestätigen.
- Kamera-SSID und WPA-Passwort nach Freigabe direkt von der Kamera lesen. Bei bereits verbundenem Kamera-WLAN unmittelbar den nativen Videokanal öffnen. Andernfalls öffentliche iOS-Hotspot-Konfiguration mit Bestätigungsdialog; bestehende Apple-Provisionierung erlaubt automatische Assoziation momentan nicht garantiert. Bei Fehler konkretes Kameranetz anzeigen und nach manuellem Beitritt fortsetzen. Keine Zugangsdaten im Quellcode, kein RTMP-Paste, kein zweites Gerät.
- BLE-Medienverbindung wird vor dem WLAN-Datalink freigegeben. TCP 7001 / UDP 9004, dokumentierte Action-5-Pro-Sitzungsregistrierung, Prüfsummen, Window-ACK, Heartbeat und H.264-Access-Unit-Reassembly. Kein Kamera-Moduswechsel.
- Tatsächlich dekodierbares Video ist Voraussetzung für den Erfolgszustand. Bestehende Miniatur, Vollbild, Spiegelung und lokale MP4-Aufzeichnung verwenden auch das native Bild. Direkte Kamera-Vorschau typischerweise 720p30, nicht Kamera-Originalauflösung. Separater R SDK-Aufnahmesteuerungsmodus bleibt erhalten. Mimo/RTMP nur unter anderen Verbindungsmethoden.
- Parallel entwickelte Ansätze zusammengeführt; nur ein direkter Medientransport und DUML-Parser. Bekannte Geräte der R SDK-Fernsteuerung bleiben gespeichert. Existierende Signierung beibehalten, automatische WLAN-Capability nur mit autorisiertem Apple-Profil. Native Verbindung und Kamerafirmware müssen real getestet werden.

## Actioncam: geführte Verbindung vor Einstellungen

- Ohne bestätigtes Livebild oder Bluetooth-Kopplung zeigt die Kameraseite nur einen kompakten Verbindungsbildschirm mit „Kamera verbinden“. Keine Aufnahme-, Spiegelungs-, Speicher- oder Vollbildoptionen, kein automatischer Bluetooth-Scan beim Öffnen.
- Verbindungsassistent empfiehlt WLAN für Livebild, Rückblick und iPhone-Video; Bluetooth danach optional zur Fernsteuerung. Für reine Kameraaufnahme direkt Bluetooth. WLAN-RTMP-Empfänger und Bluetooth-Suche starten erst nach Auswahl. Abgebrochene neue Verbindungsversuche werden beendet, bestehende erfolgreiche Links bleiben bestehen.
- Bei WLAN führt der Assistent über gemeinsames Netzwerk, DJI Mimo und kopierbare lokale RTMP-Adresse zum bestätigten Videobild. Bluetooth führt über die Gerätesuche, Auswahl und Bestätigung auf der Kamera. WLAN-Empfänger allein oder nur entdeckte BLE-Geräte zählen nicht als Verbindung.
- Bei Bluetooth ohne Livebild nur Kamerastatus und Kameraaufnahme; bei WLAN ohne Bluetooth iPhone-Aufnahme und Bildfunktionen. Bei beiden Links Auswahl des Aufnahmeziels. Zusätzliche Einstellungen am Ende der Seite eingeklappt. Fällt die letzte Verbindung weg, werden die Einstellungen wieder ausgeblendet.
- Direkte automatische DJI-WLAN-Kopplung und geräteunabhängiger WLAN-Scan sind nicht Bestandteil dieser Version. Bluetooth/WLAN-Koexistenz und tatsächlicher Verbindungsassistent auf dem iPhone müssen mit realer Kamera geprüft werden.

## Flüssigere Outdoor-Kartennavigation

- Kamera und Positionsmarker verwenden dieselbe native, auf maximal 30 Hz begrenzte Darstellungsinterpolation zwischen bestätigten GPS-Messpunkten. Keine Extrapolation oder Änderung der aufgezeichneten GPS-Daten. Zeitlich begrenzte Interpolation, kontinuierlicher Zoom und kürzester Drehweg beim Wechsel über Nord.
- Statt mehrerer Kameraänderungen durch einzelne Latitude-/Longitude-/Tempo-/Kurs-Observer und bis zu acht nachträglicher Kamerasprünge gibt es nur noch einen gemeinsamen Kamerazustand. Korrektur der Markerposition wird in die laufende Bewegung eingeblendet. Bei Stillstand pausiert die Darstellungsuhr.
- Gefahrene Strecke wird inkrementell in unveränderlichen Abschnitten mit 256 Segmenten dargestellt; nur der kurze letzte Abschnitt wird aktualisiert. Aktive Routengeometrie wird nur bei Routenwechsel neu aufgebaut. Der Sekundentimer aktualisiert ausschließlich die Fahrzeitwerte, nicht den gesamten GPS-Track. Ein abgelehnter Aufzeichnungspunkt setzt die aktuelle Live-Position nicht mehr zurück.
- Kartenarten, Zoom, manuelle Gesten, Routing, Haptik und Aufzeichnungsdaten bleiben erhalten. Die genaue Bildrate und Markerposition müssen auf dem iPhone unter realer Kartenlast überprüft werden.
- OSM-Cache: normalisierte Dateipfade für Wiederverwendung desselben Gebiets; Test prüft vollständige Abdeckung und korrekten Pfad getrennt.

## Indoor-Minimap und dauerhafte lokale OSM-Datenbank

- Eigenständige OSM-Umgebungskarte in der Indoor-Minimap: helle graue Straßen und Wege, tatsächliche Kreuzungspunkte, blaue Route, orange gefahrene Spur, grüne gewählte Abzweigung. Sichtbare Lade-/Fehlerzustände und Anzahl möglicher Links-/Rechtsabbiegungen.
- Vollständige rohe Overpass-Antworten mit Wegen, OSM-Knoten, Geometrie und Zugangsregeln werden dauerhaft im eigenen lokalen Application-Support-Ordner gespeichert. 500.000.000 Bytes Obergrenze für Kartendokumente; am längsten ungenutzte Gebiete werden zuerst entfernt. Gleiches Abfragegebiet wird ersetzt, vorhandene vollständige Abdeckung wiederverwendet; benachbarte Abfragen können sich überlappen. Fünf dekodierte Graphen im Arbeitsspeicher.
- Gemeinsamer Cache für realen und virtuellen Standort. App-Start und Bewegung im Vordergrund nutzen vorhandene GPS-Freigabe; reale Umgebung mindestens 300 m, erneute Abdeckungsprüfung nach 250 m und Zeitlimit, 600 m Downloadpuffer. Indoor lädt rollierend größere Bereiche. Fußwege, Radwege und Feldwege bleiben sichtbar, auch wenn sie nicht als Fahrrad-Abzweigung zulässig sind. Keine neue Hintergrund-Ortung.
- Lokale Datenbank wird zuerst geprüft, danach primärer Overpass-Endpunkt und nur bei Fehler zweiter Endpunkt. Fehler werden nicht als fehlende Straßen interpretiert. Ein lokaler Gebietsabruf zur Zeit; begrenzte Abfragen und Wiederholungsintervalle. Nicht zwangsweise erneuert, offline verfügbar; Kartenalter kann sich unterscheiden.
- Einstellungen → Kartenspeicher → Lokale OSM-Datenbank: tatsächliche gespeicherte Dokumentgröße, Gebietsanzahl, reales automatisches Speichern abschalten und ausschließlich Kartenspeicher löschen. Kein iCloud-Backup dieser Gebiete. Neue Abfragen übermitteln Kartenkoordinaten an öffentliche OSM-Dienste.
- Robusterer Abgleich versetzter GPX-/Apple-Geometrie mit gerichteten OSM-Knoten; getrennte Brückenkreuzungen sind keine auswählbaren Abbiegungen. Bekannte Sackgassen bleiben aus der Abbiegeauswahl ausgeschlossen. Selbsttests für Wegfilter, Persistenz, Abdeckung, LRU-Limit, Ersatz, Löschung und versetzte Routen.
- Offline verfügbar ist das gespeicherte OSM-Straßennetz, nicht automatisch Apple-Luftbilder, Look Around oder sämtliche Routingdienste. Öffentliche Overpass-Server ohne Verfügbarkeitsgarantie; für größeren Produktivbetrieb eigenen oder vertraglich abgesicherten Dienst einplanen. Reale Abnahme der Minimap und Langzeit-Speicherverhalten auf iPhone offen.

## Direkter Zugang zum Fahrrad-Navi

- Neuer Ziel-Knopf in der rechten Outdoor-Steuerleiste direkt oberhalb der Musiksteuerung. Auch bei deaktiviertem Musikplayer verfügbar. Orange ohne aktive Route, grün bei aktiver Route.
- Öffnet dieselbe bestehende Zielsuche mit GPS-Startpunkt, Fahrradprofil, Routenauswahl und Bestätigung wie bisher in den Einstellungen. Laufende Fahrtaufzeichnung und Musik bleiben unabhängig; bestehende Zwischenziele werden nach der bisherigen Zielwechsel-Logik berücksichtigt.

## Lautloser App-Start

- Synthetische Startbegrüßung einschließlich ihrer Sprachhaptik und zugehörigen Einstellungsoption vollständig entfernt. X-Logo weiterhin 300 ms im SwiftUI-Startfenster. Eine eigene, professionell aufgenommene Tonspur kann später ergänzt werden. Navigationsansagen und normale Bedienhaptik bleiben unverändert.

## Actioncam: lokales Livebild und Aufnahme (erste Hardware-Testversion)

- Neues wählbares Outdoor-Cockpitfeld Kamera/Livebild, bei fehlendem Signal mit Verbindungsaufforderung, Antippen öffnet die große Vorschau und Einstellungen; langes Drücken ändert die Feldbelegung.
- Lokaler RTMP-Empfänger mit eigenem zufälligen Stream-Schlüssel und H.264-Vorschau bis 1080p. Keine Cloud, kein zusätzlicher Server. Auf Wunsch gespiegelte Vorschau als Rückblick, bei Signalverlust wird das Bild entfernt.
- DJI R SDK: Bluetooth-Suche, explizite Kopplung mit Bestätigung am Gerät, tatsächlicher Kamera-, Akku- und Speicherstatus sowie Start/Stopp in einem unterstützten Aufnahmemodus. Keine Änderung der SensorHub-Verbindungen.
- Aufnahmeziel iPhone oder Kamera; iPhone schreibt den empfangenen H.264-Stream ohne erneute Kompression als MP4 (erste Stufe ohne Ton). Speicherung pro Fahrt-ID, Zeitanker beim Empfang, optionale Dateien-Ordnerkopie und bestehende Fahrthistorie/Videoverknüpfung. Bei getrenntem Stream, App-Hintergrund, wenig Speicher oder Fahrtwechsel wird das Video abgeschlossen. GPS-Aufzeichnung bleibt unabhängig.
- WLAN-Start zunächst über DJI Mimo (RTMP, 1080p, 3/6 Mbit/s), gemeinsames WLAN/Hotspot erforderlich. Keine automatische Mimo-Emulation, Auflösung/Bitrate werden am Sender eingestellt. Gleichzeitige Bluetooth-Steuerung und Livebild, Kameraspeicher im Livemodus, Rückblick-Latenz und reale iPhone-Aufnahme noch hardwareabhängig zu prüfen.
- Obligatorischer Transport-Selbsttest für RTMP-Fragmente, Chunk-Größen, Zeitstempel, AMF und DJI-CRC-Referenzframe.

## Indoor: Abzweige, Wenden und Controller

- Fahrtstart: ein orangefarbener Lichtimpuls umläuft die bestehende Kontur im Sekundentakt, sobald die Fahrt bereit ist; reduzierte Bewegung verwendet einen statischen Rahmen.
- Minimap: bekannte befahrbare Abzweige im lokalen Korridor grau, gewählte Abzweigung grün mit Auswahlindex und Entfernung. Mehrfacher Tastendruck gleicher Richtung schaltet die Optionen durch; Gegenrichtung oder Geradeaus bricht die noch nicht ausgeführte Abbiegung ab. Übernahme erst unmittelbar vor der Kreuzung.
- Bekannte Sackgassen werden im gerichteten OSM-Fahrradgraphen ausgesondert. Bei unvollständiger Graphabdeckung oder fehlender Weiterroute wird der bekannte Rückweg vor dem Streckenende angehängt. Eine geführte Fahrt behält bei automatischer Wende die ursprüngliche Zielrichtung.
- Pfeile links/rechts und Z/A wählen Abbiegungen; Pfeil oben bricht ab, Pfeil unten wendet bewusst auf dem gefahrenen Weg. Y zoomt hinein, B hinaus, Plus/Minus bleiben Tempo. Der manuelle Rückweg einer Zielfahrt hat ein bewusst geändertes Ziel; automatische Sackgassenwenden nicht.
- Referenztests für mehrere Ausgänge derselben Richtung, Sackgassen, zyklische Auswahl, Abbruch und Rückweg. Live-Test mit Click-Controller und echter Karte noch offen.

## Neues Design und Standortwahl

- Neuer sichtbarer App-Name BikeXercise, blau-graues Routen-X mit vier Pins als App-Icon, Startmotiv, Info-Logo und Installationsseiten-Logo. Bundle-ID und vorhandene Datenspeicher bleiben unverändert.
- Startmotiv wird im SwiftUI-Startfenster für 300 ms angezeigt; die englische Begrüßung "Let's BikeXercise!" startet einmal pro Kaltstart mit wortgebundenen haptischen Akzenten und geschätzten Silbenabständen. Stummschaltung für Audio über die Ambient-Audiositzung, bei Medienlautstärke null keine Begrüßung. Begrüßung unter Über BikeXercise abschaltbar.
- GPS-Fadenkreuze an den Start- und Zielfeldern der freien Indoor-Fahrt sowie in der Outdoor-Zielplanung. Auswahl übernimmt die tatsächlichen Koordinaten und verändert keine laufende Aufzeichnung. Standortfreigabe und ausreichend genaue Messung werden geprüft.
- Prüfung von Aussprache, Haptik, Stummschalter, Startdauer und Standortwahl auf physischem iPhone noch offen.

## 2.49.0 – Messquelle je Wert wählen

- Unter **Indoor → Fahrradsensoren und Trainer → Messquellen wählen** kann für
  Puls, Trittfrequenz, Leistung, Geschwindigkeit, Pedalbalance, Temperatur,
  Sensor-Akku und Trainer-Kalorien entweder **Automatisch** oder ein bestimmtes
  entdecktes Gerät gewählt werden. Die Auswahl bleibt lokal gespeichert.
- Automatisch gewinnt der zuletzt aktualisierte verbundene Sensor. Eine
  bevorzugte Quelle hat Vorrang, solange sie verbunden ist und einen Wert
  liefert; bei Trennung oder fehlendem Wert übernimmt deterministisch eine
  andere verbundene Quelle. Cockpit, Aufzeichnung und Quellenkennzeichen nutzen
  gemeinsam diese eine Auswahl im bestehenden `SensorHub`.
- Ein Foundation-Referenztest deckt automatische Wahl, Vorrang, Ausfall,
  deterministische Gleichstände, Speicherung und beschädigte Voreinstellungen
  ab. Die reale Abnahme mit mehreren gleichartigen BLE-Sensoren bleibt offen.
- CI-Lauf 169 bestand Referenztests, Swift-Syntax, Simulatorstart, unsigned
  Geräte-Compile, Archiv, Apple-Signierung, IPA-Export und OTA-/Pages-
  Deployment. Der öffentliche Wiederabruf bestätigte Version 2.49.0, Build 169,
  5.114.643 Byte und SHA-256
  `dafe637b8f8a4ed72471d16b0513f5597fb2dbb3a66124943a5f5cc7994d19c5`.

## 2.48.0 – Trainer-Kalorien ohne Schätzung

- Das standardisierte FTMS-Indoor-Bike-Datenpaket wird jetzt vollständig bis
  zu Gesamtenergie, Energie pro Stunde/Minute, MET sowie verstrichener und
  verbleibender Zeit dekodiert. Reservierte Ungültigwerte werden nicht als
  echte Messung angezeigt.
- Vom Trainer gemeldete Gesamtenergie erscheint als **Kalorien** im Indoor-
  Livebereich, in der jeweiligen Gerätezeile und als frei wählbares Cockpit-
  Feld. Das Quellenkennzeichen lautet ausdrücklich **FTMS**; Streckenschmiede
  erfindet daraus keine Outdoor- oder HealthKit-Kalorien.
- Referenzvektoren prüfen alle neuen FTMS-Felder, die Byte-Reihenfolge und die
  ungültigen Energiekennungen. Die reale Ausgabe des D100 und das Verhalten
  nach einem Trainer-Neustart bleiben auf echter Hardware zu prüfen.
- CI-Lauf 168 bestand diese Referenzvektoren, Swift-Syntax, sämtliche übrigen
  Referenztests, Simulatorstart, unsigned Geräte-Compile, Archiv,
  Apple-Signatur, IPA-Export und OTA-/Pages-Deployment. Der öffentliche
  Wiederabruf bestätigte Version 2.48.0, Build 168, 5.090.424 Byte und
  SHA-256
  `6350175ba48beb1658b039cbeb1cba1afb6285ab2ef1f4f42864697c6bf7279f`.

## 2.47.0 – Navigation bewusst starten

- **Übernehmen** aktiviert eine berechnete Route nicht mehr unmittelbar. Nach
  der Kartenwahl zeigt Streckenschmiede Ziel, Distanz, erwartete Zeit,
  Routinganbieter und sichtbare Karte in einer letzten Bestätigung.
- Erst **Navigation starten** ersetzt beziehungsweise aktiviert die Route.
  Abbrechen verwirft den vorgemerkten Entwurf; die bisherige aktive Route und
  ihre Zwischenziele bleiben unverändert.
- Ein reiner Zustandsautomat prüft, dass Kartenwahl und finaler Start getrennt
  bleiben, ein neuer Entwurf keine alte Kartenwahl erbt und Bestätigen oder
  Abbrechen alle vorgemerkten Daten verbraucht. Die Bedienung auf dem echten
  iPhone bleibt zu prüfen.
- CI-Lauf 167 bestand diesen Zustandsautomat, Swift-Syntax, sämtliche übrigen
  Referenztests, Simulatorstart, unsigned Geräte-Compile, Archiv,
  Apple-Signatur, IPA-Export und OTA-/Pages-Deployment. Der öffentliche
  Wiederabruf bestätigte Version 2.47.0, Build 167, 5.088.560 Byte und
  SHA-256
  `66643338aece612a5d2911202e731f9f64403c41aea9fba9c8570dfd447857c7`.

## 2.46.0 – Action-Video manuell feinjustieren

- Im zeitgekoppelten Action-Video-Player lässt sich die automatisch aus den
  QR-Ankern berechnete Synchronisation jetzt während der Wiedergabe in
  0,1-Sekunden-Schritten feinjustieren. Zusätzliche 1-Sekunden-Tasten und ein
  Regler bis ±30 Sekunden erleichtern den sichtbaren Abgleich.
- Karte und Fahrwerte reagieren sofort auf die Vorschau. Erst **Speichern**
  übernimmt die Korrektur atomar in die vorhandene `RideVideoLink`-
  Verknüpfung; **Zurücksetzen** entfernt sie wieder. QR-Offset, Drift,
  Restfehler und das unveränderte Video-Original bleiben erhalten.
- Das optionale Feld ist abwärtskompatibel zu bestehenden V1-
  Verknüpfungen. Der Speichertest prüft Grenzwerte, wirksamen Offset und den
  Roundtrip. Die optische Synchronität mit einem echten Action-5-Pro-Clip
  muss weiterhin auf dem iPhone geprüft werden.
- CI-Lauf 166 bestand Swift-Syntax, sämtliche Referenztests einschließlich
  der manuellen Offsetkorrektur, Simulatorstart, unsigned Geräte-Compile,
  Archiv, Apple-Signatur, IPA-Export und OTA-/Pages-Deployment. Der
  öffentliche Wiederabruf bestätigte Version 2.46.0, Build 166, 5.082.863
  Byte und SHA-256
  `c075febb2012a74bd84d6b2a1760c1ae873d0057820a8ff69a988510ddc076b1`.

## 2.45.0 – Sensorwerte werden mit der Fahrt gespeichert

- Während der GPS-Aufzeichnung übernimmt die Fahrt jetzt zeitlich passende
  BLE-/FTMS-Werte für Puls, Trittfrequenz, Leistung und
  Umgebungstemperatur. Sie bleiben im atomaren Wiederherstellungsstand und
  werden anschließend in die GPX geschrieben.
- Schnell wechselnde Werte verfallen nach fünf Sekunden. Temperatur darf bis
  zu fünf Minuten alt sein; spätere, unplausible oder bereits veraltete Werte
  werden nicht in frühere GPS-Punkte kopiert. Ein Sensorabbruch erzeugt daher
  keine endlos fortgeschriebene Messreihe.
- Fahrtdiagramme, TCX/CSV/FIT-Export und die zeitgekoppelte
  Action-Video-Wiedergabe erhalten diese real aufgezeichneten Werte über
  denselben vorhandenen GPX-Pfad. GPS-Distanz und GPS-Geschwindigkeit bleiben
  unabhängig, damit Sensorquellen nicht doppelt gezählt werden.
- Ein neuer Referenztest prüft Frischegrenzen, Empfangsreihenfolge,
  Plausibilitätsgrenzen, die Zuordnung zum GPS-Punkt und den
  GPX-Export/Import-Roundtrip. Die echte Aufzeichnung mit Brustgurt,
  Kadenz-/Leistungs-/Temperatursensor und FTMS-Trainer muss weiterhin auf dem
  iPhone geprüft werden.
- CI-Lauf 164 bestand diesen Test, die Relaunch-Wiederherstellung der
  Sensordaten, Swift-Syntax, Simulator, unsigned Geräte-Compile,
  Apple-Signatur, IPA-Export und OTA-/Pages-Deployment. Der öffentliche
  Wiederabruf bestätigte Version 2.45.0, Build 164, 5.071.520 Byte und
  SHA-256
  `9d522cb375ae7a974de7feeed6ad06c4652288f2c92551f5342f7e1aec82cb21`.

## 2.44.0 – Action-Video folgt der aufgezeichneten Fahrt

- Verknüpfte Action-5-Pro-Videos lassen sich jetzt direkt aus den
  Fahrtdetails in einem eigenen Player öffnen. Die gespeicherte
  Security-Scoped-Dateien-/iCloud-Freigabe wird wiederhergestellt und bei
  Bedarf erneuert; das Original bleibt unverändert.
- Videopositionen werden mit dem gespeicherten Offset und der Drift auf die
  monotone Fahrtzeit abgebildet. Ein cyanfarbener Punkt folgt auf der
  Streckenkarte; Tempo, Höhe, Puls, Trittfrequenz, Leistung und Temperatur
  folgen derselben Videostelle, soweit sie in der GPX vorhanden sind.
- GPS-Pausen über 15 Sekunden werden sichtbar als Lücke angezeigt. In diesem
  Abschnitt erfindet die App weder Position noch Fahrwerte; Videozeit vor und
  nach der Fahrt wird ebenfalls eindeutig gekennzeichnet.
- Ein reiner Referenztest prüft Offset/Drift, zeitliche Interpolation,
  GPX-/Sensorübernahme, große GPS-Lücken, Randbereiche und geschlossene
  Fehlerfälle. Die Wiedergabe einer echten Action-5-Pro-/iCloud-Datei und die
  optische Synchronität müssen weiterhin auf dem echten iPhone geprüft werden.
- CI-Lauf 163 bestand diese Tests, Swift-Syntax, Simulator, unsigned
  Geräte-Compile, Apple-Signatur, IPA-Export und OTA-/Pages-Deployment. Der
  öffentliche Wiederabruf bestätigte Version 2.44.0, Build 163, 5.065.857 Byte
  und SHA-256
  `4c31793b250c12a605a3c2d21640b98db2809fd697eb19ddf1427729fa0c08d2`.

## 2.43.0 – Action-Video dauerhaft mit Fahrt verknüpfen

- Ein erfolgreich geprüftes Action-5-Video kann jetzt ausdrücklich mit der
  lokal vorhandenen Fahrt aus seinem QR-Code verknüpft werden. Codes mehrerer
  Fahrten, unbekannte Fahrt-IDs und nicht plausibel ausrichtbare Anker werden
  geschlossen abgelehnt.
- `RideVideoLink` speichert Fahrt-ID, widerrufbare Leseberechtigung auf das
  unveränderte Original, begrenzte Metadaten, QR-Anker, Offset, Drift,
  Restfehler und Qualitätsstufe versioniert sowie atomar. Derselbe Clip ersetzt
  bei erneuter Freigabe nur seinen alten Link für dieselbe Fahrt.
- Fahrtdetails zeigen alle verknüpften Videos samt Dauer, Ankerzahl, Qualität
  und Timecode-Status. Eine bestätigte Trennung entfernt ausschließlich die
  lokale Verknüpfung; die Video-Originaldatei wird nie gelöscht oder verändert.
- Der reine Speicherkern besitzt Referenztests für Roundtrip, Ersetzen,
  getrennte Fahrten, Entfernen, ungültige Bookmarks und beschädigte Daten.
  Zeitgekoppelte Wiedergabe, echte Action-5-Pro-/iCloud-Dateien und reale
  Berechtigungswiederherstellung auf dem iPhone bleiben offen.
- CI-Lauf 162 bestand diese Tests, Swift-Syntax, Simulator, unsigned
  Geräte-Compile, Apple-Signatur, IPA-Export und OTA-/Pages-Deployment. Der
  öffentliche Wiederabruf bestätigte Version 2.43.0, Build 162, 5.030.413 Byte
  und SHA-256
  `1cc1c79511336317ef1d686b440c40047e696fcf111d05ea2f9f5c10ad3408c3`.

## 2.42.0 – QR-Anker im Action-5-Video erkennen

- Die Videoauswahl sucht jetzt mit Apple Vision nach den gefilmten
  Streckenschmiede-QR-Codes. Anfang und Ende werden dicht geprüft, lange
  Mittelteile adaptiv in begrenzten Stichproben; maximal 240 Frames verhindern
  unkontrollierte Laufzeit und Speicherlast.
- Nur QR-Nutzdaten mit gültiger Fahrt-ID, Zeit, Sequenz und eigener SHA-256-
  Prüfsumme werden übernommen. Wiederholte Sichtungen desselben fünf Sekunden
  gefilmten Codes werden auf den frühesten Videopunkt zusammengeführt;
  fremde/ungültige Codes und mehrere Fahrt-IDs werden sichtbar behandelt.
- Ein Anker zeigt den einfachen Offset-Pfad. Ab zwei plausiblen Ankern zeigt
  die App Offset, Kameradrift, Restfehler und die Entscheidung, ob eine
  manuelle Prüfung nötig ist. Das Originalvideo wird weder kopiert noch
  verändert.
- Scanplan, Frame-Obergrenze, Anfangs-/Endabdeckung, Deduplizierung und
  Übergabe an den robusten Alignmentkern besitzen reine Referenztests. Eine
  echte Action-5-Pro-Datei, schwierige Licht-/Winkelbedingungen und die
  dauerhafte Fahrt-/Videoverknüpfung bleiben offen.
- CI-Lauf 161 bestand diese Tests, Simulator, unsigned Geräte-Compile,
  Apple-Signatur, IPA-Export und OTA-/Pages-Deployment. Der öffentliche
  Wiederabruf bestätigte Version 2.42.0, Build 161, 4.989.429 Byte und SHA-256
  `dab156d1fc8b2785af5e4678d9da15c80c6b3ff622d5fe16355f0f58482046d6`.

## 2.41.0 – Action-5-Pro-Video prüfen

- Im Kamera-Sync kann jetzt eine Videodatei aus dem iOS-Dateiauswahldialog
  geöffnet und ohne Kopie oder Veränderung mit AVFoundation geprüft werden.
- Die App zeigt Dauer, orientierte Auflösung, nominelle Bildrate, Codec,
  Dateigröße, Aufnahmedatum und einen vorhandenen Timecode-Track an.
- Bei mehr als 60 fps oder fehlendem Timecode weist die App ausdrücklich auf
  die erforderlichen Start-/End-QR-Anker hin. Ungültige Dauer, Bildrate,
  Abmessungen oder unlesbare Dateien werden geschlossen abgelehnt.
- Die reine Prüfpolicy besitzt Referenzfälle für Timecode, fehlenden Timecode,
  120 fps und ungültige Metadaten. Vision-QR-Erkennung, dauerhafte
  Fahrtverknüpfung und die echte Prüfung eines Action-5-Pro-Clips bleiben offen.
- CI-Lauf 160 bestand diese Referenztests, Simulator, unsigned Geräte-Compile,
  Apple-Signatur, IPA-Export und OTA-/Pages-Deployment. Der öffentliche
  Wiederabruf bestätigte Version 2.41.0, Build 160, 4.947.942 Byte und SHA-256
  `7b79a941b39c082d0c8350cc08c98589eda783b4e79402f6900fdf9941b0f6b3`.

## 2.40.0 – OSM-Fahrradrouting mit Radwegprofilen

- Der Zielplaner kann jetzt wahlweise Apple Fahrrad oder OSM-basiertes
  Valhalla verwenden. Für Valhalla stehen **Radwege bevorzugt**,
  **Ausgewogen** und **Straße / schnell** bereit; der aktive Fahrradtyp wird
  zusätzlich als Rennrad-, Gravel-/Cross-, MTB- oder Hybridprofil übertragen.
- OSM-Routen enthalten Geometrie, deutsche Manöver, Distanz, Fahrzeit und bis
  zu zwei Alternativen. Zwischenziele, verschobene Marker, kontrollierte
  Neuberechnung und Zielaustausch verwenden danach denselben gespeicherten
  Provider und dasselbe Profil.
- Standard-Routing, Profil, sichtbare Standardkarte und eine austauschbare
  Valhalla-HTTPS-Adresse liegen unter **Karte & Navigation**. Beim Übernehmen
  einer Route fragt die App nochmals, ob Apple, Satellit, Hybrid, OSM,
  CyclOSM oder eine konfigurierte OpenCycleMap-Ebene sichtbar sein soll.
  Kartenstil und Routingmotor bleiben ausdrücklich getrennt.
- Der voreingestellte FOSSGIS-Endpunkt ist als begrenzter öffentlicher
  Testdienst ohne Verfügbarkeitsgarantie gekennzeichnet. Anfragen werden
  identifiziert, auf höchstens ungefähr eine pro Sekunde gedrosselt und eine
  Stunde im Speicher zwischengespeichert; ein öffentlicher Produktivbetrieb
  benötigt einen eigenen oder beauftragten Valhalla-Dienst.
- Reine Referenztests prüfen Profilparameter, Fahrradtyp-Zuordnung,
  Mehrpunktgrenzen, Polyline6, Alternativen, Manöver, Persistenz,
  HTTPS-Endpunkte und beschädigte Antworten. CI-Lauf 159 bestand außerdem
  Simulator, unsigned Geräte-Compile, Apple-Signatur, IPA-Export und
  OTA-/Pages-Deployment. Der öffentliche Wiederabruf bestätigte Version 2.40.0,
  Build 159, 4.919.125 Byte und SHA-256
  `57b5557558f5c2225b4ff342df1eae5c3d39ba072e14f0fadb2f1483319d8bc9`.
  Reale iPhone-Navigationsfahrt und ein belastbarer Produktions-Routingdienst
  stehen weiterhin aus.

## 2.39.0 – Auto-Zoom vor Abbiegehinweisen

- Der abschaltbare Karten-Auto-Zoom reagiert jetzt nicht nur auf das Tempo,
  sondern auch auf die bestätigte Entfernung zum nächsten Manöver. Ab 1.000 m
  vor dem Hinweis wird der Ausschnitt in vier ruhigen Stufen enger; bis 80 m
  vor der Abbiegung beträgt er höchstens 500 m.
- Ohne aktive Route oder bei ungültiger Manöverdistance bleibt das bisherige
  geschwindigkeitsabhängige Verhalten erhalten. Der gespeicherte Standard-Zoom
  wird durch die temporäre Anpassung nicht überschrieben.
- Die reine Kamera-Policy prüft hohe und niedrige Geschwindigkeiten, alle
  relevanten Nahbereiche, eine bereits engere Nutzerwahl sowie ungültige
  Eingaben. CI-Lauf 157 bestand außerdem Simulator, Geräte-Compile,
  Apple-Signatur, IPA-Export und OTA-/Pages-Deployment. Der öffentliche
  Wiederabruf bestätigte Version 2.39.0, Build 157, 4.863.889 Byte und SHA-256
  `161fa13b1d6321fa784e9d9787f864e4dd120887c10897790fa68bf709583cc1`;
  die echte Navigationsfahrt-Abnahme steht weiterhin aus.

## 2.38.0 – Display während einer Fahrt optional wachhalten

- Unter **Einstellungen > Cockpit > Display** kann ausdrücklich aktiviert
  werden, dass der Fahrtbildschirm während einer laufenden oder pausierten
  Fahrt nicht automatisch gesperrt wird.
- Die Einstellung wirkt nur im sichtbaren Fahrtcockpit. Nach Fahrtstopp, beim
  Verlassen des Fahrtcockpits, bei App-Inaktivität oder im Hintergrund wird der
  iPhone-Idle-Timer sofort wieder freigegeben; die App hält das Display nicht
  unbemerkt wach.
- Eine reine Policy prüft alle Kombinationen aus Nutzerschalter, App-Zustand
  und Fahrtzustand. CI-Lauf 156 bestand Referenztests, Simulator/App-Start,
  Geräte-Compile, Archiv, Apple-Signatur, IPA-Export und Pages. Der öffentliche
  Wiederabruf bestätigte Version 2.38.0/Build 156, Bundle
  `de.p1337.LoRaLab`, eingebettetes Profil, ausführbare App, CodeResources,
  Changelog, Manifest/dynamischen Installationslink, 4.862.749 Byte und SHA-256
  `1c923a5873c058ec6ae72b529c9334e8e3c71a282ef39998b47c7dd0b082d948`.
  Reale iPhone-, OLED- und Akkulaufzeit-Abnahme steht noch aus.

## 2.37.0 – Route direkt formen und geordnete Einstellungen

- Die Linie einer aktiven Apple-Fahrradroute lässt sich halten und an die
  gewünschte Stelle ziehen. Während der Geste zeigt ein orangefarbener Marker
  den neuen Durchgangspunkt; beim Loslassen wird er an der gegriffenen
  Routenposition als geordnetes Zwischenziel übernommen und die komplette
  Route neu berechnet.
- Ziel- und Zwischenzielmarker sind ebenfalls verschiebbar. Die sichtbare
  Position springt bis zum erfolgreichen Abschluss auf den alten Stand zurück;
  erst erfolgreiche MapKit-Berechnung und atomare Speicherung ersetzen Route
  und Marker. Importierte GPX-Linien werden nicht still verändert.
- Ein neu gewähltes Ziel ersetzt sofort alle alten Zielmarker, erhält aber
  sämtliche bestehenden Zwischenziele in ihrer Reihenfolge und unabhängige
  Wegpunkte. Die Route wird ab der aktuellen GPS-Position über diese Punkte
  zum neuen Ziel neu berechnet.
- Einstellungen sind nicht mehr eine lange Einzelseite. Eine kompakte native
  Kategorienübersicht führt zu eigenen Seiten für Fahrrad/Aufzeichnung,
  Cockpit, Karte/Navigation, Historie/Statistik, Strecken/Dateien, Musik und
  App-Informationen.
- Referenztests prüfen den eindeutigen Zielaustausch, den Erhalt und die
  Nummerierung aller Zwischenziele sowie unabhängiger Wegpunkte. CI-Lauf 155
  bestand Syntax, alle Referenztests, Simulator/App-Start, Geräte-Compile,
  Archiv, Apple-Signatur, IPA-Export und Pages. Der erneute öffentliche Abruf
  bestätigte 4.858.702 Byte, Version 2.37.0/Build 155, Bundle
  `de.p1337.LoRaLab`, Profil, ausführbare App, CodeResources, Changelog,
  Manifest/Installationslink und SHA-256
  `0d972f76be2afe2d57456efb59f6c1320f2a96dd1e631b1c9dd66f940b0eb77d`.
  Die echte iPhone-Gestenabnahme steht noch aus.

## 2.36.0 – eigene Indoor-Trainingspläne

- In der Indoor-Trainingsbibliothek lassen sich eigene Zeitpläne anlegen,
  bearbeiten, duplizieren und nach Bestätigung löschen. Jeder geordnete
  Abschnitt hat eine Dauer und wahlweise FTP-, Kadenz- und Pulsziel.
- Vorlagen bleiben unveränderbar, können aber mit neuen Plan- und Abschnitts-
  IDs als eigener Plan kopiert werden. Aus jedem gültigen eigenen Plan startet
  dieselbe getestete Intervall- und sichere FTMS-/ERG-Ausführung wie aus einer
  integrierten Vorlage.
- Der lokale, schema-versionierte Store schreibt höchstens 50 Pläne und 1 MiB
  atomar in Application Support. Ungültige Ziele, doppelte IDs,
  Vorlagen-ID-Kollisionen, beschädigte oder übergroße Dateien schlagen
  geschlossen fehl. Ein Referenztest prüft Roundtrip, Bearbeitung,
  Duplizierung, Löschung und Fehlerfälle.
- CI-Lauf 154 bestand einschließlich Apple-Signatur und OTA-/Pages-
  Veröffentlichung; reale iPhone-/D100-Abnahme steht noch aus.

## 2.35.0 – erste strukturierte Indoor-Trainings

- Indoor bietet drei direkt fahrbare Vorlagen: Grundlage 45, Sweet Spot 3 × 8
  und VO₂max 4 × 4 mit Einrollen, Belastung/Erholung und Ausrollen.
- Eine große Intervallansicht zeigt Restzeit, Gesamtfortschritt, Schrittfolge,
  FTP-basierte Leistung, Kadenz und optional Puls. Start, sichere Pause,
  Fortsetzen, Überspringen und bestätigter Stopp unterscheiden abgebrochene
  von vollständig absolvierten Einheiten.
- ERG-Ziele werden nur nach einer ausdrücklich erteilten FTMS-Steuerung, nur
  bei gemeldeter Leistungsfähigkeit und innerhalb des Trainerbereichs gesendet.
  Ohne steuerbaren Trainer bleibt das Programm eine ehrliche Zielanzeige.
- Ein deterministischer Referenztest prüft Vorlagen, Zielskalierung,
  Intervallübergänge, große Zeitsprünge, Pause/Fortsetzung, Stopp und
  geschlossene Validierungsgrenzen.
- Signierter Referenzstand: Version 2.35.0, Build 153 aus
  [CI-Lauf 153](https://github.com/p1337/meshtastic-backend/actions/runs/42645553404).
  Der erneute öffentliche Abruf bestätigte 4.801.124 Byte, Bundle
  `de.p1337.LoRaLab`, Version/Build, eingebettetes Profil, ausführbare App,
  CodeResources, Changelog, Manifest/Installationslink und SHA-256
  `98a5f7a15e8235e8ed94767ff23aa23034a1ce29a08c929c5fc54a6c1ca90206`.
  Reale D100-/ERG- und iPhone-Abnahme stehen noch aus.

## 2.34.0 – FIT-Fahrtenimport

- Der gemeinsame Dateien-/Share-Sheet-Pfad akzeptiert nun auch `.fit`-
  Activity-Dateien und überführt Standard-Records in dasselbe `GPXDocument`
  wie GPX, TCX und CSV. Position, UTC, Höhe, Geschwindigkeit, Puls, Kadenz,
  Leistung und Temperatur bleiben erhalten, soweit sie in Standardfeldern
  vorhanden sind; FIT-Laps werden als getrennte Tracksegmente bewahrt.
- Der eigene Decoder prüft Signatur, Grenzen, optionale Header-CRC und
  verpflichtende Datei-CRC, versteht kleine und große Byte-Reihenfolge,
  lokale Neudefinitionen, komprimierte Zeitstempel und verkettete FIT-Dateien.
  Unbekannte Standardnachrichten und Developer-Felder werden anhand ihrer
  Definition übersprungen und nicht als Messwerte erfunden.
- Die App ist für `com.garmin.fit` registriert. Referenztests prüfen den
  Export/Import-Roundtrip samt Sensoren und Segmenten sowie beschädigte und
  strukturell ungültige Dateien.
- Signierter Referenzstand: Version 2.34.0, Build 152 aus
  [CI-Lauf 152](https://github.com/p1337/meshtastic-backend/actions/runs/42626712639).
  Der erneute öffentliche Abruf bestätigte 4.761.833 Byte, Bundle
  `de.p1337.LoRaLab`, registrierten FIT-Dokumenttyp, Version/Build,
  eingebettetes Profil, ausführbare App, CodeResources, Changelog,
  Manifest/Installationslink und SHA-256
  `91d39da1e44b75670d064ed733aeaa63bd3949ac2dfda0201c2afcbd486bc1db`.
  Reale Dateien von Garmin/Wahoo/DJI sowie Share-Sheet-/iPhone-Abnahme stehen
  noch aus.

## 2.33.0 – FIT-Fahrtexport für DJI Mimo

- Das Teilen-Menü der Fahrtdetails erzeugt neben GPX, TCX und CSV nun eine
  standardkonforme FIT-Cycling-Activity aus derselben lokalen Rohfahrt.
- Jedes GPX-Segment wird als eigene FIT-Runde bewahrt. Datei-ID, Timer-
  Ereignisse, Records, Runden, Session und Activity enthalten Zeit, Position,
  Distanz sowie vorhandene Höhe, Geschwindigkeit, Herzfrequenz, Kadenz,
  Leistung und Temperatur; fehlende Messungen werden nicht erfunden.
- Fehlende oder rückwärts laufende Zeiten, Werte außerhalb des FIT-Bereichs,
  unplausible Koordinaten sowie übergroße Dateien schlagen geschlossen fehl.
  Interne Referenztests prüfen Header, Länge, beide CRCs, Nachrichtentypen,
  Segment-Runden und Sensorfelder.
- Die Release-CI erzeugt eine echte `.fit`-Referenzdatei und dekodiert sie als
  separates Gate mit Garmins offiziellem FIT JavaScript SDK 21.217.0. Das SDK
  wird nicht in die App eingebunden oder mit der IPA ausgeliefert.
- Signierter Referenzstand: Version 2.33.0, Build 150 aus
  [CI-Lauf 150](https://github.com/p1337/meshtastic-backend/actions/runs/42615891341).
  Der erneute öffentliche Abruf bestätigte 4.753.116 Byte, Bundle
  `de.p1337.LoRaLab`, Version/Build, eingebettetes Profil, ausführbare App,
  CodeResources, Changelog, Manifest/Installationslink und SHA-256
  `1aca3a1ad82474311a33f13616066450c40ace41ae49e295a42f2e71154de7b4`.
  Der echte Import in DJI Mimo und andere Drittanbieter-Apps bleibt offen.

## 2.32.0 – TCX- und CSV-Routenimport

- Der vorhandene Dateiimport und „Öffnen mit“/Share Sheet akzeptieren neben
  GPX nun auch TCX sowie das dokumentierte Streckenschmiede-CSV-Format. Alle
  drei Formate enden im vorhandenen `GPXDocument`-Rohdatenpfad; Karte und
  Navigation besitzen keinen zweiten Sonderweg.
- TCX liest Activity- und Course-Tracks samt Segmentgrenzen, Zeit, Position,
  Höhe, Herzfrequenz, Kadenz, Geschwindigkeit und Leistung. Namespace-Präfixe
  werden unterstützt, ungültige Positionspunkte nicht als Route erfunden und
  externe XML-Entitäten bleiben deaktiviert.
- CSV importiert ausschließlich die stabile exportierte Spaltenfolge,
  bewahrt Segmentgrenzen und optionale Sensorwerte und schlägt bei falschem
  Schema, unplausiblen Werten oder unsortierten Indizes geschlossen fehl.
  Dateien bleiben auf 50 MB und 250.000 Punkte begrenzt.
- Referenztests prüfen TCX-Activity/Course, Namespaces, Segmente, Sensorwerte,
  CSV-Export/Import-Roundtrip und geschlossene Fehlerfälle. Öffentlicher
  signierter Referenzstand: Version 2.32.0, Build 148 aus
  [CI-Lauf 148](https://github.com/p1337/meshtastic-backend/actions/runs/42606724581),
  4.744.069 Byte, SHA-256
  `749a4a6099c585b0a3168ef0f9545f4594a33def40e5e870bb578f8ece2c5bb4`.
  Echter Austausch mit Drittanbieter-Apps und FIT bleiben offen.

## 2.31.0 – TCX- und CSV-Fahrtexport

- In den Fahrtdetails öffnet der Teilen-Knopf jetzt ein kompaktes Formatmenü:
  Die originale GPX bleibt unverändert teilbar, zusätzlich entstehen TCX und
  CSV aus genau derselben lokalen Rohdatei.
- TCX bewahrt getrennte Tracksegmente, Position, Zeit, Höhe, kumulierte
  Distanz, Herzfrequenz, Kadenz, Geschwindigkeit und Leistung. Fehlt ein
  Zeitstempel oder läuft die Fahrtzeit rückwärts, wird kein scheinbar gültiges
  TCX erzeugt.
- CSV schreibt stabile, dokumentierte Spalten für Segment/Punkt, UTC,
  Koordinate, Höhe, Tempo, Puls, Kadenz, Leistung und Temperatur. Fehlende
  Werte bleiben leer und werden nicht als Nullmessung erfunden.
- Der reine Exportkern begrenzt Dateigröße und Punktzahl, validiert
  Koordinaten, normalisiert Dateinamen und wird mit Segment-, Sensor-,
  Fehler- und Schreibreferenzfällen geprüft. TCX-/CSV-Import, FIT und echte
  Prüfung in Drittanbieter-Apps bleiben offen.
- Öffentlicher signierter Referenzstand: Version 2.31.0, Build 146 aus
  [CI-Lauf 146](https://github.com/p1337/meshtastic-backend/actions/runs/42598924740),
  4.728.633 Byte, SHA-256
  `c632a3cf1a9503b3655fe46de9e95ff3e53c9c8d5af69d500218aa0a88f45cc9`.

## 2.30.0 – lokale Statistik und persönliche Rekorde

- Unter **Einstellungen > Historie** und direkt aus der Indoor-
  Streckenbibliothek ist jetzt eine Statistikansicht erreichbar. Woche, Monat,
  Jahr oder ein frei gewählter inklusiver Datumsbereich fassen Fahrten,
  Distanz, Fahrzeit, gewichtetes Durchschnittstempo, Maximum und Höhenmeter
  ausschließlich aus der lokalen Historie zusammen.
- Ein Distanzdiagramm gruppiert kurze Zeiträume nach Tagen und lange Zeiträume
  nach Monaten. Persönliche Rekorde zeigen längste Distanz, längste Fahrzeit,
  schnellsten Schnitt, höchstes Tempo und meisten Aufstieg mit Datum.
- Der reine Kern verwendet halb offene Kalenderintervalle, schließt im freien
  Bereich den gewählten Endtag vollständig ein und berechnet den Schnitt aus
  Gesamtdistanz und Gesamtfahrzeit statt aus einem irreführenden Mittelwert.
  Referenztests decken Periodengrenzen, Buckets, Summen und Rekorde ab.
- Indoor/Outdoor-, Fahrrad- und Sensorquellenfilter sowie echte iPhone-,
  Dynamic-Type- und VoiceOver-Abnahme bleiben offen. Öffentlicher signierter
  Referenzstand: Version 2.30.0, Build 143 aus
  [CI-Lauf 143](https://github.com/p1337/meshtastic-backend/actions/runs/42590426765),
  4.713.930 Byte, SHA-256
  `398bf9b4d5577cc75d2f077b8b355f65e6c1d001d8ffd4b710a3a6935cfcf990`.

## 2.29.0 – Fahrtdetails mit Karte und Diagrammen

- Historie und Indoor-Streckenbibliothek öffnen jede gespeicherte Fahrt jetzt
  in einer gemeinsamen Detailansicht. Sie zeigt die lokale GPX als interaktive
  Karte sowie Distanz, Fahrt/Pause, Durchschnitt, Maximum und Auf-/Abstieg.
- Höhenprofil, Geschwindigkeit, Herzfrequenz, Trittfrequenz und Leistung
  erscheinen als eigene Diagramme. Eine gemeinsame Umschaltung wechselt alle
  X-Achsen zwischen Fahrtzeit und zurückgelegter Distanz; nicht vorhandene
  Sensorreihen werden nicht als Nullwerte vorgetäuscht.
- Der reine Auswertungskern verbindet getrennte GPX-Tracksegmente weder durch
  Distanz noch Tempo, lässt nicht monotone Zeitstempel nicht rückwärts laufen,
  verwirft unplausible Werte und begrenzt die UI auf 1.800 repräsentative
  Diagrammpunkte. Referenztests prüfen Ableitung, Grenzen und Reduktion.
- Echte iPhone-, sehr-große-GPX-, Dynamic-Type- und VoiceOver-Abnahme steht
  noch aus. Öffentlicher signierter Referenzstand: Version 2.29.0, Build 142
  aus [CI-Lauf 142](https://github.com/p1337/meshtastic-backend/actions/runs/42527522083),
  4.674.499 Byte, SHA-256
  `dd1c44856554bf22ce97402e88f0c5640149aa0167d868a694f2776dda8f0005`.

## 2.28.0 – eigener Dateien-/iCloud-Musikplayer

### Lokale Musik ohne Konto

- Unter **Einstellungen > Musik** kann genau ein Ordner aus Dateien, iCloud
  Drive oder einem kompatiblen Dateianbieter gewählt werden. Streckenschmiede
  speichert dessen Security-Scoped-Freigabe und verwendet sie ausschließlich
  lesend; „Zugriff entfernen“ löscht keine Musikdateien.
- Der Player indexiert MP3, AAC, M4A/M4B, ALAC, CAF, WAV und AIFF rekursiv,
  begrenzt die Bibliothek auf 5.000 Titel und zeigt sie als eigene
  Wiedergabeliste. Apple Music und Dateien/iCloud sind im bestehenden Blatt
  umschaltbar und verwenden denselben schmalen Seitenplayer.
- Titelwahl, Zurück, Play/Pause, Weiter und Fortschritt sind integriert.
  AVFoundation-Background-Audio, iOS-Unterbrechungen, Kopfhörerabzug,
  Sperrbildschirm-Now-Playing und Headset-/Remote-Befehle sind angebunden.
  Nach einer Navigationsansage übernimmt ein laufender lokaler Titel die
  gemeinsame Audiositzung wieder.
- Der reine Bibliothekskern prüft erlaubte Formate, Pfad-Traversal,
  Deduplizierung, natürliche Sortierung und Größenbegrenzung. Echte Tests mit
  iCloud-On-Demand-Dateien, Bluetooth/Headset, Sperrbildschirm,
  Hintergrundlauf und Navigationsansagen stehen noch aus.
- Öffentlicher signierter Referenzstand: Version 2.28.0, Build 140 aus
  [CI-Lauf 140](https://github.com/p1337/meshtastic-backend/actions/runs/42518718018),
  4.641.737 Byte, SHA-256
  `9fc51c43b30cb4789bc57425fbb886c25d3e15fef904eb9e49ed6895639514b2`.

## 2.27.0

### GPX 1.0/1.1 mit gemeinsamem Import-/Exportkern

- Dateien, „Öffnen mit“ und Share Sheet verwenden jetzt denselben begrenzten
  GPX-Kern. Er versteht GPX 1.0 und 1.1 auch mit Namespace-Präfixen, bewahrt
  getrennte Tracksegmente, Routen, Wegpunkte, Namen, Zeit und Höhe im
  Dokumentmodell und übernimmt ausschließlich gültige Koordinaten.
- Bekannte Trackpunktfelder für Herzfrequenz, Kadenz, Temperatur, Leistung und
  Geschwindigkeit werden gelesen und wieder geschrieben. Für die Navigation
  gewinnt ein vorhandener Track; fehlt er, wird die GPX-Route verwendet.
  Unbekannte Extensions werden noch nicht verlustfrei durch einen vollständigen
  App-Roundtrip getragen.
- Der Tagesexport nutzt denselben Kern statt handgebauter XML-Zeichenketten und
  schreibt GPX 1.1 atomar mit UTC-Zeit, nur belastbarer Höhe und vorhandener
  GPS-Geschwindigkeit. Dateien sind auf 50 MB und 250.000 Punkte begrenzt;
  externe XML-Entitäten bleiben deaktiviert.
- Referenztests prüfen GPX 1.0/1.1, Präfixe, mehrere Tracksegmente,
  Route-/Wegpunkt-Metadaten, bekannte Extensions, ungültige Koordinaten,
  XML-Escaping, geschlossene Fehlerfälle und Export/Import-Roundtrip. Echter
  WhatsApp-/Komoot-/Dateien-Austausch sowie unabhängige Werkzeugprüfung bleiben
  offen.
- Öffentlicher signierter Referenzstand: Version 2.27.0, Build 138 aus
  [CI-Lauf 138](https://github.com/p1337/meshtastic-backend/actions/runs/42510274721),
  4.589.909 Byte, SHA-256
  `79859afce44a5bc7fc389e1d6b18a59701d9e35d785bb69aed031310317e4f62`.

## 2.26.0

### Robuste Live-Steigung im Outdoor-Cockpit

- Jedes der 1/2/4/6/8 Cockpit-Felder kann jetzt auf **Steigung** gestellt
  werden. Der Wert zeigt Vorzeichen und Prozent; solange noch keine belastbare
  Messung vorliegt, bleibt er mit `–` und ohne behauptete Quelle sichtbar.
- Die App berechnet nicht aus zwei einzelnen Höhenpunkten. Ein getrennter Kern
  wartet mindestens 30 Meter Fahrstrecke ab, passt die Höhe über das jüngste
  Wegfenster an und glättet den Wert. Höhenmessungen mit schlechter Genauigkeit,
  GPS-Lücken über 20 Sekunden und unplausible Werte über 35 Prozent werden
  verworfen; Pause, Stopp und Zurücksetzen entfernen einen alten Livewert.
- Nach einer Pause oder Sitzungswiederherstellung wird bewusst neu über 30
  Meter kalibriert, damit kein alter Hangwert als live erscheint. Der
  Referenztest prüft Mindeststrecke, positive und negative Steigung, schlechte
  Höhenwerte, unrealistische Sprünge und GPS-Lücke. Eine echte Vergleichsfahrt
  gegen ein kalibriertes Höhen-/Neigungsmessgerät bleibt offen.
- Öffentlicher signierter Referenzstand: Version 2.26.0, Build 137 aus
  [CI-Lauf 137](https://github.com/p1337/meshtastic-backend/actions/runs/42506014232),
  4.566.233 Byte, SHA-256
  `633ae3ada92e560a26b337bcb32af3a9f6ff8f72a0e42f04fcb984f433787a2b`.

## 2.25.0

### Abschaltbare Sprachführung

- **Einstellungen > Fahrtkarte > Sprachansagen** aktiviert die neue
  iPhone-Sprachführung ausdrücklich; voreingestellt bleibt sie aus.
- Jedes MapKit-Manöver wird höchstens einmal beim Unterschreiten von 250 Metern
  und einmal unmittelbar vor dem Manöver bei 60 Metern angesagt. Ein später
  eintreffender oder unveränderter GPS-Punkt kann keine Ansagewarteschlange
  aufbauen; eine bestätigte Routenabweichung wird einmal bis zur Rückkehr auf
  die Route gesprochen.
- Die Lautstärke ist von 10 bis 100 Prozent einstellbar. Andere Musik oder
  Audiowiedergabe wird standardmäßig nicht abgesenkt; erst der getrennte
  Nutzerschalter aktiviert für die kurze Ansage das zeitlich begrenzte iOS-
  Audio-Ducking und gibt die fremde Audioquelle danach wieder frei.
- Der reine Referenztest prüft Distanzschwellen, Rundung, Einmaligkeit,
  Manöverwechsel, Abweichung, nicht monotone Zeitstempel und Deaktivierung.
  Aussprache, Bluetooth-Audio, Musikabsenkung und Fahrbetrieb müssen auf dem
  echten iPhone geprüft werden; Apple-Watch-Haptik bleibt offen.
- Öffentlicher signierter Referenzstand: Version 2.25.0, Build 135 aus
  [CI-Lauf 135](https://github.com/p1337/meshtastic-backend/actions/runs/42499394685),
  4.561.440 Byte, SHA-256
  `defeec961168dafafebcd9a385b5cf76537c962d8ce6212456539d6a97ac4054`.

## 2.24.0

### Begrenzte haptische Routenwarnung

- **Einstellungen > Fahrtkarte > Haptische Abweichungswarnung** schaltet die
  neue iPhone-Haptik ausdrücklich ein oder aus; voreingestellt ist sie aktiv.
- Erst wenn die bereits entprellte Abweichungswarnung tatsächlich sichtbar
  wird, gibt das iPhone einen Warnimpuls. Einzelne ungenaue GPS-Punkte können
  deshalb weiterhin weder Anzeige noch Haptik auslösen.
- Bleibt die Abweichung bestehen, folgt höchstens alle 30 Sekunden ein
  weiterer Impuls. Jede GPS-Messung vibrieren zu lassen ist ausgeschlossen;
  zeitlich rückwärts eintreffende Messungen werden ignoriert. Nach Rückkehr
  zur Route beginnt eine spätere neue Abweichung wieder mit genau einem
  unmittelbaren Warnimpuls.
- Der reine Referenztest prüft Eintritt, 30-Sekunden-Begrenzung,
  nicht monotone Messungen, Rückkehr, erneute Abweichung und den
  Nutzerschalter. Die physische Haptik auf dem echten iPhone, Sprachansagen
  und Apple-Watch-Haptik bleiben offen.
- Öffentlicher signierter Referenzstand: Version 2.24.0, Build 134 aus
  [CI-Lauf 134](https://github.com/p1337/meshtastic-backend/actions/runs/42494171973),
  4.552.024 Byte, SHA-256
  `f772ef7f50441628b503999b9fa95fd4813238a46d5bda0f7be98bdd0372b048`.

## 2.23.0

### Kontrollierte automatische Neuberechnung

- **Einstellungen > Fahrtkarte > Bei Abweichung neu berechnen** steuert die
  neue automatische Neuberechnung und ist für Apple-Fahrradrouten
  standardmäßig aktiv.
- Nach der bereits entprellten Abweichungswarnung wartet ein zweiter,
  unabhängig getesteter Schutz weitere fünf Sekunden. Erst dann wird ab der
  aktuellen Roh-GPS-Position neu gerechnet; fehlende oder zeitlich
  rückwärts eintreffende Messungen und bereits laufende Anfragen können keine
  parallelen MapKit-Aufrufe auslösen.
- Noch nicht erreichte Zwischenziele bleiben in ihrer Reihenfolge erhalten.
  Bereits passierte Stopps werden nicht erneut angefahren. Antwortet MapKit
  nicht oder wurde die Route während der Anfrage beendet/gewechselt, bleibt
  die bisherige Route samt Markern unverändert aktiv.
- Fehlgeschlagene oder wiederholte Versuche werden mindestens 60 Sekunden
  gedrosselt. Importierte GPX-Routen werden weiterhin nur verfolgt und niemals
  still durch eine Apple-Route ersetzt.
- Referenztests prüfen Verzögerung, Drosselung, GPS-Lücke, nicht monotone
  Zeitstempel, laufende Anfragen, geschlossenes Verhalten für fremde Provider
  und den Erhalt zukünftiger Zwischenziele. Echte Abweichungs- und
  Mehrpunktfahrt auf dem iPhone bleiben offen.
- Öffentlicher signierter Referenzstand: Version 2.23.0, Build 133 aus
  [CI-Lauf 133](https://github.com/p1337/meshtastic-backend/actions/runs/42489121850),
  4.549.201 Byte, SHA-256
  `fd5f2eeb67a2555d3a38fe84779bbf81983943fa4197136cdf54fc873073331a`.

## 2.22.0

### Passende Symbole für Abbiegehinweise

- Der Manöverbalken zeigt nicht mehr für jede Anweisung denselben
  Rechtsabbiegepfeil. Geradeaus, leicht/normal/scharf links oder rechts,
  Wenden, Kreisverkehr, Einfädeln und Ankunft erhalten eigenständige,
  gut unterscheidbare SF-Symbole.
- Weil MapKit keine öffentliche Manöverart liefert, ordnet ein konservativer,
  separat getesteter Kern häufige deutsche und englische Anweisungen zu.
  Unbekannte Formulierungen behalten einen neutralen Navigationspfeil, statt
  eine falsche Richtung vorzutäuschen.
- Referenztests prüfen 13 Richtungs-/Symbolpaare sowie Vorrangregeln für
  Kreisverkehr und ausdrücklich genannte Abbiegerichtungen. Eine echte
  Fahrtabnahme mit den auf dem Gerät gelieferten, regionalen Apple-Texten
  bleibt offen.
- Öffentlicher signierter Referenzstand: Version 2.22.0, Build 132 aus
  [CI-Lauf 132](https://github.com/p1337/meshtastic-backend/actions/runs/42484463501),
  4.539.399 Byte, SHA-256
  `d15f9bde1e8db463779cfa2a068b49899f44e72bc5dacd7ae460177751a7df8e`.

## 2.21.0

### Stabiler Routenfortschritt an Kreuzungen

- Die Live-Navigation merkt sich jetzt den bereits erreichten Fortschritt und
  sucht bei normalen GPS-Folgemessungen nur in einem physikalisch plausiblen
  Korridor davor und dahinter. Eine nahe spätere Linie derselben Route kann den
  Fahrer an einer Kreuzung oder Schleife deshalb nicht mehr kilometerweit nach
  vorne springen lassen.
- Kleine GPS-Rücksprünge verringern den bestätigten Fortschritt nicht. Veraltete
  Zeitstempel bleiben ohne Wirkung; erst eine echte Messlücke über 30 Sekunden
  erlaubt bewusst eine globale Wiederaufnahme auf der Route.
- Der Referenztest enthält nun eine Route, die an denselben Kartenpunkt
  zurückkehrt, weist den falschen globalen Treffer nach und prüft anschließend
  die vollständige monotone Fahrt bis zum Ziel sowie Wiederaufnahme nach einer
  GPS-Lücke. Eine reale Kreuzungs-/Schleifenfahrt auf dem iPhone bleibt offen.
- Öffentlicher signierter Referenzstand: Version 2.21.0, Build 131 aus
  [CI-Lauf 131](https://github.com/p1337/meshtastic-backend/actions/runs/42479787841),
  4.536.521 Byte, SHA-256
  `65de8084214506e43dc25c5f734760fedacf109568a3b69d35cafec01cecbdab`.

## 2.20.0

### Zwischenziele verwalten

- Aktive Zwischenziele lassen sich unter **Einstellungen > Strecken & Dateien
  > Zwischenziele verwalten** einzeln nach oben oder unten verschieben.
- Ein Zwischenziel kann nach ausdrücklicher Bestätigung entfernt werden; die
  übrigen Zwischenziele und das Endziel bleiben dabei erhalten.
- Nach jeder Änderung berechnet Apple Fahrrad alle Abschnitte ab der aktuellen
  GPS-Position neu. Route und passend nummerierte Marker werden erst nach
  erfolgreicher Berechnung zusammen gespeichert; bei einem Fehler bleibt die
  bisherige Route aktiv.
- Referenztests prüfen Sortieren, einzelnes Entfernen, ungültige Indizes,
  Markeridentität und den Erhalt unabhängiger Wegpunkte sowie des Zielmarkers.
  Eine echte Mehrpunkt-Fahrabnahme auf dem iPhone bleibt offen.
- Öffentlicher signierter Referenzstand: Version 2.20.0, Build 129 aus
  [CI-Lauf 129](https://github.com/p1337/meshtastic-backend/actions/runs/42475284341),
  4.525.693 Byte, SHA-256
  `78fedc59a4c8f94ff0ca421064819ec05a48af0b7b1357c54ba5a74b66929dd7`.

## 2.19.0

### Mehrere Zwischenziele ohne Verlust

- Ein zweites oder weiteres Zwischenziel ersetzt den ersten Punkt nicht mehr.
  Die App berechnet die Route ab der aktuellen Position über alle bisherigen
  Zwischenziele in Einfügereihenfolge, anschließend über den neuen Punkt und
  schließlich zum bisherigen Ziel.
- Bis zu zwölf Zwischenziele werden zusammen mit der aktiven Route atomar
  gespeichert und nach einem Neustart wiederhergestellt. Alte aktive Routen
  ohne das neue Feld übernehmen beim ersten Ergänzen ihre vorhandenen Marker.
- Referenztests prüfen Reihenfolge, Obergrenze, Persistenz und das Lesen des
  bisherigen Routenformats. Sortieren und einzelnes Entfernen folgen später.

## 2.18.1

### Ruhige Routenabweichungswarnung

- Ein einzelner ungenauer GPS-Punkt löst keine rote Warnung mehr aus. Die
  Position muss mindestens zehn Sekunden und über mehrere monotone Messungen
  hinweg mindestens 60 Meter von der aktiven Route entfernt bleiben.
- Eine aktive Warnung verschwindet erst wieder innerhalb von 40 Metern. Diese
  Hysterese verhindert Flackern am Grenzwert; GPS-Lücken über 30 Sekunden und
  zeitlich rückwärts eintreffende Messungen können die Warnung nicht auslösen.
- Das Übernehmen oder Beenden einer Route setzt den Warnzustand sofort zurück.
  Haptik, Sprache und automatische Neuberechnung bleiben bewusst noch offen.

## 2.18.0

### Gespeicherte Wegpunkte

- Unter **Einstellungen > Strecken & Dateien > Wegpunkte verwalten** zeigt die
  App alle unabhängigen Wegpunkte mit Name und Koordinaten.
- Ein Wegpunkt lässt sich umbenennen oder nach ausdrücklicher Bestätigung
  dauerhaft löschen. Die Änderung wird atomar gespeichert; Ziel,
  Zwischenziele und aktive Route bleiben dabei unverändert.
- Leere Namen, Namen über 80 Zeichen und versehentliche Änderungen an
  routengebundenen Markern werden geschlossen abgelehnt.

## 2.17.0

### Karte, Navigation und Transparenz

- „Navigation beenden“ fragt jetzt ausdrücklich nach. Nach Bestätigung werden
  Ziel- und Zwischenzielmarker entfernt, unabhängige Wegpunkte bleiben auf der
  Karte und im lokalen Speicher erhalten.
- Die Karte bleibt bis hinter die iOS-Statusleiste bildschirmfüllend. Der
  vollbreite graue Balken wurde entfernt; nur unter der Uhr bleibt ein kleiner
  dunkler Materialschleier für Lesbarkeit.
- Der vorgeschriebene OSM-/CyclOSM-Quellenhinweis sitzt platzsparend ganz unten
  rechts und bleibt von den darüberliegenden Kartenknöpfen getrennt.
- Ein ausführliches Changelog ist direkt in Einstellungen erreichbar und zeigt
  die tatsächliche App-Version sowie den Build.
- Der reine Kamera-Sync-Kern berechnet Offset und Drift aus mindestens zwei
  Videoankern, behandelt einzelne Zeit-Ausreißer und markiert unplausible
  Ergebnisse zur manuellen Prüfung. Videoimport und Vision-Erkennung bleiben
  offen.

## 2.16.0

### Karte und Navigation

- Ein langer Druck auf Apple-, OSM- oder CyclOSM-Karte öffnet die Auswahl
  **Als Ziel**, **Als Zwischenziel** oder **Als Wegpunkt speichern**.
- Ziele öffnen direkt den vorhandenen Apple-Fahrradroutenvergleich.
- Ein Zwischenziel wird bei aktiver Route zwischen aktuelle Position und
  bisheriges Ziel eingesetzt; Distanz, Zeit, Geometrie und Manöver werden neu
  zusammengesetzt.
- Kartenpunkte werden lokal, validiert, begrenzt und atomar gespeichert.
- Der Fahrer bleibt im Follow-Modus im unteren Kartenbereich mit geschütztem
  Abstand zu Minus, Zentrieren, Plus und dem Manöverbanner.

### Aufzeichnung und Fahrräder

- Automatische lokale Tagesfahrt mit manueller Pause/Fortsetzung,
  Auto-Pause, Stoppen/Speichern und bestätigtem Zurücksetzen.
- Atomare Wiederherstellung einer laufenden Fahrt und getrennte Gesamt-,
  Fahr- und Pausenzeit.
- Lokale Fahrtenhistorie mit GPX-Linie, Kennzahlen und bestätigtem Löschen.
- Mehrere Fahrradprofile mit Name, 28 Fahrradtypen, eigenständigen
  Silhouetten und einstellbarem Abroll-Durchmesser für CSC-Sensoren.

### Cockpit, Sensoren und Trainer

- Konfigurierbare Cockpits mit 1, 2, 4, 6 oder 8 antippbaren Datenfeldern und
  drei Schriftgrößen.
- BLE-Livewerte für Herzfrequenz, Geschwindigkeit/Kadenz, Leistung,
  Pedalbalance, FTMS, Temperatur, Akku und Geräteinformationen.
- FTMS-Steuerpfad für Widerstand, Ziel-Leistung, Steigung,
  Indoor-Bike-Simulation sowie Start/Pause/Stopp mit Sicherheitsgrenzen.
- Zwift-Click-V2-Protokollkern und begrenzter SensorHub-Transport mit
  Zuordnung, Batterie-/Geräteinformationen und Gangwunschmodell.

### Kamera-Synchronisierung

- Strikt validiertes QR-Nutzdatenformat für Start, Checkpoint und Ende mit
  Fahrt-ID, UTC, monotoner Fahrtzeit, optionalem GPS und SHA-256-Prüfsumme.
- Vollbild-QR mit drei Sekunden Vorlauf und mindestens fünf Sekunden stabiler
  Belichtung; Helligkeit und Display-Sperre werden anschließend restauriert.
- Videoimport, Vision-Erkennung, Driftkorrektur und verknüpfte Wiedergabe waren
  in diesem Stand noch nicht fertig.

## 2.15.0

- Click-V2 wurde in den vorhandenen einzelnen SensorHub integriert; es gibt
  keinen konkurrierenden zweiten Bluetooth-Manager.
- Standardisierte BLE-Sensoren können gleichzeitig verbunden und im Cockpit
  mit ihrer tatsächlichen Quelle angezeigt werden.
- Öffentliche signierte Referenz: Build 120.

## 2.14.0

- Defensiver Click-V2-Decoder, Sitzungsautomat, Tastenbelegung,
  Reconnect-Grenzen und virtuelles Gangwunschmodell.
- Apple-Routenplanung, Manöver, Routenfortschritt, Restwerte und persistente
  aktive Navigation ausgebaut.
- Öffentliche signierte Referenz: Build 117.

## 2.13.2

- Signierte OTA-Pipeline auf Basis der vorhandenen LoRaLab-Zertifikate und des
  bestehenden Ad-Hoc-Profils stabilisiert.
- Simulator-Screenshot, Geräte-Compile, Archiv, Signaturprüfung, IPA,
  Manifest und GitHub Pages werden in einem geschlossenen Releasepfad geprüft.
- Öffentliche signierte Referenz: Build 113.

## Noch offen – ehrlich abgegrenzt

- Apple Watch, HealthKit-Workout und Apple-Fitness-Ringe benötigen ein
  Provisioning-Profil mit den passenden HealthKit-Berechtigungen und reale
  Watch-/iPhone-Abnahme.
- D100 und Zwift Click benötigen weiterhin vollständige Tests mit der echten
  Hardware.
- DJI-Videoimport, Vision-QR-Erkennung, FIT-Export und synchronisierte
  Wiedergabe sind noch nicht vollständig umgesetzt oder real geprüft.
- Offline-Vektorkarten, Valhalla-Routingprofile, Gruppenfahrt-Liveposition,
  Trainingspläne und Geistfahrt bleiben im Arbeitsplan offen.

Ein erfolgreicher Build ist kein Nachweis für eine echte Fahrt oder
Hardwarefunktion. Der aktuelle verifizierte OTA-Stand wird im Webstore und in
`release.json` ausgewiesen.
