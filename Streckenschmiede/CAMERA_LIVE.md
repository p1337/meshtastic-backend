# BikeXercise – Actioncam / Livebild

## Erste Implementierung

- Ein konfigurierbares Outdoor-Kamera-Datenfeld. Antippen: große Vorschau, Einrichtung, Aufnahme; langes Drücken: Feld ändern. Ein gemeinsamer Kamera-Controller bleibt bei Blatt-/Ansichtswechsel erhalten.
- Lokaler RTMP-Empfang auf TCP 1935 (nur nach Anforderung), ein Publisher, zufälliger Sitzungsschlüssel, begrenzte Chunk-/Nachrichtengröße, Handshake- und Idle-Timeout. Nur eigenes vertrauenswürdiges WLAN verwenden. Keine WAN-Freigabe. H.264/AVC in FLV, maximal 1920 × 1080 bzw. Hochformat, Vorschau über AVSampleBufferDisplayLayer, aktuell kein Audioempfang.
- DJI öffentliches R SDK via CoreBluetooth (FFF0/FFF4/FFF5), Auswahl des Geräts und bestätigte Kopplung. Status-Push, explizite Aufnahmeanforderung und bestätigter Kamerastatus. Keine Annahme eines erfolgreichen Aufnahmebefehls allein durch BLE-Verbindung. Nicht in Foto-/Livestream-Modi schalten oder einen Stream versehentlich stoppen.
- Sender zunächst über Mimo aufsetzen: gemeinsames WLAN/Hotspot, RTMP-Adresse aus BikeXercise, 1080p bei 3 oder 6 Mbit/s. Für die Ersteinrichtung möglichst ein zweites Gerät verwenden; iOS kann BikeXercise beim App-Wechsel suspendieren. Das iPhone scannt nicht frei nach WLAN-SSIDs. Direkte automatische DJI-AP-/Datalink-Verbindung ist eine spätere Erweiterung, nicht vorhanden.
- H.264-Passthrough-MP4 lokal unter Documents/BikeXercise-Videos/<rideID>. Aufnahme startet mit IDR-Schlüsselbild. Kein Hochskalieren und keine Codec-/Bitratenänderung am Sender; empfohlene Bitrate in UI ist Einstellhilfe. Optional zusätzliche Kopie in gewählten Dateien-Ordner. Fahrt-ID, UTC-Empfangszeit, Offset und Auflösung werden als JSON daneben gespeichert und nach Abschluss eine einfache vorhandene RideVideoLink-Verknüpfung erzeugt. Empfangszeit enthält Netzwerkverzögerung; nicht framegenau kalibriert. Vorhandenes QR-Sync-Verfahren für Originaldateien auf der Kamera bleibt bestehen. Kamera-Start/Stop-Status wird separat als Zeitanker protokolliert.
- iPhone-Aufnahme braucht aktive Fahrt und sichtbare App; Bildschirm bleibt während lokaler Aufnahme wach. Bei App-Hintergrund oder Verbindungsverlust wird die MP4-Datei abgeschlossen, GPS und BLE-Aufzeichnung bleiben getrennt. Rückblick ist keine verkehrssichere Echtzeitgarantie.
- Speichervolumen ohne Ton ungefähr 1,35 GB/h (3 Mbit/s) bzw. 2,70 GB/h (6 Mbit/s).
- Vor Freigabe mit Kamera prüfen: Firmware/Pairing, lokales Hotspot-Routing ohne Internet, 1080p H.264, Start/Stopp an Kamera, simultanes Speichern in Kameramodus, Latenz und Bildausfall, ein- und mehrstündige lokale Aufnahmen, QR-Abgleich, GPX und Sensoren. Kein Gerätetest behauptet.

## Technische Quellen

- DJI öffentliches Osmo GPS Controller Demo: https://github.com/dji-sdk/Osmo-GPS-Controller-Demo
- DJI Frame- und Command-Dokumentation: https://github.com/dji-sdk/Osmo-GPS-Controller-Demo/blob/main/docs/protocol.md und https://github.com/dji-sdk/Osmo-GPS-Controller-Demo/blob/main/docs/protocol_data_segment.md
- DJI Mimo Livestream-Anleitung: https://support.dji.com/help/content?customId=01700006728&lang=de&paperDocType=ARTICLE&re=DE&spaceId=17
- Experimenteller direkter DJI-Datalink-Vergleich (Windows): https://github.com/RB14/dji-vcam (nicht in dieser Version eingebunden).
