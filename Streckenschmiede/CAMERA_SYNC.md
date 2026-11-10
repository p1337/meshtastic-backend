# DJI Osmo Action 5 Pro – Video-/GPS-Synchronisierung

Stand: 10. November 2026. Verbindliche Kamera für die erste Integration ist die **DJI Osmo Action 5 Pro**.

## Entscheidung

Streckenschmiede zeichnet GPS, Sensoren und Fahrtzeit unabhängig von der Kamera auf. Die Action 5 Pro darf parallel eigenständig filmen. Nach der Fahrt werden Videodateien eingelesen und mit der Fahrt verbunden.

Die Synchronisierung verwendet mehrere Ebenen, damit sie ohne proprietäre DJI-Schnittstelle zuverlässig bleibt:

1. **Optischer Streckenschmiede-Sync:** Die Kamera filmt zu Beginn und am Ende einen QR-Code auf dem iPhone. Ein Anker bestimmt den Zeitversatz; zwei oder mehr Anker erlauben zusätzlich eine lineare Driftkorrektur.
2. **DJI-Timecode/Dateimetadaten:** Beim Import werden Timecode-Track, Aufnahmezeit, Dauer und Bildrate gelesen, soweit die Datei diese Daten enthält.
3. **FIT für DJI Mimo:** Streckenschmiede exportiert die Fahrt als FIT-Datei, die DJI Mimo als Sportdatenquelle verwenden kann.
4. **DJI GPS Bluetooth Remote Controller:** Optionaler offizieller Weg für Kamera-Start/Stop und eigene GNSS-Daten. Die Streckenschmiede-Spur bleibt trotzdem die primäre Fahrtquelle.

Eine direkte BLE-/WLAN-Steuerung der Kamera aus Streckenschmiede ist kein P0-Versprechen. In den geprüften offiziellen DJI-Entwicklerunterlagen wurde kein öffentlich dokumentierter Action-5-Pro-SDK-Pfad gefunden. Vor proprietären Kommandos sind eine belastbare Protokollquelle, Lizenzprüfung und echte Hardwaretests erforderlich.

## Offizielle Fähigkeiten und Grenzen

- Die Action 5 Pro besitzt Timecode. Er kann zurückgesetzt, mit der Systemzeit oder über USB-C mit einem externen Timecode-Generator synchronisiert werden.
- DJI nennt unter anderem Tentacle Sync und DJI Mic 3 als Timecode-Quellen.
- Timecode steht bei Video über 60 fps nicht zur Verfügung.
- Im Pre-Rec-Modus unterstützt die Action 5 Pro keinen Timecode.
- Wird die Kamera mit DJI Mimo verbunden, synchronisiert Mimo Datum und Uhrzeit des Telefons; die Aufnahmezeit ist anschließend als Videometadatum verfügbar.
- Der DJI Osmo Action GPS Bluetooth Remote Controller steuert Aufnahme Start/Stop sowie Wake/Sleep und erfasst Multi-GNSS-Daten für DJI Mimo.
- DJI Mimo kann laut DJI Sportdaten aus Apple Health, Garmin Connect und FIT-Dateien importieren.

Diese Angaben müssen mit der tatsächlich verwendeten Firmware und Beispielclips erneut geprüft werden. Vor allem wird nicht angenommen, dass jede MP4-Datei der Kamera einen für AVFoundation lesbaren Timecode-Track enthält, bevor eine reale Datei dies bestätigt.

## Optisches Sync-Protokoll v1

Der Code wird mindestens vier Sekunden groß und kontrastreich im Vollbild gezeigt. Zusätzlich erscheinen UTC-Zeit, Fahrtzeit und eine kurze Fahrtkennung als lesbarer Text. Ein kurzer visueller Countdown hilft beim Ausrichten der Kamera.

Die implementierte Aufnahmeansicht verwendet drei Sekunden Vorlauf und danach
fünf vollständige Sekunden garantierte QR-Belichtung. Sie bleibt anschließend
offen, damit ein verspäteter Kamerastart den Anker nicht verliert. Systemleisten
werden ausgeblendet und das automatische Sperren wird nur für diese Ansicht
verhindert. Die optionale Maximalhelligkeit speichert den vorherigen Wert;
Helligkeit und Idle-Timer werden beim Schließen oder bei inaktiver App sofort
wiederhergestellt. UTC und monotone Fahrtzeit werden unmittelbar vor dem
ersten sichtbaren QR-Frame erzeugt, nicht schon beim Öffnen des Countdowns.
„Noch einmal filmen“ erzeugt nach erneutem Vorlauf eine neue Sequenz mit einem
neuen Zeitanker, damit niemals ein alter Code zu einer späteren Videoposition
zugeordnet wird.

