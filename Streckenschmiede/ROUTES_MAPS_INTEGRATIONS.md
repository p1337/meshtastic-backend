# Routen-, Karten- und Standortintegrationen

Stand: 10. November 2026. Dieses Dokument hält Anbietergrenzen fest, damit keine kostenpflichtige oder private Schnittstelle versehentlich als fertige Funktion dargestellt wird.

## GPX aus WhatsApp, Dateien und anderen Apps

Streckenschmiede registriert `com.topografix.gpx` als importierten Dokumenttyp und sich als GPX-Viewer/Ersteller. Eingehende Dokument-URLs werden sofort über denselben begrenzten Parser verarbeitet wie der interne Dateiauswahldialog.

- iOS zeigt Streckenschmiede dadurch in „Öffnen mit“ beziehungsweise im Teilen-Menü für GPX an.
- iOS besitzt für GPX keine vom Nutzer festlegbare systemweite Standard-App-Kategorie wie Browser oder E-Mail. `LSHandlerRank` verbessert die Zuordnung, erzwingt aber keine Auswahl gegen den Willen des Nutzers.
- Sicherheitsbereich: reguläre Datei, maximal 50 MB und 250.000 gültige
  Punkte; externe Entitäten bleiben aus. Ungültige Koordinaten werden nicht in
  die Navigation übernommen, Dateien ohne gültigen Track oder gültige Route
  werden abgelehnt.
- `GPXCodec` verarbeitet GPX 1.0/1.1 einschließlich Namespace-Präfixen,
  getrennten Tracksegmenten, Routen, Wegpunkten, Namen, Zeit, Höhe und den
  bekannten Feldern Herzfrequenz, Kadenz, Temperatur, Leistung und
  Geschwindigkeit. Der Dokumentkern behält diese Werte; die erste Navigation
  folgt bevorzugt allen Tracksegmenten und sonst der Route. Unbekannte
  Extensions werden noch nicht verlustfrei durch einen App-Roundtrip getragen.
- Derselbe Kern erzeugt den atomaren GPX-1.1-Tagesexport. Er schreibt pro
  Fahrpunkt UTC-Zeit, nur bei gültiger vertikaler Messung die Höhe und bei
  vorhandener GPS-Messung die Geschwindigkeit. Import-/Export-Referenztests
  umfassen beide Versionen, Namespace-Präfixe, mehrere Segmente,
  XML-Escaping und geschlossene Fehlerfälle; realer WhatsApp-/Komoot-/Dateien-
  Austausch und Gegenprüfung in unabhängigen Werkzeugen bleiben offen.

Apple beschreibt die Zuordnung über `CFBundleDocumentTypes`/UTI und den SwiftUI-Empfang über `onOpenURL`.

## Komoot

Die sinnvolle erste Integration ist **GPX-Dateiaustausch ohne Komoot-Kontozugriff**:

1. Route in Komoot als GPX exportieren beziehungsweise teilen.
2. Im iOS-Teilen-Menü Streckenschmiede wählen.
3. Streckenschmiede zeigt und navigiert die Geometrie lokal.
4. Umgekehrt kann eine Streckenschmiede-GPX über das iOS-Teilen-Menü an Komoot übergeben werden.

Komoot dokumentiert GPX-Export sowie GPX/FIT/TCX-Import. Der GPX-Export enthält nur die Geometrie, nicht Komoot-Karten, Sprachanweisungen oder geplante Zwischenpunkte. Für den Export muss die Region am Routenstart im Komoot-Konto freigeschaltet sein.

Kostenentscheidung:

- Für Streckenschmiede fallen beim lokalen GPX-Austausch keine Komoot-API-Kosten an.
- Beim Nutzer kann Komoot eine freigeschaltete Region verlangen. Komoot nennt derzeit eine kostenlose erste Region, danach je nach Markt Einzelregion/Regionspaket oder ein einmalig gekauftes Weltpaket; Premium ist ein separates Abo.
- In den geprüften offiziellen Unterlagen wurde keine öffentliche Self-Service-API gefunden, über die eine beliebige Drittanbieter-App das Komoot-Konto und dessen Routen vollständig synchronisieren darf. Eine echte Kontoverknüpfung wird deshalb erst nach einer schriftlich geklärten Partner-API, Bedingungen und Preisen geplant.

## Apple-, OSM- und Offline-Karten

