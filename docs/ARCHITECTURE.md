# Speechie — Architectuur & Ontwerpdocument

> **Kernbelofte:** Speechie zet spraak om naar tekst en vat die tekst samen, volledig lokaal op je telefoon of computer. Geen cloud, geen account, geen tracking: je stem en je tekst verlaten je apparaat nooit.

Dit document legt alle architectuur- en ontwerpkeuzes vast voor **Speechie** over alle vier doelplatforms: **Android, Windows, macOS en Linux**, vanuit één gedeelde codebasis.

---

## 1. Overzicht van ontwerpbeslissingen

| Onderdeel | Beslissing |
|---|---|
| **App-naam** | Speechie |
| **Licentie** | MIT (strikt permissieve dependencies: MIT / Apache-2.0 / BSD / Public Domain; geen GPL-code meebundelen) |
| **Cross-platform stack** | Flutter (Dart) UI & applicatielaag + native C++-kernbibliotheek via CMake en `dart:ffi` |
| **Lokale AI-engines** | `whisper.cpp` (ASR, meertalig) + `sherpa-onnx` (sprekerdiarisatie, taalonafhankelijk) + `llama.cpp` (GGUF LLM-samenvattingen) |
| **Hardware-versnelling** | Metal (macOS), Vulkan (Windows, Linux, Android), optioneel CUDA (Windows, Linux), altijd met automatische CPU-fallback |
| **Audio-invoer** | Microfoon (incl. Android foreground/achtergrondopname), import van audio/video (wav, mp3, m4a, ogg, mp4) + Android Share Sheet, desktop drag-and-drop/mappen, desktop systeemgeluid (WASAPI loopback, ScreenCaptureKit, PipeWire/PulseAudio) |
| **Transcriptiemodus** | Instelbaar: standaard achteraf (hoogste kwaliteit & batterijzuinig), met optie voor live-transcriptie op krachtige apparaten |
| **Modelbeheer** | Schone installatie zonder gebundelde modellen; eerste-start onboarding met profielen (*Licht*, *Gebalanceerd*, *Hoge kwaliteit*) + SHA-256-verificatie + handmatige import van lokale `.bin`/`.gguf`/`.onnx`-bestanden voor 100% air-gapped gebruik |
| **Transcriptie & Sprekers** | Optionele sprekerherkenning (`Spreker 1`, `Spreker 2`, …); globaal hernoemen én losse beurten hertoewijzen; bewerkbare tekst; klikbare timestamps voor audio-terugluisteren; naamwijzigingen direct bijwerken in bestaande samenvattingen |
| **Samenvattingen** | 7 ingebouwde stijlen (*Kort*, *Kernpunten*, *Actiepunten* met interactieve checklist, *Notulen*, *Eenvoudige taal B1*, *Uitgebreid*, *Eigen opdracht*) + opslaan van eigen stijlen; meerdere samenvattingen per opname; standaard in transcriptietaal met optionele taalkeuze; map-reduce chunking voor lange opnames |
| **Opslag & Beveiliging** | Lokale SQLite-database met FTS5-zoekfunctie, mappen & tags, optionele SQLCipher-versleuteling + biometrie/PIN-vergrendeling, optie om originele audio op te ruimen met behoud van tekst |
| **Export & Back-up** | Klembord, Markdown (`.md`), platte tekst (`.txt`), PDF (`.pdf`), ondertiteling (`.srt`, `.vtt`), Word (`.docx`), versleutelde lokale back-up (`.speechie-backup.zip`) |
| **UI & Talen** | Nederlands en Engels vanaf dag 1 (ARB/i18n); rustig, modern en redactioneel ontwerp (warme neutrale tinten, één subtiele accentkleur, licht + donker thema); adaptieve split-view op desktop en compacte focus-flow op Android |
| **Distributie** | GitHub Releases (APK, Windows, macOS, Linux); later Play Store, F-Droid, Homebrew, Winget |

---

## 2. Systeemarchitectuur

