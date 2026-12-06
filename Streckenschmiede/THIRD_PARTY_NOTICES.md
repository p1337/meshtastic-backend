# Streckenschmiede – Drittanbieterhinweise

## Garmin FIT JavaScript SDK – nur CI-Prüfwerkzeug

Streckenschmiedes FIT-Encoder ist eine eigenständige Implementierung des
öffentlich dokumentierten FIT-Dateiprotokolls. Der Release-Workflow installiert
Garmins offizielles JavaScript SDK in Version 21.217.0 ausschließlich temporär,
um die erzeugte Referenzdatei unabhängig zu dekodieren und ihre Integrität zu
prüfen. Das SDK und dessen Quellcode sind weder in der App noch in der IPA
enthalten. Projekt und Lizenz:

<https://github.com/garmin/fit-javascript-sdk>

<https://github.com/garmin/fit-javascript-sdk/blob/main/LICENSE.txt>

## ClickBridge

Der Click-V2-Protokollkern basiert auf der im selben Repository vorhandenen
ClickBridge-Arbeit aus `origin/codex/clickbridge-ios` und wurde für die
Streckenschmiede-Modulgrenzen angepasst.

MIT License

Copyright (c) 2026 ClickBridge contributors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

## TrainerHUD

Protokollfakten und zwei Capture-Vektoren werden aus TrainerHUD, Commit
`fd57f0eb1dd2e15a734e0e976ff6eb7fcb7e3df0`, referenziert. Der robuste
Wire-Parser, Zustandsautomat und die Anpassung an Streckenschmiede sind keine
Kopie fremder proprietärer Implementierungen. BikeControl-Code und
swiftcontrol-GPL-Code sind nicht enthalten.

MIT License

Copyright (c) 2026 Hugo Bourret-Desmarais

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.


## DJI Action 5 Pro – direkte Medienverbindung

Eigenständige Swift-Implementierung anhand öffentlich dokumentierter
Interoperabilitätsfakten und Referenzvektoren:
<https://github.com/RB14/dji-vcam/blob/main/docs/protocol-notes.md>.
Keine fremde App, Bibliothek, Kamera-Firmware oder Mimo-APK eingebunden.
Separates Zubehörprotokoll: <https://github.com/dji-sdk/Osmo-GPS-Controller-Demo>.