Logischer Inhalt:

```text
version: 1
rideID: UUID der Fahrt
event: start | checkpoint | end
sequence: fortlaufende Nummer
utc: ISO-8601 mit Millisekunden
rideElapsedMs: monotone Fahrtzeit seit Sitzungsstart
latitudeE7/longitudeE7: optional
horizontalAccuracyCm: optional
payloadChecksum: gekürztes SHA-256 der kanonischen Nutzdaten
```

Der QR-Code verwendet hohe Fehlerkorrektur. Die präzise Position ist standardmäßig nicht erforderlich: `rideID`, UTC und Fahrtzeit verknüpfen das Video mit der lokal gespeicherten GPS-Spur. Eine Einstellung kann die aktuelle Position zusätzlich einbetten, wenn der Nutzer einen auch außerhalb der App interpretierbaren Anker möchte. In exportierten oder veröffentlichten Videos kann ein lesbarer QR-Code Standort und Zeit verraten; darauf weist die Oberfläche hin.

Die kanonische Prüfsummenfolge ist UTF-8 über die obigen neun Felder ohne
`payloadChecksum`, in genau dieser Reihenfolge und mit `|` getrennt. Fehlende
optionale Standortfelder sind leere Felder. Die Prüfsumme besteht aus den
ersten acht Byte des SHA-256-Digests als 16 kleingeschriebene Hex-Zeichen.
Version 1 verlangt eine kanonische kleingeschriebene UUID, UTC mit
Millisekunden, nichtnegative Sequenz/Fahrtzeit und entweder beide E7-
Koordinaten oder keine. Genauigkeit darf nur zusammen mit Koordinaten stehen.
Der feste CI-Testvektor und Manipulationstests verhindern unbemerkte
Formatänderungen; die spätere Vision-Pipeline muss denselben Decoder verwenden.

## Zuordnungsalgorithmus

1. Video aus Fotos, Dateien oder per OTG auswählen, ohne das Original ungefragt zu duplizieren.
2. Mit AVFoundation Dauer, Bildrate, Erstellungs-/Aufnahmedatum, Metadaten und vorhandene Timecode-Tracks lesen.
3. Mit Apple Vision QR-Codes in den ersten und letzten Abschnitten sowie optional in regelmäßigen Stichproben suchen.
4. Für jeden gültigen Code die Videopräsentationszeit `videoPTS` und die Fahrtzeit/UTC aus dem Payload erfassen.
5. Bei einem Anker nur den Offset bestimmen. Bei mindestens zwei Ankern eine robuste lineare Abbildung `rideTime = a × videoPTS + b` berechnen. `a` korrigiert die Kameradrift, `b` den Startversatz.
6. Ausreißer, falsche Fahrt-IDs und nicht monotone Anker ablehnen. Drift in ppm anzeigen und bei unplausiblen Werten eine manuelle Prüfung verlangen.
7. Position und Fahrwerte für einen Videoframe zeitlich aus der Fahrt interpolieren. Große GPS-Lücken werden nicht überspielt, sondern sichtbar markiert.
8. Die Verbindung als `RideVideoLink` speichern: Fahrt-ID, Medienreferenz, Offset, Drift, Anker, Qualitätsstufe und verwendete Metadaten. Das Video bleibt unverändert.

Qualitätsstufen:

- **Exakt:** mindestens zwei gültige optische/Timecode-Anker und plausible Drift.
- **Gut:** ein optischer Anker plus verlässliche Timecode-/Aufnahmezeit.
- **Einfach:** ein optischer Anker; Offset ohne Driftkorrektur.
- **Geschätzt:** nur Dateidatum/Dateiname; muss der Nutzer bestätigen.

## Bedienablauf

1. Fahrt in Streckenschmiede starten.
2. Aufnahme auf der Action 5 Pro oder dem offiziellen GPS-Remote starten.
3. In Streckenschmiede „Kamera synchronisieren“ öffnen und den Startcode 4–5 Sekunden filmen.
4. Optional während einer langen Fahrt einen Checkpoint filmen.
5. Vor oder nach dem Stoppen der Kamera den Endcode filmen.
6. Nach der Fahrt Video importieren. Streckenschmiede erkennt Codes, zeigt die Sync-Qualität und verbindet den Clip mit Karte und Messwerten.
7. Optional FIT exportieren und in DJI Mimo für das offizielle Sports Dashboard verwenden.

## Umzusetzende Einheiten

1. ✅ `CameraSyncPayload` mit kanonischer Kodierung, Prüfsumme, strikter
   Validierung, Datenschutzfällen und festem Referenzvektor.