```mermaid
flowchart TB
    subgraph UI["Flutter UI-laag (Android · Windows · macOS · Linux)"]
        M["Mobiele Focus-flow\n(Android)"]
        D["Desktop Split-view + Drag & Drop\n(Windows · macOS · Linux)"]
        I18N["i18n (NL / EN) & Redactioneel Thema"]
    end

    subgraph App["Dart Applicatie- & Domeinlaag"]
        State["State Management (Riverpod)"]
        Orch["Verwerkingspijplijn\n(Audio -> ASR -> Diarisatie -> LLM)"]
        Prompt["Stijlen- & Prompt-engine\n(7+ stijlen + Map-Reduce Chunking)"]
        SpkSync["Spreker-synchronisatie\n(Transcript + Bestaande Samenvattingen)"]
        Export["Export- & Back-upservices\n(MD · TXT · PDF · DOCX · SRT/VTT · ZIP)"]
        ModelMgr["Modelbeheer\n(Profielen · SHA-256 · Lokale Import)"]
    end

    subgraph Storage["Lokale Opslag (100% On-Device)"]
        DB["SQLite + FTS5\n(optioneel SQLCipher)"]
        FS["Lokale Bestanden\n(Audio · Modellen · Exports)"]
        Sec["OS Keystore / Biometrie / PIN"]
    end

    subgraph Native["Native C++ Core (native/speechie_core via CMake + dart:ffi)"]
        ABI["Stabiele C ABI (speechie_core.h)"]
        AudioDec["Permissieve Audio-decoder & Resampler\n(16 kHz mono float32 PCM)"]
        Whisper["whisper.cpp\n(ASR + Timestamps + VAD)"]
        Sherpa["sherpa-onnx\n(Pyannote Seg + 3D-Speaker Diarisatie)"]
        Llama["llama.cpp\n(GGUF LLM + Token Streaming)"]
        GPU["Hardware Backends\n(Metal · Vulkan · CUDA · CPU fallback)"]
    end

    UI --> State
    State --> Orch & Prompt & SpkSync & Export & ModelMgr
    Orch --> ABI
    Prompt --> ABI
    State --> DB & FS & Sec
    ModelMgr --> FS
    ABI --> AudioDec & Whisper & Sherpa & Llama
    Whisper & Llama --> GPU
```

### Privacy-by-design garantie
1. **Geen telemetry, geen analytics, geen crash-uploads, geen accountlaag.**
2. **Netwerktoegang is uitsluitend actief wanneer de gebruiker expliciet een model downloadt** in Modelbeheer (met zichtbare voortgang, bron-URL en SHA-256-verificatie). Daarbuiten maakt de app nul uitgaande netwerkverbindingen.
3. **Volledige air-gapped modus:** Gebruikers kunnen modellen handmatig vanaf schijf/USB importeren (`.bin`, `.gguf`, `.onnx`) zonder ooit internettoegang te geven.

---

## 3. Native C++ Core (`native/speechie_core`)

De native kern wordt gebouwd met één gedeelde CMake-configuratie en blootgesteld via een slanke C-interface (`include/speechie_core.h`) zodat `dart:ffi` op alle vier platforms dezelfde symbolen aanroept zonder een extra Rust-cross-compilatielaag.

### 3.1 Gedeelde `ggml`-integratie
Zowel `whisper.cpp` als `llama.cpp` gebruiken `ggml`. Om symboolconflicten te voorkomen en binaire grootte klein te houden:
- Worden `whisper.cpp` en `llama.cpp` binnen `native/speechie_core` gekoppeld tegen één gedeelde `ggml`-build (of geïsoleerd per dynamische submodule met `VISIBILITY_INLINES_HIDDEN` indien versies tijdelijk uiteenlopen).
- Hardware-backends via CMake-flags per platform:
  - **macOS:** `-DGGML_METAL=ON`
  - **Windows / Linux:** `-DGGML_VULKAN=ON`, optioneel `-DGGML_CUDA=ON` voor aparte CUDA-build
  - **Android:** `-DGGML_VULKAN=ON` (API 29+ met runtime-detectie en automatische CPU-fallback voor oudere/instabiele GPU-drivers)

