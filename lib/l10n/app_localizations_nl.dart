// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Dutch Flemish (`nl`).
class AppLocalizationsNl extends AppLocalizations {
  AppLocalizationsNl([String locale = 'nl']) : super(locale);

  @override
  String get appName => 'Speechie';

  @override
  String get privacyTagline =>
      'Volledig lokaal. Geen cloud, geen account, geen tracking.';

  @override
  String get privacyPromiseLong =>
      'Je stem en je tekst verlaten je apparaat nooit. Alle transcripties, sprekersherkenning en samenvattingen draaien lokaal op je telefoon of computer.';

  @override
  String get navLibrary => 'Opnames';

  @override
  String get navRecord => 'Opnemen';

  @override
  String get navModels => 'Modellen';

  @override
  String get navSettings => 'Instellingen';

  @override
  String get onboardingTitle => 'Welkom bij Speechie';

  @override
  String get onboardingSubtitle =>
      'Spraak naar tekst en slimme samenvattingen, 100% privé op je eigen apparaat.';

  @override
  String get onboardingChooseProfile => 'Kies een lokaal modelprofiel';

  @override
  String get onboardingSkip => 'Later instellen (air-gapped / eigen modellen)';

  @override
  String get onboardingContinue => 'Verder naar Speechie';

  @override
  String get profileLight => 'Licht';

  @override
  String get profileLightDesc =>
      'Snel en zuinig voor telefoons en oudere laptops (~1,2 GB)';

  @override
  String get profileBalanced => 'Gebalanceerd';

  @override
  String get profileBalancedDesc =>
      'Beste balans tussen snelheid en kwaliteit (~2,5 GB)';

  @override
  String get profileQuality => 'Hoge kwaliteit';

  @override
  String get profileQualityDesc =>
      'Hoogste nauwkeurigheid voor desktop en krachtige laptops (~5,6 GB)';

  @override
  String get searchHint => 'Zoek in opnames, transcripties en samenvattingen…';

  @override
  String get emptyLibraryTitle => 'Nog geen opnames';

  @override
  String get emptyLibrarySubtitle =>
      'Neem direct spraak op, importeer een audiobestand of sleep een bestand in dit venster.';

  @override
  String get actionRecord => 'Opnemen';

  @override
  String get actionImport => 'Bestand importeren';

  @override
  String get actionNewDemo => 'Voorbeeldgesprek toevoegen';

  @override
  String get dropAudioHere => 'Laat los om audio te importeren';

  @override
  String get allRecordings => 'Alle opnames';

  @override
  String get folders => 'Mappen';

  @override
  String get newFolder => 'Nieuwe map';

  @override
  String get folderNameHint => 'Naam van de map';

  @override
  String get recordingInProgress => 'Opname loopt…';

  @override
  String get recordingPaused => 'Gepauzeerd';

  @override
  String get recordingReady => 'Klaar om op te nemen';

  @override
  String get recordSourceMic => 'Microfoon';

  @override
  String get recordSourceSystem => 'Systeemgeluid (desktop)';

  @override
  String get enableDiarization => 'Sprekers herkennen';

  @override
  String get enableDiarizationHint =>
      'Verdeelt de tekst in beurten met Spreker 1, Spreker 2, …';

  @override
  String get stopAndProcess => 'Stoppen en verwerken';

  @override
  String get cancel => 'Annuleren';

  @override
  String get save => 'Opslaan';

  @override
  String get delete => 'Verwijderen';

  @override
  String get rename => 'Hernoemen';

  @override
  String get copy => 'Kopiëren';

  @override
  String get copiedToClipboard => 'Gekopieerd naar klembord';

  @override
  String get export => 'Exporteren';

  @override
  String get tabTranscript => 'Transcriptie';

  @override
  String get tabSummaries => 'Samenvattingen';

  @override
  String speakerDefaultLabel(int number) {
    return 'Spreker $number';
  }

  @override
  String get renameSpeakerTitle => 'Spreker hernoemen';

  @override
  String get renameSpeakerHint =>
      'Voer een naam in (komt ook in de samenvattingen)';

  @override
  String get reassignTurnTitle => 'Beurt toewijzen aan spreker';

  @override
  String get editSegmentTitle => 'Segment bewerken';

  @override
  String get speakerRenamedNotice =>
      'Spreker bijgewerkt in transcriptie en bestaande samenvattingen';

  @override
  String get styleShort => 'Kort';

  @override
  String get styleShortDesc => 'De kern in 2–3 zinnen';

