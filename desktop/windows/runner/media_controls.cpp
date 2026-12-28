#include "media_controls.h"

#include <flutter/standard_method_codec.h>
#include <roapi.h>
#include <systemmediatransportcontrolsinterop.h>
#include <winstring.h>

#include <atomic>
#include <string>
#include <variant>

namespace {

namespace media = ABI::Windows::Media;
using Microsoft::WRL::ComPtr;

// Une touche du panneau, de Windows vers le fil principal.
constexpr UINT kMediaButtonMessage = WM_APP + 0x51;

using ButtonHandler = ABI::Windows::Foundation::ITypedEventHandler<
    media::SystemMediaTransportControls*,
    media::SystemMediaTransportControlsButtonPressedEventArgs*>;

// Appelé par Windows sur un fil à lui : poste la touche à la fenêtre.
class ButtonPressed final : public ButtonHandler, public IAgileObject {
 public:
  explicit ButtonPressed(HWND window) : window_(window) {}
  ~ButtonPressed() = default;

  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID iid, void** out) override {
    if (out == nullptr) return E_POINTER;
    if (iid == __uuidof(IUnknown) || iid == __uuidof(ButtonHandler)) {
      *out = static_cast<ButtonHandler*>(this);
    } else if (iid == __uuidof(IAgileObject)) {
      *out = static_cast<IAgileObject*>(this);
    } else {
      *out = nullptr;
      return E_NOINTERFACE;
    }
    AddRef();
    return S_OK;
  }

  ULONG STDMETHODCALLTYPE AddRef() override { return ++references_; }

  ULONG STDMETHODCALLTYPE Release() override {
    const ULONG left = --references_;
    if (left == 0) delete this;
    return left;
  }

  HRESULT STDMETHODCALLTYPE
  Invoke(media::ISystemMediaTransportControls* sender,
         media::ISystemMediaTransportControlsButtonPressedEventArgs* args)
      override {
    if (args == nullptr) return S_OK;
    media::SystemMediaTransportControlsButton button;
    if (SUCCEEDED(args->get_Button(&button))) {
      ::PostMessageW(window_, kMediaButtonMessage, static_cast<WPARAM>(button),
                     0);
    }
    return S_OK;
  }

 private:
  HWND window_;
  std::atomic<ULONG> references_{1};
};

std::wstring Wide(const std::string& text) {
  if (text.empty()) return std::wstring();
  const int bytes = static_cast<int>(text.size());
  const int size =
      ::MultiByteToWideChar(CP_UTF8, 0, text.data(), bytes, nullptr, 0);
  std::wstring wide(static_cast<size_t>(size), L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, text.data(), bytes, wide.data(), size);
  return wide;
}

std::string Text(const flutter::EncodableMap& map, const char* key) {
  const auto it = map.find(flutter::EncodableValue(key));
  if (it == map.end()) return std::string();
  const auto* value = std::get_if<std::string>(&it->second);
  return value == nullptr ? std::string() : *value;
}

boolean Flag(const flutter::EncodableMap& map, const char* key) {
  const auto it = map.find(flutter::EncodableValue(key));
  if (it == map.end()) return 0;
  const auto* value = std::get_if<bool>(&it->second);
  return static_cast<boolean>(value != nullptr && *value);
}

}  // namespace

MediaControls::MediaControls(HWND window, flutter::BinaryMessenger* messenger)
    : window_(window) {
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "alanya/media", &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        if (call.method_name() == "start") {
          result->Success(flutter::EncodableValue(Start()));
        } else if (call.method_name() == "update") {
          const auto* state =
              std::get_if<flutter::EncodableMap>(call.arguments());
          if (state != nullptr) Update(*state);
          result->Success();
        } else {
          result->NotImplemented();
        }
      });
}

MediaControls::~MediaControls() {
  channel_->SetMethodCallHandler(nullptr);
  if (controls_) {
    controls_->remove_ButtonPressed(token_);
    controls_->put_IsEnabled(0);
  }
}

