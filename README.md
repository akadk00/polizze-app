# All In One — PolizzeApp

App iOS nativa per **gestire spese e assicurazioni svizzere** in un unico posto:
cassa malati, RC, 3° pilastro, leasing, fatture e altro — senza dover entrare in
mille portali diversi.

## ✨ Funzioni

- **Tutte le spese in un posto**: polizze e abbonamenti ricorrenti con importo,
  frequenza (mensile/trimestrale/annuale) e data di rinnovo.
- **Scansione fatture con OCR**: fotografi o carichi un PDF e l'app riconosce in
  automatico **compagnia, importo e data** (Vision + PDFKit), con elenco dei
  principali assicuratori svizzeri (CSS, AXA, Zurich, Helsana, Swica, …).
- **Scadenze automatiche**: promemoria prima dei rinnovi/pagamenti.
- **Statistiche**: quanto spendi al mese, ripartizione per categoria.
- **Calcolatore 3° pilastro**: stima della crescita nel tempo.
- **Documenti**: allega i PDF delle polizze e delle fatture.

## 🧱 Tecnologie

- **Swift / SwiftUI** (app shell nativa)
- **WKWebView** — l'interfaccia è una web app (HTML/CSS/JS) incapsulata nell'app
- **Vision** — OCR del testo da foto
- **PDFKit** — lettura/estrazione testo dai PDF
- **UniformTypeIdentifiers / UIKit** — import file e fotocamera

## ▶️ Come aprirla

1. Apri `PolizzeApp.xcodeproj` con **Xcode**
2. Seleziona un simulatore o il tuo iPhone
3. **Run** (⌘R)

## 📁 Struttura

```
All In One/
├── PolizzeApp/
│   ├── All_In_OneApp.swift   · entry point dell'app
│   ├── ContentView.swift     · WebView + motore OCR + tutta l'interfaccia
│   └── Assets.xcassets/      · icona, colori
├── Logo/                     · logo
└── PolizzeApp.xcodeproj/     · progetto Xcode
```

## 📝 Note

- I dati delle spese/fatture sono salvati **localmente** sul dispositivo.
- Nessuna chiave API o segreto nel repository.
- Progetto in sviluppo.
