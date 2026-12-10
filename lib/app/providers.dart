import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/security/app_lock_service.dart';
import '../data/database/speechie_database.dart';
import '../data/repositories/recording_repository.dart';
import '../domain/models/recording.dart';
import '../ffi/speechie_core_bindings.dart';
import '../services/audio/desktop_loopback_service.dart';
import '../services/pipeline/local_ai_pipeline.dart';
import '../services/platform/android_platform_service.dart';
import '../services/storage/audio_retention_service.dart';

/// Persisted user settings for Speechie.
@immutable
class AppSettings {
  const AppSettings({
    this.localeCode = 'nl',
    this.themeMode = ThemeMode.system,
    this.liveTranscription = false,
    this.gpuAcceleration = true,
    this.encryptionEnabled = false,
    this.appLockEnabled = false,
    this.biometricsEnabled = false,
    this.audioRetentionPolicy = AudioRetentionPolicy.keepForever,
    this.selectedProfile = ModelProfileTier.balanced,
    this.onboardingDone = false,
  });

  final String localeCode;
  final ThemeMode themeMode;
  final bool liveTranscription;
  final bool gpuAcceleration;
  final bool encryptionEnabled;
  final bool appLockEnabled;
  final bool biometricsEnabled;
  final AudioRetentionPolicy audioRetentionPolicy;
  final ModelProfileTier selectedProfile;
  final bool onboardingDone;

  AppSettings copyWith({
    String? localeCode,
    ThemeMode? themeMode,
    bool? liveTranscription,
    bool? gpuAcceleration,
    bool? encryptionEnabled,
    bool? appLockEnabled,
    bool? biometricsEnabled,
    AudioRetentionPolicy? audioRetentionPolicy,
    ModelProfileTier? selectedProfile,
    bool? onboardingDone,
  }) {
    return AppSettings(
      localeCode: localeCode ?? this.localeCode,
      themeMode: themeMode ?? this.themeMode,
      liveTranscription: liveTranscription ?? this.liveTranscription,
      gpuAcceleration: gpuAcceleration ?? this.gpuAcceleration,
      encryptionEnabled: encryptionEnabled ?? this.encryptionEnabled,
      appLockEnabled: appLockEnabled ?? this.appLockEnabled,
      biometricsEnabled: biometricsEnabled ?? this.biometricsEnabled,
      audioRetentionPolicy: audioRetentionPolicy ?? this.audioRetentionPolicy,
      selectedProfile: selectedProfile ?? this.selectedProfile,
      onboardingDone: onboardingDone ?? this.onboardingDone,
    );
  }
}

final sharedPreferencesProvider = Provider<SharedPreferences>((ref) {
  throw UnimplementedError('sharedPreferencesProvider must be overridden');
});

final databaseProvider = Provider<SpeechieDatabase>((ref) {
  throw UnimplementedError('databaseProvider must be overridden');
});

final appLockServiceProvider = Provider<AppLockService>((ref) {
  return AppLockService();
});

final recordingRepositoryProvider = Provider<RecordingRepository>((ref) {
  return RecordingRepository(ref.watch(databaseProvider));
});

final nativeBridgeProvider = Provider<SpeechieCoreBridge>((ref) {
  return SpeechieCoreBridge.tryLoad();
});

final androidPlatformServiceProvider = Provider<AndroidPlatformService>((ref) {
  return AndroidPlatformService();
});

final desktopLoopbackServiceProvider = Provider<DesktopLoopbackService>((ref) {
  final service = DesktopLoopbackService();
  ref.onDispose(service.dispose);
  return service;
});

final aiPipelineProvider = Provider<LocalAiPipeline>((ref) {
  return LocalAiPipeline(
    ref.watch(nativeBridgeProvider),
    androidPlatform: ref.watch(androidPlatformServiceProvider),
    desktopLoopback: ref.watch(desktopLoopbackServiceProvider),
  );
});

class AppSettingsNotifier extends Notifier<AppSettings> {
  static const _kLocale = 'locale_code';
  static const _kTheme = 'theme_mode';
  static const _kLive = 'live_transcription';
  static const _kGpu = 'gpu_acceleration';
  static const _kEncrypt = 'encryption_enabled';
  static const _kAppLock = 'app_lock_enabled';
  static const _kBiometrics = 'biometrics_enabled';
  static const _kRetention = 'audio_retention_policy';
  static const _kProfile = 'model_profile';
  static const _kOnboarding = 'onboarding_done';

  @override
  AppSettings build() {
    final prefs = ref.watch(sharedPreferencesProvider);
    final themeStr = prefs.getString(_kTheme) ?? 'system';
    final profileStr =
        prefs.getString(_kProfile) ?? ModelProfileTier.balanced.name;
    return AppSettings(
      localeCode: prefs.getString(_kLocale) ?? 'nl',
      themeMode: ThemeMode.values.firstWhere(
        (m) => m.name == themeStr,
        orElse: () => ThemeMode.system,
      ),
      liveTranscription: prefs.getBool(_kLive) ?? false,
      gpuAcceleration: prefs.getBool(_kGpu) ?? true,
      encryptionEnabled: prefs.getBool(_kEncrypt) ?? false,
      appLockEnabled: prefs.getBool(_kAppLock) ?? false,
      biometricsEnabled: prefs.getBool(_kBiometrics) ?? false,
      audioRetentionPolicy:
          AudioRetentionPolicy.fromName(prefs.getString(_kRetention)),
      selectedProfile: ModelProfileTier.values.firstWhere(
        (p) => p.name == profileStr,
        orElse: () => ModelProfileTier.balanced,
      ),
      onboardingDone: prefs.getBool(_kOnboarding) ?? false,
    );
  }