- Apple MapKit bleibt Standard und liefert Standard, Satellit und Hybrid ohne eigenen Kachelvertrag.
- Eine Fahrradkarte auf OSM-Basis wird über einen austauschbaren Kartenprovider eingebunden. Kartenrenderer und Routingprovider bleiben getrennt.
- Zielrenderer für Offline-Vektorkarten ist MapLibre Native (BSD-2-Clause) mit PMTiles/MBTiles oder einem Provider, der Offline-/Prefetch ausdrücklich erlaubt.
- `tile.openstreetmap.org` wird nie für Gebietsdownloads verwendet. Die offizielle Richtlinie verbietet Offline-Prefetch/Bulkdownload.
- „OpenBikeMap“ ist kein ausreichend eindeutiger technischer Providername. Vor der Einbindung werden Style-URL, Tile-Lizenz, Attribution, Offline-Recht, Kostenlimit und Verfügbarkeit festgehalten. OpenCycleMap/Thunderforest, OpenFreeMap, eigene OSM-Vektorkacheln und andere Anbieter sind unterschiedliche Produkte.
- Erste Online-Stufe: Die Standardebene wird ausschließlich unter
  **Einstellungen > Karte & Navigation** gewählt; dadurch verdeckt kein
  Ebenenknopf die Fahrtkarte. Apple Standard, Satellit und Hybrid sowie
  OpenStreetMap Carto sind verfügbar. OSM lädt nur die aktuelle
  interaktive Ansicht, sendet `Streckenschmiede/<Version>` mit Projekt-URL als
  User-Agent, respektiert HTTP-Caching und zeigt dauerhaft
  „© OpenStreetMap contributors“. Es gibt keinen OSM-Prefetch und keinen
  OSM-Offlineknopf.
- OpenCycleMap ist ein Thunderforest-Produkt, kein kostenloser OSM-Systemstil.
  Die Ebene ist im Wähler sichtbar, aber nur mit gültigem 32-stelligem
  Thunderforest-Key aktiv. Thunderforest nennt aktuell einen kostenlosen
  Hobby-Tarif mit begrenztem Monatskontingent und kostenpflichtige Folgetarife;
  Konto, Schlüssel und Kostenlimit sind vor Aktivierung zu entscheiden.
- Als sofort nutzbare offene Fahrradkarte wird CyclOSM separat angeboten. Die
  Projektbetreiber veröffentlichen Stil und Kacheladresse und erlauben die
  Wiederverwendung unter der allgemeinen OSM-Tile-Policy. Streckenschmiede
  behandelt diese Ebene daher wie OSM Carto: nur sichtbare interaktive
  Kacheln, identifizierter Client, HTTP-Cache, Attribution und kein Prefetch.
- Die ausgewählte Apple-, OSM/Valhalla- oder importierte GPX-Route wird
  einschließlich Provider-/Profilkennung, Manövern und geordneten
  Zwischenzielen unabhängig von der Kartenoptik atomar lokal gespeichert,
  nach einem App-Neustart wiederhergestellt und erst nach der Bestätigung
  „Route abbrechen“ entfernt. Dabei verschwinden Ziel- und
  Zwischenzielmarker; unabhängige Wegpunkte bleiben erhalten. Das ist noch
  keine benannte Routenbibliothek.

## Erste Apple-Fahrradplanung

- Zielsuche verwendet `MKLocalSearch` mit aktueller GPS-Region als Hinweis und
  zeigt Adressen sowie POIs zur ausdrücklichen Auswahl.
- `MKDirections` berechnet mit Transporttyp `.cycling` und angeforderten
  Alternativen. Distanz und Zeit stammen aus dem jeweiligen `MKRoute`-Objekt;
  die App erfindet keine Höhen- oder Untergrunddaten.
- Apples Swift-Schreibweise `.cycling` steht erst im Xcode-26-SDK, obwohl der
  zugehörige `MKDirectionsTransportType` laut Apple ab iOS 14 verfügbar ist.
  Solange die bewährte Signierpipeline Xcode 16 nutzt, setzt die App deshalb
  denselben dokumentierten Option-Set-Wert `1 << 3` direkt. Das ist keine
  eigene Routinglogik, sondern nur eine Quellcode-Kompatibilitätsschicht.
- Die gewählte Apple-Polyline wird in das providerneutrale Kartenmodell
  übernommen und kann deshalb auf Apple-, OSM- und CyclOSM-Basiskarten liegen.
- Alle von Apple gelieferten Alternativen werden gemeinsam auf der Vorschaukarte
  gezeichnet. Große nummerierte Punkte auf den Linien und die Detailzeilen
  wählen dieselbe Route; erst „Übernehmen“ aktiviert sie für die Fahrt.
- Die Apple-Schritte werden beim Übernehmen in providerneutrale Manöver
  umgewandelt. Ein lokaler Geometriepfad berechnet daraus während der Fahrt
  nächste Anweisung, Entfernung, Reststrecke, anteilige Restzeit und
  Querabstand; GPX ohne Manöver erhält weiterhin Fortschritt und Reststrecke.
