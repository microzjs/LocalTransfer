#ifndef RUNNER_BLUETOOTH_CHANNEL_H_
#define RUNNER_BLUETOOTH_CHANNEL_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <windows.h>

#include <atomic>
#include <functional>
#include <memory>
#include <mutex>
#include <queue>
#include <string>
#include <thread>

constexpr UINT kWmBtDispatch = WM_APP + 101;

class BluetoothChannel {
 public:
  BluetoothChannel(flutter::BinaryMessenger* messenger, HWND hwnd);
  ~BluetoothChannel();

  // Must be called from FlutterWindow::MessageHandler when msg == kWmBtDispatch
  void ProcessUiCallbacks();

  void StopServer();

 private:
  void HandleMethodCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  void PostToUi(std::function<void()> task);
  bool StartServer(const std::string& save_dir);
  void AcceptLoop();
  void HandleIncomingClient(uintptr_t client_socket);

  flutter::EncodableMap SendTextSync(const std::string& address,
                                     const std::string& sender_name,
                                     const std::string& text,
                                     bool open_with_app);
  flutter::EncodableMap SendFileSync(const std::string& address,
                                     const std::string& sender_name,
                                     const std::string& file_path,
                                     const std::string& file_name,
                                     const std::string& sha256);

  HWND hwnd_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;

  std::mutex ui_mutex_;
  std::queue<std::function<void()>> ui_tasks_;

  std::atomic<bool> server_running_{false};
  uintptr_t listen_socket_{~uintptr_t(0)};
  std::thread accept_thread_;
  std::string save_dir_;
  bool wsa_initialized_{false};
};

#endif  // RUNNER_BLUETOOTH_CHANNEL_H_
