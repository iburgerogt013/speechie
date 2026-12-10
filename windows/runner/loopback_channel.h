#ifndef RUNNER_LOOPBACK_CHANNEL_H_
#define RUNNER_LOOPBACK_CHANNEL_H_

#include <flutter/binary_messenger.h>

// Registers the `org.speechie.speechie/desktop_audio` Flutter MethodChannel
// backed by Windows WASAPI Loopback (IMMDeviceEnumerator + IAudioClient with
// AUDCLNT_STREAMFLAGS_LOOPBACK) writing standard 16 kHz mono PCM16 WAV files.
void RegisterSpeechieDesktopAudioChannel(flutter::BinaryMessenger* messenger);

// Stops any active loopback capture and releases the channel registration.
void UnregisterSpeechieDesktopAudioChannel();

#endif  // RUNNER_LOOPBACK_CHANNEL_H_