  Future<void> setLocale(String code) async {
    state = state.copyWith(localeCode: code);
    await ref.read(sharedPreferencesProvider).setString(_kLocale, code);
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    state = state.copyWith(themeMode: mode);
    await ref.read(sharedPreferencesProvider).setString(_kTheme, mode.name);
  }

  Future<void> setLiveTranscription(bool value) async {
    state = state.copyWith(liveTranscription: value);
    await ref.read(sharedPreferencesProvider).setBool(_kLive, value);
  }

  Future<void> setGpuAcceleration(bool value) async {
    state = state.copyWith(gpuAcceleration: value);
    await ref.read(sharedPreferencesProvider).setBool(_kGpu, value);
  }

  Future<void> setEncryptionEnabled(bool value) async {
    state = state.copyWith(encryptionEnabled: value);
    await ref.read(sharedPreferencesProvider).setBool(_kEncrypt, value);
  }

  Future<void> setAppLockEnabled(bool value) async {
    state = state.copyWith(
      appLockEnabled: value,
      biometricsEnabled: value ? state.biometricsEnabled : false,
    );
    final prefs = ref.read(sharedPreferencesProvider);
    await prefs.setBool(_kAppLock, value);
    if (!value) {
      await prefs.setBool(_kBiometrics, false);
    }
  }

  Future<void> setBiometricsEnabled(bool value) async {
    state = state.copyWith(biometricsEnabled: value);
    await ref.read(sharedPreferencesProvider).setBool(_kBiometrics, value);
  }

  Future<void> setAudioRetentionPolicy(AudioRetentionPolicy policy) async {
    state = state.copyWith(audioRetentionPolicy: policy);
    await ref
        .read(sharedPreferencesProvider)
        .setString(_kRetention, policy.name);
  }

  Future<void> setSelectedProfile(ModelProfileTier profile) async {
    state = state.copyWith(selectedProfile: profile);
    await ref.read(sharedPreferencesProvider).setString(_kProfile, profile.name);
  }

  Future<void> completeOnboarding(ModelProfileTier profile) async {
    state = state.copyWith(selectedProfile: profile, onboardingDone: true);
    final prefs = ref.read(sharedPreferencesProvider);
    await prefs.setString(_kProfile, profile.name);
    await prefs.setBool(_kOnboarding, true);
  }
}

final appSettingsProvider = NotifierProvider<AppSettingsNotifier, AppSettings>(
  AppSettingsNotifier.new,
);

/// Tracks whether the current session has been unlocked when app lock is active.
class AppUnlockedNotifier extends Notifier<bool> {
  @override
  bool build() {
    final lockEnabled = ref.read(appSettingsProvider).appLockEnabled;
    return !lockEnabled;
  }

  void unlock() => state = true;
  void lock() => state = false;
}

final appUnlockedProvider = NotifierProvider<AppUnlockedNotifier, bool>(
  AppUnlockedNotifier.new,
);

/// Search & folder filter state for the recordings library.
class LibraryFilter {
  const LibraryFilter({this.folderId, this.searchQuery = ''});
  final String? folderId;
  final String searchQuery;
}

class LibraryFilterNotifier extends Notifier<LibraryFilter> {
  @override
  LibraryFilter build() => const LibraryFilter();

  void setFolder(String? folderId) {
    state = LibraryFilter(folderId: folderId, searchQuery: state.searchQuery);
  }

  void setSearchQuery(String query) {
    state = LibraryFilter(folderId: state.folderId, searchQuery: query);
  }
}

final libraryFilterProvider =
    NotifierProvider<LibraryFilterNotifier, LibraryFilter>(
  LibraryFilterNotifier.new,
);

/// Counter bumped whenever database mutations happen so dependent FutureProviders refresh.
class DataRevisionNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state++;
}

final dataRevisionProvider = NotifierProvider<DataRevisionNotifier, int>(
  DataRevisionNotifier.new,
);

/// Currently selected recording in the desktop split-view.
class SelectedRecordingNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  void select(String? id) => state = id;
}

final selectedRecordingIdProvider =
    NotifierProvider<SelectedRecordingNotifier, String?>(
  SelectedRecordingNotifier.new,
);

final foldersProvider = FutureProvider<List<Folder>>((ref) async {
  ref.watch(dataRevisionProvider);
  return ref.watch(recordingRepositoryProvider).listFolders();
});

final recordingsListProvider = FutureProvider<List<Recording>>((ref) async {
  ref.watch(dataRevisionProvider);
  final filter = ref.watch(libraryFilterProvider);
  return ref.watch(recordingRepositoryProvider).listRecordings(
        folderId: filter.folderId,
        searchQuery: filter.searchQuery,
      );
});

final recordingDetailProvider =
    FutureProvider.family<RecordingDetail?, String>((ref, id) async {
  ref.watch(dataRevisionProvider);
  return ref.watch(recordingRepositoryProvider).getRecordingDetail(id);
});

final customStylesProvider =
    FutureProvider<List<CustomSummaryStyle>>((ref) async {
  ref.watch(dataRevisionProvider);
  return ref.watch(recordingRepositoryProvider).listCustomStyles();
});

final installedModelsProvider =
    FutureProvider<Map<String, String>>((ref) async {
  ref.watch(dataRevisionProvider);
  return ref.watch(recordingRepositoryProvider).listInstalledModelPaths();
});

final audioStorageReportProvider =
    FutureProvider<AudioStorageReport>((ref) async {
  ref.watch(dataRevisionProvider);
  final policy = ref.watch(appSettingsProvider).audioRetentionPolicy;
  return AudioRetentionService.inspectStorage(
    ref.watch(recordingRepositoryProvider),
    policy: policy,
  );
});
