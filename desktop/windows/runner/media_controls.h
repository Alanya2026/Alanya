#ifndef RUNNER_MEDIA_CONTROLS_H_
#define RUNNER_MEDIA_CONTROLS_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>
#include <windows.media.h>
#include <wrl/client.h>

#include <memory>

// Les touches multimédias du clavier et le panneau de lecture de Windows
// (28/12/2026) : relie SystemMediaTransportControls au lecteur de musique du
// coffre (desktop/lib/core/media_controls.dart), canal « alanya/media ».
class MediaControls {
 public:
  MediaControls(HWND window, flutter::BinaryMessenger* messenger);
  ~MediaControls();

  MediaControls(const MediaControls&) = delete;
  MediaControls& operator=(const MediaControls&) = delete;

  // Une touche, renvoyée par Windows sur un autre fil d'exécution puis postée
  // à la fenêtre. Vrai si ce message était pour nous.
  bool HandleMessage(UINT message, WPARAM wparam);

 private:
  bool Start();
  void Update(const flutter::EncodableMap& state);

  HWND window_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  Microsoft::WRL::ComPtr<ABI::Windows::Media::ISystemMediaTransportControls>
      controls_;
  EventRegistrationToken token_{};
};

#endif  // RUNNER_MEDIA_CONTROLS_H_
