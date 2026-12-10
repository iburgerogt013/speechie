// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appName => 'Speechie';

  @override
  String get privacyTagline => '100% local. No cloud, no account, no tracking.';

  @override
  String get privacyPromiseLong =>
      'Your voice and text never leave your device. All transcription, speaker diarization, and summarization run locally on your phone or computer.';

  @override
  String get navLibrary => 'Recordings';

  @override
  String get navRecord => 'Record';

  @override
  String get navModels => 'Models';

  @override
  String get navSettings => 'Settings';

  @override
  String get onboardingTitle => 'Welcome to Speechie';

  @override
  String get onboardingSubtitle =>
      'Speech to text and smart summaries, 100% private on your own device.';

  @override
  String get onboardingChooseProfile => 'Choose a local model profile';

  @override
  String get onboardingSkip => 'Set up later (air-gapped / custom models)';

  @override
  String get onboardingContinue => 'Continue to Speechie';

  @override
  String get profileLight => 'Light';

  @override
  String get profileLightDesc =>
      'Fast and efficient for phones and older laptops (~1.2 GB)';

  @override
  String get profileBalanced => 'Balanced';

  @override
  String get profileBalancedDesc =>
      'Best balance between speed and accuracy (~2.5 GB)';

  @override
  String get profileQuality => 'High Quality';

  @override
  String get profileQualityDesc =>
      'Maximum accuracy for desktop and high-RAM laptops (~5.6 GB)';

  @override
  String get searchHint => 'Search recordings, transcripts, and summaries…';

  @override
  String get emptyLibraryTitle => 'No recordings yet';

  @override
  String get emptyLibrarySubtitle =>
      'Record speech directly, import an audio file, or drag and drop a file here.';

  @override
  String get actionRecord => 'Record';

  @override
  String get actionImport => 'Import file';

  @override
  String get actionNewDemo => 'Add sample conversation';

  @override
  String get dropAudioHere => 'Drop to import audio';

  @override
  String get allRecordings => 'All recordings';

  @override
  String get folders => 'Folders';

  @override
  String get newFolder => 'New folder';

  @override
  String get folderNameHint => 'Folder name';

  @override
  String get recordingInProgress => 'Recording…';

  @override
  String get recordingPaused => 'Paused';

  @override
  String get recordingReady => 'Ready to record';

  @override
  String get recordSourceMic => 'Microphone';

  @override
  String get recordSourceSystem => 'System audio (desktop)';

  @override
  String get enableDiarization => 'Recognize speakers';

  @override
  String get enableDiarizationHint =>
      'Splits text into turns with Speaker 1, Speaker 2, …';

  @override
  String get stopAndProcess => 'Stop & process';

  @override
  String get cancel => 'Cancel';

  @override
  String get save => 'Save';

  @override
  String get delete => 'Delete';

  @override
  String get rename => 'Rename';

  @override
  String get copy => 'Copy';

  @override
  String get copiedToClipboard => 'Copied to clipboard';

  @override
  String get export => 'Export';

  @override
  String get tabTranscript => 'Transcript';

  @override
  String get tabSummaries => 'Summaries';

  @override
  String speakerDefaultLabel(int number) {
    return 'Speaker $number';
  }

  @override
  String get renameSpeakerTitle => 'Rename speaker';

  @override
  String get renameSpeakerHint => 'Enter a name (also updates summaries)';

  @override
  String get reassignTurnTitle => 'Reassign turn to speaker';

  @override
  String get editSegmentTitle => 'Edit segment';

  @override
  String get speakerRenamedNotice =>
      'Speaker updated in transcript and existing summaries';

  @override
  String get styleShort => 'Short';

  @override
  String get styleShortDesc => 'The essence in 2–3 sentences';

  @override
  String get styleKeyPoints => 'Key points';

  @override
  String get styleKeyPointsDesc => 'The main points as a bullet list';

  @override
  String get styleActionItems => 'Action items';

  @override
  String get styleActionItemsDesc =>
      'Tasks, agreements, and deadlines as a checklist';

  @override
  String get styleMinutes => 'Minutes';

  @override
  String get styleMinutesDesc => 'Topics, decisions, and actions';

  @override
  String get stylePlainB1 => 'Plain language';

  @override
  String get stylePlainB1Desc => 'Explained at B1 reading level';

  @override
  String get styleDetailed => 'Detailed';

  @override
  String get styleDetailedDesc => 'By topic, with full details';

  @override
  String get styleCustom => 'Custom prompt';

  @override
  String get styleCustomDesc => 'Write your own instruction';

  @override
  String get customPromptHint =>
      'Describe what the local language model should do…';

  @override
  String get saveAsCustomStyle => 'Save as custom style';

  @override
  String get customStyleNameHint => 'Custom style name';

  @override
  String get generateSummary => 'Generate summary';

  @override
  String get regenerateSummary => 'Regenerate';

  @override
  String get summaryLanguageAuto => 'Same language as recording';

  @override
  String get summaryLanguageLabel => 'Summary language';

  @override
  String get noSummariesYet => 'No summaries for this recording yet.';

  @override
  String get chooseStylePrompt =>
      'Pick a style above to generate a local summary.';

  @override
  String get modelsTitle => 'Local AI Models';

  @override
  String get modelsSubtitle =>
      'Network access is only used when downloading a model. Afterwards Speechie runs 100% offline.';

  @override
  String get importLocalModel =>
      'Import local model file (.bin / .gguf / .onnx)';

  @override
  String get modelStatusInstalled => 'Installed';

  @override
  String get modelStatusNotInstalled => 'Not installed';

  @override
  String get modelDownload => 'Download';

  @override
  String get modelRemove => 'Remove';

  @override
  String get settingsTitle => 'Settings';

  @override
  String get settingsLanguage => 'Interface language';

  @override
  String get settingsTheme => 'Theme';

  @override
  String get themeSystem => 'System';

  @override
  String get themeLight => 'Light';

  @override
  String get themeDark => 'Dark';

  @override
  String get settingsLiveTranscription => 'Live transcription while recording';

  @override
  String get settingsLiveTranscriptionHint =>
      'Off by default (better accuracy & battery). Enable on powerful devices.';

  @override
  String get settingsGpuAcceleration =>
      'GPU acceleration (Metal / Vulkan / CUDA)';

  @override
  String get settingsGpuAccelerationHint =>
      'Automatically falls back to CPU if GPU is unavailable.';

  @override
  String get settingsSecurityTitle => 'Privacy & Security';

  @override
  String get settingsEncryption => 'Local database encryption';

  @override
  String get settingsEncryptionHint =>
      'Optional encryption + biometric or PIN app lock.';

  @override
  String get settingsDeleteAudioOnly => 'Delete audio file only';

  @override
  String get settingsAudioDeletedBadge => 'Audio deleted (text kept)';

  @override
  String get exportMarkdown => 'Markdown (.md)';

  @override
  String get exportText => 'Plain text (.txt)';

  @override
  String get exportPdf => 'PDF document (.pdf)';

  @override
  String get exportDocx => 'Word document (.docx)';

  @override
  String get exportSrt => 'Subtitles (.srt)';

  @override
  String get exportVtt => 'WebVTT (.vtt)';

  @override
  String get exportBackup => 'Local backup (.speechie-backup.zip)';

  @override
  String exportSuccess(String path) {
    return 'Exported to $path';
  }

  @override
  String get nativeCoreStatus => 'Native C++ core';

  @override
  String get statusReady => 'Ready';

  @override
  String get statusProcessing => 'Processing…';
}