  @override
  String get styleKeyPoints => 'Kernpunten';

  @override
  String get styleKeyPointsDesc => 'De belangrijkste punten als lijst';

  @override
  String get styleActionItems => 'Actiepunten';

  @override
  String get styleActionItemsDesc =>
      'Taken, afspraken en deadlines als checklist';

  @override
  String get styleMinutes => 'Notulen';

  @override
  String get styleMinutesDesc => 'Onderwerpen, besluiten en acties';

  @override
  String get stylePlainB1 => 'Eenvoudige taal';

  @override
  String get stylePlainB1Desc => 'Uitgelegd op B1-niveau';

  @override
  String get styleDetailed => 'Uitgebreid';

  @override
  String get styleDetailedDesc => 'Per onderwerp, met details';

  @override
  String get styleCustom => 'Eigen opdracht';

  @override
  String get styleCustomDesc => 'Je schrijft zelf wat er moet gebeuren';

  @override
  String get customPromptHint =>
      'Beschrijf wat het lokale taalmodel met de tekst moet doen…';

  @override
  String get saveAsCustomStyle => 'Opslaan als eigen stijl';

  @override
  String get customStyleNameHint => 'Naam voor eigen stijl';

  @override
  String get generateSummary => 'Samenvatting maken';

  @override
  String get regenerateSummary => 'Opnieuw genereren';

  @override
  String get summaryLanguageAuto => 'Zelfde taal als opname';

  @override
  String get summaryLanguageLabel => 'Taal van samenvatting';

  @override
  String get noSummariesYet => 'Nog geen samenvattingen voor deze opname.';

  @override
  String get chooseStylePrompt =>
      'Kies een stijl hierboven om lokaal een samenvatting te maken.';

  @override
  String get modelsTitle => 'Lokale AI-modellen';

  @override
  String get modelsSubtitle =>
      'Alleen bij het downloaden van een model wordt verbinding gemaakt. Daarna werkt Speechie 100% offline.';

  @override
  String get importLocalModel =>
      'Lokaal modelbestand importeren (.bin / .gguf / .onnx)';

  @override
  String get modelStatusInstalled => 'Geïnstalleerd';

  @override
  String get modelStatusNotInstalled => 'Niet geïnstalleerd';

  @override
  String get modelDownload => 'Downloaden';

  @override
  String get modelRemove => 'Verwijderen';

  @override
  String get settingsTitle => 'Instellingen';

  @override
  String get settingsLanguage => 'Interfacetaal';

  @override
  String get settingsTheme => 'Thema';

  @override
  String get themeSystem => 'Systeem';

  @override
  String get themeLight => 'Licht';

  @override
  String get themeDark => 'Donker';

  @override
  String get settingsLiveTranscription => 'Live-transcriptie tijdens opnemen';

  @override
  String get settingsLiveTranscriptionHint =>
      'Standaard uit (zuiniger & nauwkeuriger). Zet aan op krachtige apparaten.';

  @override
  String get settingsGpuAcceleration =>
      'GPU-versnelling (Metal / Vulkan / CUDA)';

  @override
  String get settingsGpuAccelerationHint =>
      'Automatische terugval naar CPU als GPU niet beschikbaar is.';

  @override
  String get settingsSecurityTitle => 'Privacy & Beveiliging';

  @override
  String get settingsEncryption => 'Lokale database-versleuteling';

  @override
  String get settingsEncryptionHint =>
      'Optionele versleuteling + app-vergrendeling met biometrie of PIN.';

  @override
  String get settingsDeleteAudioOnly => 'Alleen audiobestand verwijderen';

  @override
  String get settingsAudioDeletedBadge => 'Audio verwijderd (tekst bewaard)';

  @override
  String get exportMarkdown => 'Markdown (.md)';

  @override
  String get exportText => 'Platte tekst (.txt)';

  @override
  String get exportPdf => 'PDF-document (.pdf)';

  @override
  String get exportDocx => 'Word-document (.docx)';

  @override
  String get exportSrt => 'Ondertiteling (.srt)';

  @override
  String get exportVtt => 'WebVTT (.vtt)';

  @override
  String get exportBackup => 'Lokale back-up (.speechie-backup.zip)';

  @override
  String exportSuccess(String path) {
    return 'Geëxporteerd naar $path';
  }

  @override
  String get nativeCoreStatus => 'Native C++ core';

  @override
  String get statusReady => 'Klaar';

  @override
  String get statusProcessing => 'Verwerken…';
}