- Der Geometriepfad ist während einer Fahrt zustandsbehaftet: Normale
  GPS-Folgemessungen werden nur in einem plausiblen Korridor um den zuletzt
  bestätigten Längsfortschritt zugeordnet. Das verhindert Vorwärtssprünge auf
  spätere, räumlich nahe Linien an Kreuzungen und Schleifen. Erst eine GPS-
  Lücke über 30 Sekunden löst eine globale Wiederaufnahme aus.
- Bis zu zwölf per Karten-Langdruck ergänzte Zwischenziele werden in
  Einfügereihenfolge im aktiven providerneutralen Routenplan gespeichert. Beim
  nächsten Punkt berechnet MapKit alle Abschnitte ab der aktuellen Position
  über jedes vorhandene und das neue Zwischenziel bis zum bisherigen Endziel.
  Alte V1-Routen ohne dieses Feld werden weiterhin gelesen; vorhandene
  Zwischenzielmarker dienen beim ersten Ergänzen als geordnete Migration. In
  Einstellungen lassen sich aktive Zwischenziele einzeln nach oben/unten
  verschieben oder bestätigt entfernen. Jede Änderung berechnet alle
  Fahrradabschnitte mit dem gespeicherten Apple- oder Valhalla-Provider ab der
  aktuellen GPS-Position neu; erst danach werden
  Route und passend nummerierte Marker gespeichert. Ziel und unabhängige
  Wegpunkte bleiben unverändert.
- Dieselbe Zwischenziellogik ist direkt an die sichtbare Linie gebunden:
  Halten und Ziehen einer aktiven Apple- oder OSM/Valhalla-Fahrradroute zeigt einen temporären
  Durchgangspunkt und ergänzt ihn beim Loslassen an der gegriffenen Position
  der Routenreihenfolge als Zwischenziel.
  Vorhandene Ziel- und Zwischenzielmarker sind ebenfalls verschiebbar. Die
  Vorschau wird zunächst zurückgesetzt; nur eine erfolgreiche vollständige
  Neuberechnung und atomare Speicherung veröffentlicht die neue Geometrie.
  GPX-Linien bleiben unverändert. Wird ein anderes Ziel gewählt, werden alle
  alten Zielmarker entfernt, alle geordneten Zwischenziele und unabhängigen
  Wegpunkte bleiben erhalten und MapKit berechnet die Route zum neuen Ziel.
- Die sichtbare Abweichungswarnung verlangt mindestens zehn Sekunden mit
  mehreren monotonen GPS-Messungen außerhalb 60 Metern. Innerhalb 40 Metern
  wird sie gelöscht; diese Hysterese verhindert Flackern. Eine GPS-Lücke über
  30 Sekunden oder rückwärts eintreffende Zeitstempel können keine Warnung
  auslösen. Das ist weiterhin keine behauptete Neuberechnung. Haptik, Sprache
  und kontrolliertes Rerouting folgen getrennt.
- Apple stellt keine Feinregler für Radweganteil, Gravel, Untergrund oder
  Hügel bereit. Diese Profile folgen ausschließlich über den getrennten
  Valhalla-Provider.
- Die optionale erste „Stick to Street“-Stufe projiziert ausschließlich den
  sichtbaren Pfeil innerhalb 50 m auf eine bereits aktive Routengeometrie.
  Sie ist standardmäßig aus und verändert weder Roh-GPS noch Track oder
  Abweichungswarnung. Freies Map-Matching auf beliebige Straßen folgt nur über
  einen ausdrücklich gewählten, regelkonformen Provider.

## OSM-/Valhalla-Fahrradplanung

- OpenStreetMap, CyclOSM und OpenCycleMap sind sichtbare Kartenebenen und
  berechnen selbst keine Route. Für OSM-basiertes Routing verwendet
  Streckenschmiede den getrennten Valhalla-Provider.
- Drei Voreinstellungen steuern die offiziell dokumentierten Fahrradoptionen:
  **Radwege bevorzugt**, **Ausgewogen** und **Straße / schnell** setzen
  `use_roads`, `use_hills` und `avoid_bad_surfaces`. Der aktive Fahrradtyp
  wird auf `road`, `cross`, `mountain` oder `hybrid` abgebildet.
- Die App sendet Start, Ziel und vorhandene Zwischenziele per JSON/HTTPS,
  dekodiert die Valhalla-Polyline6 und übernimmt deutsche Manöver, Distanz und
  Zeit in dasselbe `RideRoutePlan` wie Apple. Bis zu zwei Alternativen werden
  nur bei Zweipunktanfragen angefordert, weil Valhalla Alternativen für
  Mehrpunktanfragen nicht unterstützt.