### 3.2 Geheugenbeheer (Sequentieel op mobiel vs. warm op desktop)
Telefoons hebben vaak 4–8 GB beschikbaar werkgeheugen. Daarom beheert de `PipelineOrchestrator` de levenscyclus van modellen expliciet:
- **Mobiel / RAM < 12 GB (standaard):**
  1. Audio decoderen/resamplen naar 16 kHz mono PCM.
  2. `whisper.cpp` laden → transcriberen → **direct ontladen**.
  3. (Optioneel) `sherpa-onnx` diarisatie laden → sprekers toewijzen → **direct ontladen**.
  4. `llama.cpp` laden → samenvatting(en) genereren → ontladen na inactiviteit.
- **Desktop / RAM ≥ 16 GB:** Optioneel modellen warm in geheugen houden voor directe regeneratie van andere samenvattingsstijlen.

### 3.3 Audio-invoer & permissieve decodering
Om de MIT-licentie 100% schoon te houden gebruiken we uitsluitend permissieve audio-componenten:
- **PCM / WAV / MP3 / OGG / FLAC:** `dr_wav`, `dr_mp3`, `dr_flac`, `stb_vorbis` (Public Domain / MIT) + eenvoudige lineaire/sinc resampler naar 16 kHz mono `float32`.
- **M4A / AAC / MP4 (video-audio extractie):** Platform-native OS-decoders (`MediaExtractor`/`MediaCodec` op Android, `AVAssetReader`/`AudioToolbox` op macOS, `MediaFoundation` op Windows, en optioneel `GStreamer`/systeem-codecs op Linux).
- **Desktop systeemgeluid (vergaderingen):**
  - Windows: WASAPI Loopback + microfoon-mix (twee kanalen of gemixt).
  - macOS: ScreenCaptureKit audio capture + microfoon.
  - Linux: PipeWire / PulseAudio monitor source + microfoon.
- **Android achtergrondopname:** Android Foreground Service (`FOREGROUND_SERVICE_TYPE_MICROPHONE`) met permanente notificatie, pauzeren/hervatten en crash-veilige chunk-opslag op schijf.

### 3.4 Diarisatie-uitlijning (Sprekerherkenning)
1. `whisper.cpp` produceert tekstsegmenten met nauwkeurige start-/eindtijden (`start_ms`, `end_ms`) en optioneel woord-timestamps.
2. `sherpa-onnx` (`pyannote-segmentation-3.0` + `3dspeaker`/`wespeaker` embeddings) produceert sprekerintervallen `(start_ms, end_ms, speaker_cluster_id)`.
3. De alignment-module koppelt elk transcriptiesegment aan de spreker met de hoogste tijds-overlap, voegt aaneengesloten segmenten van dezelfde spreker samen tot natuurlijke **beurten**, en kent deterministische labels toe (`Spreker 1`, `Spreker 2`, …) op volgorde van eerste opkomst.
4. Werkt volledig **taalonafhankelijk** (stem-embeddings kijken naar akoestische stemkenmerken, niet naar taal).

---

## 4. Modelprofielen (Standaard aanbevolen, permissieve licenties)

Alle aanbevolen modellen hebben een permissieve open licentie (MIT / Apache-2.0) en zijn sterk in zowel Nederlands als meertalig gebruik:

| Profiel | Doelapparaat | Spraak (Whisper) | Sprekers (Sherpa-ONNX) | Taalmodel (GGUF) | Totale schijfruimte |
|---|---|---|---|---|---|
| **Licht** | Android / oudere laptops (4–6 GB RAM) | `ggml-small-q5_1.bin` (~190 MB) | `pyannote-seg-3.0` + `3dspeaker` (~40 MB) | `Qwen2.5-1.5B-Instruct-Q4_K_M` (~1.0 GB) | ~1.2 GB |
| **Gebalanceerd** *(standaard)* | Moderne telefoons & laptops (8+ GB RAM) | `ggml-large-v3-turbo-q5_0.bin` (~574 MB) | `pyannote-seg-3.0` + `3dspeaker` (~40 MB) | `Qwen2.5-3B-Instruct-Q4_K_M` (~1.9 GB) | ~2.5 GB |
| **Hoge kwaliteit** | Desktop / krachtige laptops (16+ GB RAM) | `ggml-large-v3-turbo-q8_0.bin` (~874 MB) | `pyannote-seg-3.0` + `3dspeaker` (~40 MB) | `Qwen2.5-7B-Instruct-Q4_K_M` (~4.7 GB) | ~5.6 GB |