2. 🟡 Vollbild-QR-Generator mit Start/Checkpoint/Ende, getestetem Countdown,
   fünf Sekunden Mindestbelichtung, Helligkeitsoption und Datenschutzschalter;
   Simulator-/Vision-Test sowie reale Action-5-Pro-Aufnahme stehen aus.
3. 🟡 Standardkonformer Cycling-FIT-Export mit Fahrtzeit, Position, Distanz,
   Höhe, Geschwindigkeit, Puls, Kadenz, Leistung und Temperatur, soweit
   vorhanden. Struktur, CRC, Segment-Runden und Sensorwerte werden intern und
   durch Garmins offiziellen FIT JavaScript Decoder geprüft; echter Import in
   DJI Mimo mit dem Action-5-Pro-Workflow steht aus.
4. 🟡 Videoauswahl und AVFoundation-Metadaten-/Timecode-Inspektion lesen die
   gewählte Datei über ihren Security-Scoped-Zugriff, ohne das Original zu
   kopieren oder zu verändern. Dauer, orientierte Auflösung, nominelle
   Bildrate, Codec, Dateigröße, Aufnahmedatum und vorhandene Timecode-Tracks
   werden validiert und angezeigt. Mehr als 60 fps sowie fehlender Timecode
   verlangen sichtbar den QR-Pfad. Reale Action-5-Pro-Clips, Fotos-Auswahl und
   persistente Medienreferenzen stehen noch aus.
   CI-Lauf 160 bestand die Policytests, App-Compiles, Simulatorstart,
   Apple-Signierung, IPA-Export und OTA-/Pages-Deployment. Der öffentliche
   Wiederabruf bestätigte Version 2.41.0, Build 160, 4.947.942 Byte und SHA-256
   `7b79a941b39c082d0c8350cc08c98589eda783b4e79402f6900fdf9941b0f6b3`.
5. 🟡 Vision-QR-Erkennung prüft höchstens 240 zeitlich begrenzte Frames. Die
   ersten und letzten 15 Sekunden werden im Halbsekundentakt, der Mittelteil
   mit einem an die Videolänge angepassten Stichprobenabstand geprüft. Nur
   Nutzdaten, die denselben strikten `CameraSyncPayload`-Validator bestehen,
   werden zu Ankern. Wiederholte Sichtungen desselben Codes behalten den
   frühesten Präsentationszeitpunkt; mehrere Fahrt-IDs werden getrennt und
   verhindern eine stillschweigende Verknüpfung. Zwei oder mehr plausible
   Anker werden direkt dem robusten Offset-/Drift-Fit übergeben. Scanplan,
   Obergrenze, Deduplizierung und Fit sind referenzgetestet; echte
   Action-5-Pro-Clips und schwierige Licht-/Winkelbedingungen fehlen.
   CI-Lauf 161 bestand diese Tests, sämtliche übrigen Referenztests,
   Simulatorstart, Geräte-Compile, Apple-Signierung, IPA-Export und Pages. Der
   öffentliche Wiederabruf bestätigte Version 2.42.0, Build 161, 4.989.429 Byte
   und SHA-256
   `dab156d1fc8b2785af5e4678d9da15c80c6b3ff622d5fe16355f0f58482046d6`.
6. 🟡 `CameraSyncAlignment` passt mindestens zwei monotone Anker robust auf
   `rideTime = a × videoPTS + b`, meldet Offset, Drift in ppm, RMS und
   Ausreißer, lehnt gemischte/fehlgeordnete Anker geschlossen ab und markiert
   unplausible Drift oder Restfehler für manuelle Prüfung. Der Player bietet
   zusätzlich eine auf ±30 Sekunden begrenzte Vorschau in 0,1-Sekunden-
   Schritten; erst ausdrückliches Speichern übernimmt diese getrennte
   Korrektur atomar und Zurücksetzen erhält das ursprüngliche Alignment. Die
   begrenzte AVFoundation/Vision-Suche liefert ihre validierten Anker an
   diesen Rechenkern; optische Action-5-Pro-Abnahme fehlt.
7. 🟡 `RideVideoLink` persistiert nach ausdrücklicher Bestätigung genau eine
   lokale Fahrt-ID, widerrufbare Dateien-/iCloud-Leseberechtigung,
   Medienmetadaten, höchstens 128 Anker, Offset, Drift, RMS und Qualitätsstufe
   versioniert und atomar. Mehrere Fahrt-IDs, unbekannte lokale Fahrten und
   unplausible Anker werden geschlossen abgelehnt. Fahrtdetails zeigen und
   lösen den Link, ohne das Original zu löschen. Reale Action-5-Pro-/iCloud-
   Dateien und wiederhergestellte Berechtigungen auf dem iPhone fehlen.
   CI-Lauf 162 bestand den Speichertest, sämtliche übrigen Referenztests,
   Simulatorstart, Geräte-Compile, Apple-Signierung, IPA-Export und Pages. Der
   öffentliche Wiederabruf bestätigte Version 2.43.0, Build 162, 5.030.413 Byte
   und SHA-256
   `1cc1c79511336317ef1d686b440c40047e696fcf111d05ea2f9f5c10ad3408c3`.