bool MediaControls::Start() {
  if (controls_) return true;
  const std::wstring name = L"Windows.Media.SystemMediaTransportControls";
  HSTRING_HEADER header;
  HSTRING class_name;
  if (FAILED(::WindowsCreateStringReference(
          name.c_str(), static_cast<UINT32>(name.size()), &header,
          &class_name))) {
    return false;
  }
  ComPtr<ISystemMediaTransportControlsInterop> interop;
  if (FAILED(::RoGetActivationFactory(
          class_name, __uuidof(ISystemMediaTransportControlsInterop),
          reinterpret_cast<void**>(interop.GetAddressOf())))) {
    return false;
  }
  ComPtr<media::ISystemMediaTransportControls> controls;
  if (FAILED(interop->GetForWindow(
          window_, __uuidof(media::ISystemMediaTransportControls),
          reinterpret_cast<void**>(controls.GetAddressOf())))) {
    return false;
  }
  auto* handler = new ButtonPressed(window_);
  const HRESULT added = controls->add_ButtonPressed(handler, &token_);
  handler->Release();
  if (FAILED(added)) return false;
  controls->put_IsPlayEnabled(1);
  controls->put_IsPauseEnabled(1);
  controls->put_IsStopEnabled(1);
  // Rien ne joue encore : le panneau reste vide.
  controls->put_IsEnabled(0);
  controls_ = controls;
  return true;
}

void MediaControls::Update(const flutter::EncodableMap& state) {
  if (!controls_) return;
  ComPtr<media::ISystemMediaTransportControlsDisplayUpdater> display;
  if (FAILED(controls_->get_DisplayUpdater(display.GetAddressOf()))) return;
  if (!Flag(state, "active")) {
    display->ClearAll();
    display->Update();
    controls_->put_PlaybackStatus(media::MediaPlaybackStatus_Closed);
    controls_->put_IsEnabled(0);
    return;
  }
  controls_->put_IsEnabled(1);
  controls_->put_IsNextEnabled(Flag(state, "next"));
  controls_->put_IsPreviousEnabled(1);
  controls_->put_PlaybackStatus(Flag(state, "playing")
                                    ? media::MediaPlaybackStatus_Playing
                                    : media::MediaPlaybackStatus_Paused);
  display->put_Type(media::MediaPlaybackType_Music);
  ComPtr<media::IMusicDisplayProperties> music;
  if (SUCCEEDED(display->get_MusicProperties(music.GetAddressOf()))) {
    const std::wstring title = Wide(Text(state, "title"));
    const std::wstring artist = Wide(Text(state, "artist"));
    HSTRING_HEADER header;
    HSTRING value;
    if (SUCCEEDED(::WindowsCreateStringReference(
            title.c_str(), static_cast<UINT32>(title.size()), &header,
            &value))) {
      music->put_Title(value);
    }
    if (SUCCEEDED(::WindowsCreateStringReference(
            artist.c_str(), static_cast<UINT32>(artist.size()), &header,
            &value))) {
      music->put_Artist(value);
    }
  }
  display->Update();
}

bool MediaControls::HandleMessage(UINT message, WPARAM wparam) {
  if (message != kMediaButtonMessage) return false;
  const char* name = nullptr;
  switch (static_cast<media::SystemMediaTransportControlsButton>(wparam)) {
    case media::SystemMediaTransportControlsButton_Play:
      name = "play";
      break;
    case media::SystemMediaTransportControlsButton_Pause:
      name = "pause";
      break;
    case media::SystemMediaTransportControlsButton_Stop:
      name = "stop";
      break;
    case media::SystemMediaTransportControlsButton_Next:
      name = "next";
      break;
    case media::SystemMediaTransportControlsButton_Previous:
      name = "previous";
      break;
    default:
      break;
  }
  if (name != nullptr) {
    channel_->InvokeMethod("button",
                           std::make_unique<flutter::EncodableValue>(name));
  }
  return true;
}