- Beim Übernehmen fragt die App nochmals nach der sichtbaren Karte. Diese Wahl
  ändert weder die bereits berechnete Route noch den gespeicherten
  Routingprovider. Zielaustausch, gezogene Route/Marker, Zwischenziele und
  kontrolliertes Rerouting behalten Valhalla-Profil und Fahrradtyp bei.
- Die Kartenwahl startet die Navigation nicht. Danach zeigt eine getrennte
  letzte Bestätigung Ziel, Distanz, erwartete Zeit, Routinganbieter und Karte.
  Erst **Navigation starten** aktiviert beziehungsweise ersetzt den Plan;
  Abbrechen verwirft nur den flüchtigen Entwurf und lässt eine vorhandene Route
  samt Zwischenzielen unverändert.
- Der voreingestellte `valhalla1.openstreetmap.de`-Endpunkt ist laut dem
  Valhalla-Projekt ein öffentlicher Testserver. Er wird in der App als
  begrenzter Dienst ohne SLA bezeichnet. Anfragen tragen `X-Client-Id` und
  User-Agent, werden gedrosselt und identische Antworten eine Stunde begrenzt
  im Speicher gecacht. Die Serveradresse ist konfigurierbar; vor öffentlichem
  Produktivbetrieb ist ein eigener oder beauftragter Dienst erforderlich.
- Reine Tests prüfen Profile, Fahrradtypen, Endpunktregeln, JSON, Polyline6,
  Alternativen, Manöver, Antwortgrenzen und Fehlerfälle. Echte iPhone-
  Navigation, regionale OSM-Qualität, Ausfallverhalten und ein vertraglich
  belastbarer Produktionsdienst bleiben offen.
- CI-Lauf 167 prüfte zusätzlich, dass Kartenwahl allein keine Route startet,
  die finale Bestätigung exakt Plan und Karte übergibt und Abbrechen oder ein
  neuer Entwurf keine vorgemerkten Werte übernimmt. Simulator, Geräte-Compile,
  Apple-Signierung, IPA-Export und Pages bestanden; der öffentliche Abruf
  bestätigte Version 2.47.0, Build 167, 5.088.560 Byte und SHA-256
  `66643338aece612a5d2911202e731f9f64403c41aea9fba9c8570dfd447857c7`.

## Position anderer Personen

Streckenschmiede liest keine fremden Standorte aus Google Maps oder Apples „Wo ist?“ aus:

- Apples öffentliche Find-My-Seite beschreibt die Einbindung von MFi-Zubehör in die Find-My-App, nicht einen Feed mit Personenpositionen für Drittanbieter-Apps.
- In den geprüften Google-Maps-Entwicklerunterlagen wurde keine öffentliche Schnittstelle gefunden, die private Live-Standortfreigaben von Freunden an beliebige Apps ausliefert. Das ist eine Schlussfolgerung aus dem dokumentierten API-Umfang, keine Behauptung über interne Google-Dienste.

Der zulässige Weg ist eine eigene, freiwillige Gruppenfahrt-Freigabe:

- jede Person tritt aktiv per Einladungslink/QR einer zeitlich begrenzten Fahrtgruppe bei;
- Position, Zeit, Genauigkeit und optional Akku/ETA werden verschlüsselt übertragen;
- Freigabe ist jederzeit sichtbar pausier- und widerrufbar;
- standardmäßig keine Historie auf dem Server und automatische Löschung nach der Tour;
- blockierte/entfernte Teilnehmer verschwinden sofort;
- die Karte kennzeichnet veraltete oder ungenaue Positionen deutlich.

Das benötigt einen Synchronisationsdienst, Datenschutzprüfung, Missbrauchsschutz und Hintergrund-/Batterietests. Es ist kein rein lokales Kartenfeature.

## Primärquellen

- Apple `onOpenURL`: <https://developer.apple.com/documentation/swiftui/view/onopenurl%28perform%3A%29>
- Apple Dokumenttypen: <https://developer.apple.com/documentation/uikit/setting-up-a-document-browser-app>
- Komoot GPX Import/Export: <https://support.komoot.com/hc/fr/articles/360026463992-Erreurs-lors-du-chargement-de-fichiers-GPX>
- Komoot Kartenpreise: <https://www.komoot.com/product/>
- Komoot Premium/Live Tracking: <https://www.komoot.com/premium/live>
- MapLibre Native: <https://maplibre.org/projects/native/>
- OSM Tile Usage Policy: <https://openstreetmap.github.io/owg-website/policies/tiles/>
- Apple Find My Network: <https://developer.apple.com/find-my/>
- Apple Core Location und Standortfreigabe: <https://developer.apple.com/documentation/corelocation>
- Valhalla Route API: <https://github.com/valhalla/valhalla/blob/master/docs/docs/api/route/api-reference.md>
- Valhalla README/Testserver: <https://github.com/valhalla/valhalla/blob/master/README.md>