*(Gebruikers kunnen daarnaast elk eigen GGUF-taalmodel of GGML Whisper-model handmatig importeren en selecteren.)*

---

## 5. Datamodel (Lokale SQLite + FTS5)

```mermaid
erDiagram
    folders ||--o{ recordings : contains
    recordings ||--o{ recording_tags : has
    tags ||--o{ recording_tags : labels
    recordings ||--o{ speakers : identifies
    recordings ||--o{ transcript_segments : contains
    speakers ||--o{ transcript_segments : speaks
    recordings ||--o{ summaries : summarizes
    summaries ||--o{ action_items : extracts

    recordings {
        string id PK
        string title
        string folder_id FK
        string audio_path
        boolean audio_deleted
        int duration_ms
        string language_code
        string source_type
        string status
        boolean diarization_enabled
        datetime created_at
        datetime updated_at
    }

    speakers {
        string id PK
        string recording_id FK
        int speaker_index
        string default_label
        string custom_name
        int color_index
    }

    transcript_segments {
        string id PK
        string recording_id FK
        string speaker_id FK
        int start_ms
        int end_ms
        string text
        boolean is_edited
        int sort_order
    }

    summaries {
        string id PK
        string recording_id FK
        string style_key
        string style_title
        string custom_prompt
        string target_language
        string content_markdown
        string model_name
        datetime created_at
    }

    action_items {
        string id PK
        string summary_id FK
        string text
        string assignee
        string deadline
        boolean is_completed
        int sort_order
    }
```

### Spreker-synchronisatie bij hernoemen
- In `speakers` blijft `default_label` (bijv. `Spreker 1`) bewaard naast `custom_name` (bijv. `Sanne`).
- Wanneer de gebruiker op `Spreker 1` tikt en deze hernoemt naar `Sanne`:
  1. Wordt `speakers.custom_name` bijgewerkt voor het hele gesprek (en alle segmenten van die spreker tonen direct `Sanne`).
  2. Voert `SpeakerNameSyncService` een woordgrens-veilige vervanging uit in alle bestaande `summaries.content_markdown` en `action_items` van deze opname (oude weergavenaam → nieuwe naam), én biedt een subtiele actie om de samenvatting desgewenst opnieuw te genereren.
  3. Nieuwe samenvattingen krijgen altijd de actuele sprekernamen mee in de prompt.
- Losse beurten kunnen bovendien met één tik aan een andere (bestaande of nieuwe) spreker worden toegewezen.

---

## 6. Samenvattingsstijlen & Lange Opnames

### De 7 ingebouwde stijlen (+ uitbreidbare eigen stijlen)
1. **Kort** (`short`) — De kern in 2–3 heldere zinnen.
2. **Kernpunten** (`key_points`) — De belangrijkste punten als overzichtelijke opsomming.
3. **Actiepunten** (`action_items`) — Taken, afspraken, eigenaren en deadlines als interactieve checklist (opgeslagen in `action_items` om direct af te vinken).
4. **Notulen** (`minutes`) — Gestructureerd overzicht met onderwerpen, besluiten en acties.
5. **Eenvoudige taal** (`plain_b1`) — Heldere uitleg op B1-taalniveau: korte zinnen, veelgebruikte woorden, zonder onnodig vakjargon.
6. **Uitgebreid** (`detailed`) — Volledige samenvatting per onderwerp, met context en details.
7. **Eigen opdracht** (`custom`) — Vrije prompt van de gebruiker, met knop *"Opslaan als eigen stijl"* (`custom_styles`-tabel).