8. 🟡 Verknüpfte Wiedergabe stellt die gespeicherte Security-Scoped-Dateien-/
   iCloud-Freigabe wieder her und führt Kartenpunkt, Tempo, Höhe, Puls,
   Trittfrequenz, Leistung und Temperatur anhand von
   `rideTime = a × videoPTS + b` mit. Zwischen zeitgestempelten GPX-Punkten
   wird nur bis 15 Sekunden Abstand interpoliert; größere GPS-Lücken und
   Videozeit vor/nach der Fahrt bleiben sichtbar ohne erfundene Telemetrie.
   Offset-/Drift-, Interpolations-, Sensor-, Rand- und Lückenfälle sind rein
   referenzgetestet. Der gespeicherte Link erhält zusätzlich eine
   abwärtskompatible optionale manuelle Offsetkorrektur; Grenzwerte,
   wirksamer Offset und Store-Roundtrip sind geprüft. Echte
   Action-5-Pro-/iCloud-Wiedergabe,
   Berechtigungswiederherstellung und optische Synchronität auf dem iPhone
   fehlen. CI-Lauf 163 bestand Referenztests, Simulator, Geräte-Compile,
   Apple-Signierung, IPA-Export und Pages. Der öffentliche Wiederabruf
   bestätigte Version 2.44.0, Build 163, 5.065.857 Byte und SHA-256
   `4c31793b250c12a605a3c2d21640b98db2809fd697eb19ddf1427729fa0c08d2`.
   CI-Lauf 166 bestand zusätzlich Grenzwerte, wirksamen Offset und
   Store-Roundtrip der manuellen Korrektur sowie Simulator, Geräte-Compile,
   Apple-Signierung, IPA-Export und Pages. Der öffentliche Wiederabruf
   bestätigte Version 2.46.0, Build 166, 5.082.863 Byte und SHA-256
   `c075febb2012a74bd84d6b2a1760c1ae873d0057820a8ff69a988510ddc076b1`.
9. Optionaler gerenderter Daten-Overlay-Export; Originalvideo bleibt unverändert.
10. Direkte Kamerasteuerung nur nach dokumentierter, rechtlich nutzbarer Schnittstelle und Hardwareabnahme.

## Abnahmefälle

- 25, 30, 50 und 60 fps; 29,97 fps mit längerer Aufnahme.
- Über 60 fps und Pre-Rec ohne Timecode: QR-Fallback muss funktionieren.
- Starkes Sonnenlicht, Nacht, Bewegungsunschärfe, schräger Blickwinkel und verschmutztes Kameraglas.
- Ein fehlender Endcode, mehrere Checkpoints, mehrere Clips und automatische Dateisegmentierung.
- Wechsel von Zeitzone/Systemzeit während einer Fahrt darf monotone Fahrtzeit nicht beschädigen.
- GPS-Lücke, ungenaue Position und Video ohne Metadaten.
- Datenschutzmodus ohne Koordinaten im QR-Code.
- Reale Action-5-Pro-Dateien mit der beim Nutzer installierten Firmware.

## Primärquellen

- DJI Action 5 Pro Handbuch: <https://dl.djicdn.com/downloads/DJI_Osmo_Action_5_Pro/UM/20250523/DJI_Osmo_Action_5_Pro_User_Manual_v1.0_en.pdf>
- DJI Timecode-Hilfe: <https://repair.dji.com/help/content?customId=en-us03400007306&documentType=artical&lang=en&paperDocType=paper&re=US&spaceId=34>
- DJI Action 5 Pro Support/GPS Remote: <https://www.dji.com/support/product/osmo-action-5-pro>
- DJI Action 5 Pro Guide einschließlich Mimo-Sportdatenimport: <https://repair.dji.com/help/content?customId=en-us03400011286&documentType=artical&lang=en&paperDocType=paper&re=US&spaceId=34>
- Garmin FIT Protocol: <https://developer.garmin.com/fit/protocol/>
- Garmin FIT Activity Encoding: <https://developer.garmin.com/fit/cookbook/encoding-activity-files/>
- Apple AVFoundation-Metadaten: <https://developer.apple.com/documentation/avfoundation/retrieving-media-metadata>
- Apple AVFoundation-Timecode: <https://developer.apple.com/library/archive/technotes/tn2310/_index.html>
- Apple Vision Barcode-Erkennung: <https://developer.apple.com/documentation/vision/vndetectbarcodesrequest>

