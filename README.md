# Speechie

**Speechie** zet spraak om naar tekst en vat die tekst samen, volledig lokaal op je telefoon of computer.  
Geen cloud, geen account, geen tracking: je stem en je tekst verlaten je apparaat nooit.

Beschikbaar voor **Android, Windows, macOS en Linux** vanuit één gedeelde codebasis (Flutter + native C++ core via `dart:ffi`).

## Kernmogelijkheden

- **100% lokaal & privé:** `whisper.cpp` (spraak-naar-tekst in ~99 talen), `sherpa-onnx` (taalonafhankelijke sprekerherkenning) en `llama.cpp` (lokale GGUF-taalmodellen) met Metal/Vulkan/CUDA-versnelling en automatische CPU-fallback.
- **Zeven+ samenvattingsstijlen:**
  - **Kort:** de kern in 2–3 zinnen
  - **Kernpunten:** de belangrijkste punten als lijst
  - **Actiepunten:** taken, afspraken en deadlines als interactieve checklist
  - **Notulen:** onderwerpen, besluiten en acties
  - **Eenvoudige taal:** uitgelegd op B1-niveau
  - **Uitgebreid:** per onderwerp, met details
  - **Eigen opdracht:** schrijf je eigen prompt en sla deze optioneel op als herbruikbare stijl
- **Sprekers herkennen (optioneel):** verdeelt gesprekken in beurten (`Spreker 1`, `Spreker 2`, …). Tik op een spreker om een naam toe te kennen — namen worden ook bijgewerkt in bestaande en nieuwe samenvattingen.
- **Bewerken & terugluisteren:** klikbare timestamps per beurt, tekst corrigeren, losse beurten hertoewijzen.
- **Export:** klembord, Markdown (`.md`), platte tekst (`.txt`), PDF (`.pdf`), Word (`.docx`) en ondertiteling (`.srt`, `.vtt`).
- **Eigen modellen & air-gapped modus:** kies een modelprofiel bij eerste start (met SHA-256-verificatie) of importeer handmatig lokale `.bin` / `.gguf` / `.onnx` bestanden.

## Documentatie

- [Architectuur & ontwerp](docs/ARCHITECTURE.md)
- [Faseringsplan (Roadmap)](docs/ROADMAP.md)

## Ontwikkelen

### Vereisten
- Flutter 3.27+ (getest met Flutter 3.50 / Dart 3.14)
- CMake 3.22+, Ninja, C++17-compiler (`clang++` / `g++` / MSVC)

### Native C++ core bouwen en testen
```bash
cmake -S native/speechie_core -B build/speechie_core -G Ninja
cmake --build build/speechie_core
ctest --test-dir build/speechie_core --output-on-failure
```

Met echte AI-engines (`whisper.cpp`, `llama.cpp`, `sherpa-onnx`) en end-to-end inferentietests:
```bash
./scripts/build_native_ai.sh --download-test-models
```
Of handmatig via CMake (met bijv. Vulkan/Metal):
```bash
cmake -S native/speechie_core -B build/speechie_core_ai -G Ninja \
  -DSPEECHIE_ENABLE_WHISPER=ON \
  -DSPEECHIE_ENABLE_LLAMA=ON \
  -DSPEECHIE_ENABLE_VULKAN=ON
cmake --build build/speechie_core_ai
```

### Flutter app starten & testen
```bash
flutter pub get
flutter gen-l10n
flutter test
flutter run
```

## Licentie

[MIT](LICENSE)