### Taalgedrag
- **Standaard (`auto`):** De systeemprompt instrueert het taalmodel om te antwoorden in **dezelfde taal als het transcript**.
- **Handmatige keuze:** De gebruiker kan per samenvatting een uitvoertaal kiezen (bijv. Nederlands, Engels, Duits, Frans, Spaans, enz.).

### Lange opnames (Map-Reduce Chunking)
Wanneer een transcript meer tokens bevat dan ~65% van het actieve contextvenster van het lokale LLM (bijv. een vergadering van 1–2 uur op een 4096-token context):
1. **Split:** Het transcript wordt op beurtgrenzen gesplitst in overlappende delen (*chunks*) met behoud van sprekernamen.
2. **Map:** Elk deel wordt afzonderlijk beknopt samengevat met focus op feiten, sprekers, besluiten en acties (met voortgangsindicator: *"Deel 2 van 5 verwerken…"*).
3. **Reduce:** De deelsamenvattingen worden samengevoegd met de gekozen stijlprompt tot één consistente eindsamenvatting.

---

## 7. Export & Versleutelde Lokale Back-up

| Formaat | Inhoud |
|---|---|
| **Klembord** | Direct kopiëren van samenvatting of transcriptie |
| **Markdown (`.md`)** | Titel, metadata, sprekers, samenvattingen en/of volledig transcript |
| **Platte tekst (`.txt`)** | Schone leesbare tekst zonder opmaaktekens |
| **PDF (`.pdf`)** | Rustige redactionele PDF-opmaak voor notulen, actiepunten of transcript |
| **Ondertiteling (`.srt` / `.vtt`)** | Tijdscodes + sprekernamen per beurt |
| **Word (`.docx`)** | Geldig OOXML-document (pure Dart, MIT-compatibel) met koppen en takenlijst |
| **Lokale Back-up (`.speechie-backup.zip`)** | Wachtwoord-versleuteld (AES-256-GCM + PBKDF2/Argon2) archief met database-export + optioneel audiobestanden om zonder cloud over te zetten tussen telefoon en computer |

---

## 8. Repository-structuur

```text
speechie/
├── docs/
│   ├── ARCHITECTURE.md          # Dit architectuurdocument
│   └── ROADMAP.md               # Faseringsplan (Fase 1 t/m 4)
├── lib/
│   ├── main.dart
│   ├── app/                     # Thema, routing, i18n, adaptieve shell
│   ├── core/                    # Config, crypto, foutafhandeling, logging
│   ├── data/                    # SQLite/Drift database, repositories, modelcatalogus
│   ├── domain/                  # Entiteiten, stijlen, chunking, spreker-sync
│   ├── ffi/                     # Dart FFI bindings naar native speechie_core
│   ├── services/                # Audio-opname, import, pipeline, export, back-up
│   └── features/
│       ├── onboarding/          # Privacybelofte + modelprofielkeuze
│       ├── library/             # Overzicht, zoeken (FTS5), mappen & tags
│       ├── recorder/            # Opnemen (mic / desktop systeemgeluid) & import
│       ├── recording_detail/    # Transcript, sprekers, speler & 7+ samenvattingen
│       ├── models/              # Modelbeheer, downloads & lokale import
│       └── settings/            # Taal, thema, live-modus, beveiliging, audio-retentie
├── l10n/                        # ARB-vertalingen (app_nl.arb, app_en.arb)
├── native/
│   └── speechie_core/           # Gedeelde C++ kernbibliotheek (CMake)
│       ├── CMakeLists.txt
│       ├── include/speechie_core.h
│       └── src/                 # Audio decoder, whisper, sherpa-onnx, llama wrappers
├── android/                     # Android-config, Foreground Service, Share Intent
├── linux/                       # Linux desktop runner + CMake-koppeling
├── macos/                       # macOS runner + Metal + ScreenCaptureKit
├── windows/                     # Windows runner + Vulkan/CUDA + WASAPI loopback
├── test/                        # Unit-, widget- en integratietests
└── .github/workflows/           # CI & multi-platform release builds
```
