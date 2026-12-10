# Speechie — Faseringsplan (Roadmap)

Dit faseringsplan verdeelt de bouw van Speechie in vier logische, testbare mijlpalen. Elke fase levert een werkend, verifieerbaar geheel op dat op de gedeelde codebasis voortbouwt.

---

## Fase 1 — Fundament, Native Core & Werkende Kernflow (MVP)
**Doel:** Een volledige, lokaal werkende cross-platform applicatie (Flutter + C++ FFI core) waarin je audio kunt opnemen of importeren, lokaal transcriberen met optionele sprekerherkenning, sprekers hernoemen, samenvatten in alle 7+ stijlen en resultaten exporteren.

- [x] Architectuur- en faseringsdocumentatie (`docs/ARCHITECTURE.md`, `docs/ROADMAP.md`)
- [x] MIT-licentie en bijgewerkte `README.md`
- [x] Flutter-projectstructuur voor Android, Windows, macOS en Linux met:
  - Nederlands & Engels (`l10n/app_nl.arb`, `l10n/app_en.arb`)
  - Rustig redactioneel ontwerp (licht + donker thema, adaptieve desktop split-view & mobiele focus-flow)
  - Lokale SQLite-opslag (met FTS5 full-text search, mappen & tags)
- [x] Native C++ core (`native/speechie_core` via CMake + `dart:ffi`):
  - Stabiele C ABI (`speechie_core.h`)
  - Permissieve audio-decoder (WAV + resampler naar 16 kHz mono PCM)
  - `whisper.cpp` integratie-wrapper (meertalige transcriptie + timestamps + voortgangscallbacks)
  - `sherpa-onnx` diarisatie-wrapper & C++ turn-alignment (`speechie_align_speakers`)
  - `llama.cpp` integratie-wrapper (GGUF LLM-samenvattingen met streaming output + map-reduce chunking voor lange opnames)
  - Metal / Vulkan / CUDA CMake-configuratie met automatische CPU-fallback
- [x] Kernfeatures in de UI:
  - Onboarding & Modelbeheer (profielen Licht/Gebalanceerd/Hoge kwaliteit, SHA-256 downloadverificatie, handmatige lokale modelimport)
  - Opnemen via microfoon & importeren van audiobestanden (incl. desktop drag-and-drop)
  - Transcriptieweergave met klikbare timestamps & geïntegreerde audiospeler
  - Sprekers hernoemen (globaal + losse beurt hertoewijzen), tekst corrigeren, en automatische naam-synchronisatie naar bestaande samenvattingen
  - Alle 7 samenvattingsstijlen (*Kort*, *Kernpunten*, *Actiepunten* met interactieve checklist, *Notulen*, *Eenvoudige taal B1*, *Uitgebreid*, *Eigen opdracht* + opslaan als eigen stijl), meerdere samenvattingen per opname, optionele uitvoertaal
  - Export: Klembord, Markdown (`.md`), platte tekst (`.txt`), ondertiteling (`.srt` / `.vtt`), PDF (`.pdf`), Word (`.docx`) en lokale back-up (`.speechie-backup.zip`)
- [x] Geautomatiseerde tests (Dart unit-/widgettests + FFI-integratietest + C++ core unit tests) & basis-CI (`.github/workflows/ci.yml`)

---

## Fase 2 — Platform-specifieke Audio & Geavanceerde Verwerking
**Doel:** Volledige native audio-integratie op elk besturingssysteem, echte AI-engine builds (`whisper.cpp` + `sherpa-onnx` + `llama.cpp`) en optionele live-transcriptie.

- [x] **Echte AI-engine builds met `ggml`-symboolisolatie:** `whisper.cpp`, `llama.cpp` en `sherpa-onnx` samengebouwd via geïsoleerde native backends + `scripts/build_native_ai.sh` + end-to-end inferentietests
- [x] **Android Foreground Service** (`RecordingForegroundService.kt`) voor betrouwbare achtergrondopname (scherm uit / wisselen van app) met lopende notificatie en pauze/stop-acties
- [x] **Android Share Intent** (*Delen naar Speechie* vanuit WhatsApp, spraakmemo's, bestanden, enz.) voor `audio/*` en `video/*`
- [x] **Desktop systeemgeluid (vergaderopname) + pure-Dart WAV-mixer:**
  - Windows: WASAPI loopback (`windows/runner/loopback_channel.*`) + microfoon-mix
  - macOS: ScreenCaptureKit audio (`macos/Runner/ScreenAudioCapturePlugin.swift`) + microfoon-mix
  - Linux: PipeWire (`pw-record`) / PulseAudio (`parec` monitor) + microfoon-mix
- [x] **Video/M4A native decodering** via platform-codecs (Android `MediaExtractor`/`MediaCodec`, macOS `AVAssetReader`) zonder GPL-dependencies
- [x] **Optionele live-transcriptie** tijdens het opnemen (`LiveTranscriptionService` met rolling-window chunking en woordgrens-deduplicatie, gevolgd door volledige eindpas met sprekerdiarisatie na het stoppen)

---

## Fase 3 — Beveiliging, Back-up & Opslagbeheer
**Doel:** Maximale privacybescherming op het apparaat zelf en cloudloze overdraagbaarheid.

- [x] Optionele **AES-256-GCM at-rest versleuteling** van de lokale database (`LocalCryptoService` + atomaire `RecordingRepository.migrateEncryption`) met 256-bit sleutel in OS Keystore (`flutter_secure_storage`)
- [x] Optionele **app-vergrendeling** (`AppLockService` + `LockScreen`: PBKDF2-gehashte PIN-code + biometrie via `local_auth` voor vingerafdruk / FaceID / Touch ID / Windows Hello)
- [x] **Audio-opruimbeheer** (`AudioRetentionService`): handmatig of automatisch (7 / 30 / 90 dagen) originele audio verwijderen terwijl transcriptie, sprekers en samenvattingen bewaard blijven
- [x] **Versleutelde lokale back-up** (`EncryptedBackupService` — `.speechie-backup.zip` met AES-256-GCM + PBKDF2-HMAC-SHA256): volledige bibliotheek exporteren en deduplicerend importeren tussen telefoon en computer zonder cloud

---

## Fase 4 — Packaging, CI/CD & Distributie
**Doel:** Herhaalbare releases voor alle vier platforms vanuit één GitHub Actions pipeline.

- [x] GitHub Actions CI (`.github/workflows/ci.yml`) voor lint, tests, native C++ core matrix (Ubuntu/macOS/Windows) en Linux release-buildverificatie
- [x] Geautomatiseerde GitHub Releases (`.github/workflows/release.yml` met `SHA256SUMS.txt`):
  - Android: split-per-ABI APK (`arm64-v8a`, `armeabi-v7a`, `x86_64`) & AAB + optionele keystore-signing
  - Windows: portable ZIP (Vulkan + optioneel CUDA)
  - macOS: universal DMG (Apple Silicon + Intel, Metal)
  - Linux: AppImage + portable `.tar.gz` (Vulkan)
- [x] Distributie-manifests & release-handleiding (`docs/RELEASING.md`): F-Droid (`packaging/fdroid/org.speechie.speechie.yml`), Linux FreeDesktop/AppStream (`packaging/linux/`), Homebrew Cask (`packaging/homebrew/speechie.rb`) en Winget (`packaging/winget/Speechie.Speechie.yaml`)
