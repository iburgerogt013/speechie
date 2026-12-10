import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_nl.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'l10n/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations? of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations);
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('nl'),
  ];

  /// No description provided for @appName.
  ///
  /// In nl, this message translates to:
  /// **'Speechie'**
  String get appName;

  /// No description provided for @privacyTagline.
  ///
  /// In nl, this message translates to:
  /// **'Volledig lokaal. Geen cloud, geen account, geen tracking.'**
  String get privacyTagline;

  /// No description provided for @privacyPromiseLong.
  ///
  /// In nl, this message translates to:
  /// **'Je stem en je tekst verlaten je apparaat nooit. Alle transcripties, sprekersherkenning en samenvattingen draaien lokaal op je telefoon of computer.'**
  String get privacyPromiseLong;

  /// No description provided for @navLibrary.
  ///
  /// In nl, this message translates to:
  /// **'Opnames'**
  String get navLibrary;

  /// No description provided for @navRecord.
  ///
  /// In nl, this message translates to:
  /// **'Opnemen'**
  String get navRecord;

  /// No description provided for @navModels.
  ///
  /// In nl, this message translates to:
  /// **'Modellen'**
  String get navModels;

  /// No description provided for @navSettings.
  ///
  /// In nl, this message translates to:
  /// **'Instellingen'**
  String get navSettings;

  /// No description provided for @onboardingTitle.
  ///
  /// In nl, this message translates to:
  /// **'Welkom bij Speechie'**
  String get onboardingTitle;

  /// No description provided for @onboardingSubtitle.
  ///
  /// In nl, this message translates to:
  /// **'Spraak naar tekst en slimme samenvattingen, 100% privé op je eigen apparaat.'**
  String get onboardingSubtitle;

  /// No description provided for @onboardingChooseProfile.
  ///
  /// In nl, this message translates to:
  /// **'Kies een lokaal modelprofiel'**
  String get onboardingChooseProfile;

  /// No description provided for @onboardingSkip.
  ///
  /// In nl, this message translates to:
  /// **'Later instellen (air-gapped / eigen modellen)'**
  String get onboardingSkip;

  /// No description provided for @onboardingContinue.
  ///
  /// In nl, this message translates to:
  /// **'Verder naar Speechie'**
  String get onboardingContinue;

  /// No description provided for @profileLight.
  ///
  /// In nl, this message translates to:
  /// **'Licht'**
  String get profileLight;

  /// No description provided for @profileLightDesc.
  ///
  /// In nl, this message translates to:
  /// **'Snel en zuinig voor telefoons en oudere laptops (~1,2 GB)'**
  String get profileLightDesc;

  /// No description provided for @profileBalanced.
  ///
  /// In nl, this message translates to:
  /// **'Gebalanceerd'**
  String get profileBalanced;

  /// No description provided for @profileBalancedDesc.
  ///
  /// In nl, this message translates to:
  /// **'Beste balans tussen snelheid en kwaliteit (~2,5 GB)'**
  String get profileBalancedDesc;

  /// No description provided for @profileQuality.
  ///
  /// In nl, this message translates to:
  /// **'Hoge kwaliteit'**
  String get profileQuality;

  /// No description provided for @profileQualityDesc.
  ///
  /// In nl, this message translates to:
  /// **'Hoogste nauwkeurigheid voor desktop en krachtige laptops (~5,6 GB)'**
  String get profileQualityDesc;

  /// No description provided for @searchHint.
  ///
  /// In nl, this message translates to:
  /// **'Zoek in opnames, transcripties en samenvattingen…'**
  String get searchHint;

  /// No description provided for @emptyLibraryTitle.
  ///
  /// In nl, this message translates to:
  /// **'Nog geen opnames'**
  String get emptyLibraryTitle;

  /// No description provided for @emptyLibrarySubtitle.
  ///
  /// In nl, this message translates to:
  /// **'Neem direct spraak op, importeer een audiobestand of sleep een bestand in dit venster.'**
  String get emptyLibrarySubtitle;

  /// No description provided for @actionRecord.
  ///
  /// In nl, this message translates to:
  /// **'Opnemen'**
  String get actionRecord;

  /// No description provided for @actionImport.
  ///
  /// In nl, this message translates to:
  /// **'Bestand importeren'**
  String get actionImport;

  /// No description provided for @actionNewDemo.
  ///
  /// In nl, this message translates to:
  /// **'Voorbeeldgesprek toevoegen'**
  String get actionNewDemo;

  /// No description provided for @dropAudioHere.
  ///
  /// In nl, this message translates to:
  /// **'Laat los om audio te importeren'**
  String get dropAudioHere;

  /// No description provided for @allRecordings.
  ///
  /// In nl, this message translates to:
  /// **'Alle opnames'**
  String get allRecordings;

  /// No description provided for @folders.
  ///
  /// In nl, this message translates to:
  /// **'Mappen'**
  String get folders;

  /// No description provided for @newFolder.
  ///
  /// In nl, this message translates to:
  /// **'Nieuwe map'**
  String get newFolder;

  /// No description provided for @folderNameHint.
  ///
  /// In nl, this message translates to:
  /// **'Naam van de map'**
  String get folderNameHint;

  /// No description provided for @recordingInProgress.
  ///
  /// In nl, this message translates to:
  /// **'Opname loopt…'**
  String get recordingInProgress;

  /// No description provided for @recordingPaused.
  ///
  /// In nl, this message translates to:
  /// **'Gepauzeerd'**
  String get recordingPaused;

  /// No description provided for @recordingReady.
  ///
  /// In nl, this message translates to:
  /// **'Klaar om op te nemen'**
  String get recordingReady;

  /// No description provided for @recordSourceMic.
  ///
  /// In nl, this message translates to:
  /// **'Microfoon'**
  String get recordSourceMic;

  /// No description provided for @recordSourceSystem.
  ///
  /// In nl, this message translates to:
  /// **'Systeemgeluid (desktop)'**
  String get recordSourceSystem;

  /// No description provided for @enableDiarization.
  ///
  /// In nl, this message translates to:
  /// **'Sprekers herkennen'**
  String get enableDiarization;

  /// No description provided for @enableDiarizationHint.
  ///
  /// In nl, this message translates to:
  /// **'Verdeelt de tekst in beurten met Spreker 1, Spreker 2, …'**
  String get enableDiarizationHint;

  /// No description provided for @stopAndProcess.
  ///
  /// In nl, this message translates to:
  /// **'Stoppen en verwerken'**
  String get stopAndProcess;

  /// No description provided for @cancel.
  ///
  /// In nl, this message translates to:
  /// **'Annuleren'**
  String get cancel;

  /// No description provided for @save.
  ///
  /// In nl, this message translates to:
  /// **'Opslaan'**
  String get save;

  /// No description provided for @delete.
  ///
  /// In nl, this message translates to:
  /// **'Verwijderen'**
  String get delete;

  /// No description provided for @rename.
  ///
  /// In nl, this message translates to:
  /// **'Hernoemen'**
  String get rename;

  /// No description provided for @copy.
  ///
  /// In nl, this message translates to:
  /// **'Kopiëren'**
  String get copy;

  /// No description provided for @copiedToClipboard.
  ///
  /// In nl, this message translates to:
  /// **'Gekopieerd naar klembord'**
  String get copiedToClipboard;

  /// No description provided for @export.
  ///
  /// In nl, this message translates to:
  /// **'Exporteren'**
  String get export;

  /// No description provided for @tabTranscript.
  ///
  /// In nl, this message translates to:
  /// **'Transcriptie'**
  String get tabTranscript;

  /// No description provided for @tabSummaries.
  ///
  /// In nl, this message translates to:
  /// **'Samenvattingen'**
  String get tabSummaries;

  /// No description provided for @speakerDefaultLabel.
  ///
  /// In nl, this message translates to:
  /// **'Spreker {number}'**
  String speakerDefaultLabel(int number);

  /// No description provided for @renameSpeakerTitle.
  ///
  /// In nl, this message translates to:
  /// **'Spreker hernoemen'**
  String get renameSpeakerTitle;

  /// No description provided for @renameSpeakerHint.
  ///
  /// In nl, this message translates to:
  /// **'Voer een naam in (komt ook in de samenvattingen)'**
  String get renameSpeakerHint;

  /// No description provided for @reassignTurnTitle.
  ///
  /// In nl, this message translates to:
  /// **'Beurt toewijzen aan spreker'**
  String get reassignTurnTitle;

  /// No description provided for @editSegmentTitle.
  ///
  /// In nl, this message translates to:
  /// **'Segment bewerken'**
  String get editSegmentTitle;

  /// No description provided for @speakerRenamedNotice.
  ///
  /// In nl, this message translates to:
  /// **'Spreker bijgewerkt in transcriptie en bestaande samenvattingen'**
  String get speakerRenamedNotice;

  /// No description provided for @styleShort.
  ///
  /// In nl, this message translates to:
  /// **'Kort'**
  String get styleShort;

  /// No description provided for @styleShortDesc.
  ///
  /// In nl, this message translates to:
  /// **'De kern in 2–3 zinnen'**
  String get styleShortDesc;

  /// No description provided for @styleKeyPoints.
  ///
  /// In nl, this message translates to:
  /// **'Kernpunten'**
  String get styleKeyPoints;

  /// No description provided for @styleKeyPointsDesc.
  ///
  /// In nl, this message translates to:
  /// **'De belangrijkste punten als lijst'**
  String get styleKeyPointsDesc;

  /// No description provided for @styleActionItems.
  ///
  /// In nl, this message translates to:
  /// **'Actiepunten'**
  String get styleActionItems;

  /// No description provided for @styleActionItemsDesc.
  ///
  /// In nl, this message translates to:
  /// **'Taken, afspraken en deadlines als checklist'**
  String get styleActionItemsDesc;

  /// No description provided for @styleMinutes.
  ///
  /// In nl, this message translates to:
  /// **'Notulen'**
  String get styleMinutes;

  /// No description provided for @styleMinutesDesc.
  ///
  /// In nl, this message translates to:
  /// **'Onderwerpen, besluiten en acties'**
  String get styleMinutesDesc;

  /// No description provided for @stylePlainB1.
  ///
  /// In nl, this message translates to:
  /// **'Eenvoudige taal'**
  String get stylePlainB1;

  /// No description provided for @stylePlainB1Desc.
  ///
  /// In nl, this message translates to:
  /// **'Uitgelegd op B1-niveau'**
  String get stylePlainB1Desc;

  /// No description provided for @styleDetailed.
  ///
  /// In nl, this message translates to:
  /// **'Uitgebreid'**
  String get styleDetailed;

  /// No description provided for @styleDetailedDesc.
  ///
  /// In nl, this message translates to:
  /// **'Per onderwerp, met details'**
  String get styleDetailedDesc;

  /// No description provided for @styleCustom.
  ///
  /// In nl, this message translates to:
  /// **'Eigen opdracht'**
  String get styleCustom;

  /// No description provided for @styleCustomDesc.
  ///
  /// In nl, this message translates to:
  /// **'Je schrijft zelf wat er moet gebeuren'**
  String get styleCustomDesc;

  /// No description provided for @customPromptHint.
  ///
  /// In nl, this message translates to:
  /// **'Beschrijf wat het lokale taalmodel met de tekst moet doen…'**
  String get customPromptHint;

  /// No description provided for @saveAsCustomStyle.
  ///
  /// In nl, this message translates to:
  /// **'Opslaan als eigen stijl'**
  String get saveAsCustomStyle;

  /// No description provided for @customStyleNameHint.
  ///
  /// In nl, this message translates to:
  /// **'Naam voor eigen stijl'**
  String get customStyleNameHint;

  /// No description provided for @generateSummary.
  ///
  /// In nl, this message translates to:
  /// **'Samenvatting maken'**
  String get generateSummary;

  /// No description provided for @regenerateSummary.
  ///
  /// In nl, this message translates to:
  /// **'Opnieuw genereren'**
  String get regenerateSummary;

  /// No description provided for @summaryLanguageAuto.
  ///
  /// In nl, this message translates to:
  /// **'Zelfde taal als opname'**
  String get summaryLanguageAuto;

  /// No description provided for @summaryLanguageLabel.
  ///
  /// In nl, this message translates to:
  /// **'Taal van samenvatting'**
  String get summaryLanguageLabel;

  /// No description provided for @noSummariesYet.
  ///
  /// In nl, this message translates to:
  /// **'Nog geen samenvattingen voor deze opname.'**
  String get noSummariesYet;

  /// No description provided for @chooseStylePrompt.
  ///
  /// In nl, this message translates to:
  /// **'Kies een stijl hierboven om lokaal een samenvatting te maken.'**
  String get chooseStylePrompt;

  /// No description provided for @modelsTitle.
  ///
  /// In nl, this message translates to:
  /// **'Lokale AI-modellen'**
  String get modelsTitle;

  /// No description provided for @modelsSubtitle.
  ///
  /// In nl, this message translates to:
  /// **'Alleen bij het downloaden van een model wordt verbinding gemaakt. Daarna werkt Speechie 100% offline.'**
  String get modelsSubtitle;

  /// No description provided for @importLocalModel.
  ///
  /// In nl, this message translates to:
  /// **'Lokaal modelbestand importeren (.bin / .gguf / .onnx)'**
  String get importLocalModel;

  /// No description provided for @modelStatusInstalled.
  ///
  /// In nl, this message translates to:
  /// **'Geïnstalleerd'**
  String get modelStatusInstalled;

  /// No description provided for @modelStatusNotInstalled.
  ///
  /// In nl, this message translates to:
  /// **'Niet geïnstalleerd'**
  String get modelStatusNotInstalled;

  /// No description provided for @modelDownload.
  ///
  /// In nl, this message translates to:
  /// **'Downloaden'**
  String get modelDownload;

  /// No description provided for @modelRemove.
  ///
  /// In nl, this message translates to:
  /// **'Verwijderen'**
  String get modelRemove;

  /// No description provided for @settingsTitle.
  ///
  /// In nl, this message translates to:
  /// **'Instellingen'**
  String get settingsTitle;

  /// No description provided for @settingsLanguage.
  ///
  /// In nl, this message translates to:
  /// **'Interfacetaal'**
  String get settingsLanguage;

  /// No description provided for @settingsTheme.
  ///
  /// In nl, this message translates to:
  /// **'Thema'**
  String get settingsTheme;

  /// No description provided for @themeSystem.
  ///
  /// In nl, this message translates to:
  /// **'Systeem'**
  String get themeSystem;

  /// No description provided for @themeLight.
  ///
  /// In nl, this message translates to:
  /// **'Licht'**
  String get themeLight;

  /// No description provided for @themeDark.
  ///
  /// In nl, this message translates to:
  /// **'Donker'**
  String get themeDark;

  /// No description provided for @settingsLiveTranscription.
  ///
  /// In nl, this message translates to:
  /// **'Live-transcriptie tijdens opnemen'**
  String get settingsLiveTranscription;

  /// No description provided for @settingsLiveTranscriptionHint.
  ///
  /// In nl, this message translates to:
  /// **'Standaard uit (zuiniger & nauwkeuriger). Zet aan op krachtige apparaten.'**
  String get settingsLiveTranscriptionHint;

  /// No description provided for @settingsGpuAcceleration.
  ///
  /// In nl, this message translates to:
  /// **'GPU-versnelling (Metal / Vulkan / CUDA)'**
  String get settingsGpuAcceleration;

  /// No description provided for @settingsGpuAccelerationHint.
  ///
  /// In nl, this message translates to:
  /// **'Automatische terugval naar CPU als GPU niet beschikbaar is.'**
  String get settingsGpuAccelerationHint;

  /// No description provided for @settingsSecurityTitle.
  ///
  /// In nl, this message translates to:
  /// **'Privacy & Beveiliging'**
  String get settingsSecurityTitle;

  /// No description provided for @settingsEncryption.
  ///
  /// In nl, this message translates to:
  /// **'Lokale database-versleuteling'**
  String get settingsEncryption;

  /// No description provided for @settingsEncryptionHint.
  ///
  /// In nl, this message translates to:
  /// **'Optionele versleuteling + app-vergrendeling met biometrie of PIN.'**
  String get settingsEncryptionHint;

  /// No description provided for @settingsDeleteAudioOnly.
  ///
  /// In nl, this message translates to:
  /// **'Alleen audiobestand verwijderen'**
  String get settingsDeleteAudioOnly;

  /// No description provided for @settingsAudioDeletedBadge.
  ///
  /// In nl, this message translates to:
  /// **'Audio verwijderd (tekst bewaard)'**
  String get settingsAudioDeletedBadge;

  /// No description provided for @exportMarkdown.
  ///
  /// In nl, this message translates to:
  /// **'Markdown (.md)'**
  String get exportMarkdown;

  /// No description provided for @exportText.
  ///
  /// In nl, this message translates to:
  /// **'Platte tekst (.txt)'**
  String get exportText;

  /// No description provided for @exportPdf.
  ///
  /// In nl, this message translates to:
  /// **'PDF-document (.pdf)'**
  String get exportPdf;

  /// No description provided for @exportDocx.
  ///
  /// In nl, this message translates to:
  /// **'Word-document (.docx)'**
  String get exportDocx;

  /// No description provided for @exportSrt.
  ///
  /// In nl, this message translates to:
  /// **'Ondertiteling (.srt)'**
  String get exportSrt;

  /// No description provided for @exportVtt.
  ///
  /// In nl, this message translates to:
  /// **'WebVTT (.vtt)'**
  String get exportVtt;

  /// No description provided for @exportBackup.
  ///
  /// In nl, this message translates to:
  /// **'Lokale back-up (.speechie-backup.zip)'**
  String get exportBackup;

  /// No description provided for @exportSuccess.
  ///
  /// In nl, this message translates to:
  /// **'Geëxporteerd naar {path}'**
  String exportSuccess(String path);

  /// No description provided for @nativeCoreStatus.
  ///
  /// In nl, this message translates to:
  /// **'Native C++ core'**
  String get nativeCoreStatus;

  /// No description provided for @statusReady.
  ///
  /// In nl, this message translates to:
  /// **'Klaar'**
  String get statusReady;

  /// No description provided for @statusProcessing.
  ///
  /// In nl, this message translates to:
  /// **'Verwerken…'**
  String get statusProcessing;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en', 'nl'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'nl':
      return AppLocalizationsNl();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
