#include <winsock2.h>
#include <ws2bth.h>
#include <windows.h>
#include <bluetoothapis.h>
#include <shellapi.h>

#include "bluetooth_channel.h"

#include <cstdint>
#include <cstdio>
#include <filesystem>
#include <fstream>
#include <sstream>
#include <vector>

namespace {

// UUID: 7b4e9c20-3a1f-4d8a-9b6c-1e5f2a8d4c30
const GUID kLocalTransferBtUuid = {
    0x7b4e9c20,
    0x3a1f,
    0x4d8a,
    {0x9b, 0x6c, 0x1e, 0x5f, 0x2a, 0x8d, 0x4c, 0x30}};

std::string WideToUtf8(const std::wstring& w) {
  if (w.empty()) return {};
  int sz = WideCharToMultiByte(CP_UTF8, 0, w.c_str(), -1, nullptr, 0, nullptr, nullptr);
  if (sz <= 1) return {};
  std::string out(sz - 1, '\0');
  WideCharToMultiByte(CP_UTF8, 0, w.c_str(), -1, out.data(), sz, nullptr, nullptr);
  return out;
}

std::wstring Utf8ToWide(const std::string& s) {
  if (s.empty()) return {};
  int sz = MultiByteToWideChar(CP_UTF8, 0, s.c_str(), -1, nullptr, 0);
  if (sz <= 1) return {};
  std::wstring out(sz - 1, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, s.c_str(), -1, out.data(), sz);
  return out;
}

std::string FormatBtAddr(BTH_ADDR addr) {
  char buf[32];
  std::snprintf(buf, sizeof(buf), "%02X:%02X:%02X:%02X:%02X:%02X",
                static_cast<unsigned>((addr >> 40) & 0xFF),
                static_cast<unsigned>((addr >> 32) & 0xFF),
                static_cast<unsigned>((addr >> 24) & 0xFF),
                static_cast<unsigned>((addr >> 16) & 0xFF),
                static_cast<unsigned>((addr >> 8) & 0xFF),
                static_cast<unsigned>(addr & 0xFF));
  return std::string(buf);
}

bool ParseBtAddr(const std::string& mac, BTH_ADDR* out) {
  unsigned int b[6] = {};
  if (sscanf_s(mac.c_str(), "%x:%x:%x:%x:%x:%x",
               &b[0], &b[1], &b[2], &b[3], &b[4], &b[5]) != 6) {
    return false;
  }
  BTH_ADDR val = 0;
  for (int i = 0; i < 6; ++i) {
    val = (val << 8) | static_cast<BTH_ADDR>(b[i] & 0xFF);
  }
  *out = val;
  return true;
}

std::string JsonEscape(const std::string& s) {
  std::string out;
  out.reserve(s.size() + 16);
  for (unsigned char c : s) {
    switch (c) {
      case '"': out += "\\\""; break;
      case '\\': out += "\\\\"; break;
      case '\b': out += "\\b"; break;
      case '\f': out += "\\f"; break;
      case '\n': out += "\\n"; break;
      case '\r': out += "\\r"; break;
      case '\t': out += "\\t"; break;
      default:
        if (c < 0x20) {
          char hex[8];
          std::snprintf(hex, sizeof(hex), "\\u%04x", c);
          out += hex;
        } else {
          out.push_back(static_cast<char>(c));
        }
    }
  }
  return out;
}

// Minimal UTF-8 JSON string/number field extractor for our simple protocol headers
std::string ExtractJsonString(const std::string& json, const std::string& key) {
  std::string token = "\"" + key + "\"";
  size_t pos = json.find(token);
  if (pos == std::string::npos) return {};
  pos = json.find(':', pos + token.size());
  if (pos == std::string::npos) return {};
  pos = json.find('"', pos + 1);
  if (pos == std::string::npos) return {};
  ++pos;
  std::string out;
  while (pos < json.size()) {
    char c = json[pos++];
    if (c == '"') break;
    if (c == '\\' && pos < json.size()) {
      char esc = json[pos++];
      switch (esc) {
        case '"': out.push_back('"'); break;
        case '\\': out.push_back('\\'); break;
        case '/': out.push_back('/'); break;
        case 'n': out.push_back('\n'); break;
        case 'r': out.push_back('\r'); break;
        case 't': out.push_back('\t'); break;
        case 'b': out.push_back('\b'); break;
        case 'f': out.push_back('\f'); break;
        case 'u':
          if (pos + 4 <= json.size()) {
            unsigned int code = 0;
            sscanf_s(json.substr(pos, 4).c_str(), "%x", &code);
            pos += 4;
            if (code < 0x80) {
              out.push_back(static_cast<char>(code));
            } else if (code < 0x800) {
              out.push_back(static_cast<char>(0xC0 | (code >> 6)));
              out.push_back(static_cast<char>(0x80 | (code & 0x3F)));
            } else {
              out.push_back(static_cast<char>(0xE0 | (code >> 12)));
              out.push_back(static_cast<char>(0x80 | ((code >> 6) & 0x3F)));
              out.push_back(static_cast<char>(0x80 | (code & 0x3F)));
            }
          }
          break;
        default: out.push_back(esc); break;
      }
    } else {
      out.push_back(c);
    }
  }
  return out;
}

int64_t ExtractJsonInt(const std::string& json, const std::string& key) {
  std::string token = "\"" + key + "\"";
  size_t pos = json.find(token);
  if (pos == std::string::npos) return 0;
  pos = json.find(':', pos + token.size());
  if (pos == std::string::npos) return 0;
  ++pos;
  while (pos < json.size() && (json[pos] == ' ' || json[pos] == '\t')) ++pos;
  return std::strtoll(json.c_str() + pos, nullptr, 10);
}

bool SendAll(SOCKET s, const char* data, size_t len) {
  size_t sent = 0;
  while (sent < len) {
    int n = send(s, data + sent, static_cast<int>(len - sent), 0);
    if (n <= 0) return false;
    sent += static_cast<size_t>(n);
  }
  return true;
}

bool RecvAll(SOCKET s, char* data, size_t len) {
  size_t got = 0;
  while (got < len) {
    int n = recv(s, data + got, static_cast<int>(len - got), 0);
    if (n <= 0) return false;
    got += static_cast<size_t>(n);
  }
  return true;
}

bool WriteFrame(SOCKET s, const std::string& json) {
  uint32_t len = static_cast<uint32_t>(json.size());
  uint8_t be[4] = {
      static_cast<uint8_t>((len >> 24) & 0xFF),
      static_cast<uint8_t>((len >> 16) & 0xFF),
      static_cast<uint8_t>((len >> 8) & 0xFF),
      static_cast<uint8_t>(len & 0xFF)};
  return SendAll(s, reinterpret_cast<const char*>(be), 4) &&
         SendAll(s, json.data(), json.size());
}

bool ReadFrame(SOCKET s, std::string* out, uint32_t max_len = 1024 * 1024) {
  uint8_t be[4] = {};
  if (!RecvAll(s, reinterpret_cast<char*>(be), 4)) return false;
  uint32_t len = (static_cast<uint32_t>(be[0]) << 24) |
                 (static_cast<uint32_t>(be[1]) << 16) |
                 (static_cast<uint32_t>(be[2]) << 8) |
                 static_cast<uint32_t>(be[3]);
  if (len == 0 || len > max_len) return false;
  out->resize(len);
  return RecvAll(s, out->data(), len);
}

std::filesystem::path ResolveUniquePath(const std::filesystem::path& dir,
                                        const std::string& raw_name) {
  std::string safe = raw_name;
  for (char& c : safe) {
    if (c == '\\' || c == '/' || c == ':' || c == '*' || c == '?' ||
        c == '"' || c == '<' || c == '>' || c == '|') {
      c = '_';
    }
  }
  std::filesystem::path p = dir / Utf8ToWide(safe);
  if (!std::filesystem::exists(p)) return p;
  auto stem = p.stem().wstring();
  auto ext = p.extension().wstring();
  for (int i = 1; i < 10000; ++i) {
    auto cand = dir / (stem + L" (" + std::to_wstring(i) + L")" + ext);
    if (!std::filesystem::exists(cand)) return cand;
  }
  return p;
}

std::string GetStringArg(const flutter::EncodableMap& args, const char* key) {
  auto it = args.find(flutter::EncodableValue(key));
  if (it != args.end() && std::holds_alternative<std::string>(it->second)) {
    return std::get<std::string>(it->second);
  }
  return {};
}

}  // namespace

BluetoothChannel::BluetoothChannel(flutter::BinaryMessenger* messenger, HWND hwnd)
    : hwnd_(hwnd) {
  WSADATA wsa = {};
  if (WSAStartup(MAKEWORD(2, 2), &wsa) == 0) {
    wsa_initialized_ = true;
  }

  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "com.localtransfer/bluetooth",
      &flutter::StandardMethodCodec::GetInstance());

  channel_->SetMethodCallHandler(
      [this](const auto& call, auto result) {
        HandleMethodCall(call, std::move(result));
      });
}

BluetoothChannel::~BluetoothChannel() {
  StopServer();
  if (wsa_initialized_) {
    WSACleanup();
    wsa_initialized_ = false;
  }
}

void BluetoothChannel::PostToUi(std::function<void()> task) {
  {
    std::lock_guard<std::mutex> lock(ui_mutex_);
    ui_tasks_.push(std::move(task));
  }
  if (hwnd_) {
    PostMessage(hwnd_, kWmBtDispatch, 0, 0);
  }
}

void BluetoothChannel::ProcessUiCallbacks() {
  std::queue<std::function<void()>> local;
  {
    std::lock_guard<std::mutex> lock(ui_mutex_);
    std::swap(local, ui_tasks_);
  }
  while (!local.empty()) {
    local.front()();
    local.pop();
  }
}

void BluetoothChannel::HandleMethodCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const auto& method = call.method_name();

  if (method == "isAvailable") {
    BLUETOOTH_FIND_RADIO_PARAMS params = {sizeof(BLUETOOTH_FIND_RADIO_PARAMS)};
    HANDLE radio = nullptr;
    HBLUETOOTH_RADIO_FIND hFind = BluetoothFindFirstRadio(&params, &radio);
    bool available = (hFind != nullptr);
    if (radio) CloseHandle(radio);
    if (hFind) BluetoothFindRadioClose(hFind);
    result->Success(flutter::EncodableValue(available));
    return;
  }

  if (method == "getLocalBluetoothInfo") {
    BLUETOOTH_FIND_RADIO_PARAMS params = {sizeof(BLUETOOTH_FIND_RADIO_PARAMS)};
    HANDLE radio = nullptr;
    HBLUETOOTH_RADIO_FIND hFind = BluetoothFindFirstRadio(&params, &radio);
    flutter::EncodableMap info;
    if (hFind && radio) {
      BLUETOOTH_RADIO_INFO rinfo = {};
      rinfo.dwSize = sizeof(rinfo);
      std::string name;
      if (BluetoothGetRadioInfo(radio, &rinfo) == ERROR_SUCCESS) {
        name = WideToUtf8(rinfo.szName);
      }
      bool disc = BluetoothIsDiscoverable(radio) == TRUE;
      info[flutter::EncodableValue("enabled")] = flutter::EncodableValue(true);
      info[flutter::EncodableValue("name")] = flutter::EncodableValue(name);
      info[flutter::EncodableValue("discoverable")] = flutter::EncodableValue(disc);
      CloseHandle(radio);
      BluetoothFindRadioClose(hFind);
    } else {
      info[flutter::EncodableValue("enabled")] = flutter::EncodableValue(false);
      info[flutter::EncodableValue("name")] = flutter::EncodableValue("");
      info[flutter::EncodableValue("discoverable")] = flutter::EncodableValue(false);
    }
    result->Success(flutter::EncodableValue(info));
    return;
  }

  if (method == "makeDiscoverable") {
    BLUETOOTH_FIND_RADIO_PARAMS params = {sizeof(BLUETOOTH_FIND_RADIO_PARAMS)};
    HANDLE radio = nullptr;
    HBLUETOOTH_RADIO_FIND hFind = BluetoothFindFirstRadio(&params, &radio);
    bool ok = false;
    if (hFind && radio) {
      BluetoothEnableIncomingConnections(radio, TRUE);
      ok = BluetoothEnableDiscovery(radio, TRUE) == TRUE;
      CloseHandle(radio);
      BluetoothFindRadioClose(hFind);
    }
    result->Success(flutter::EncodableValue(ok));
    return;
  }

  if (method == "startDiscovery") {
    result->Success(flutter::EncodableValue(true));
    std::thread([this]() {
      BLUETOOTH_DEVICE_SEARCH_PARAMS sp = {};
      sp.dwSize = sizeof(sp);
      sp.fReturnAuthenticated = TRUE;
      sp.fReturnRemembered = TRUE;
      sp.fReturnConnected = TRUE;
      sp.fReturnUnknown = TRUE;
      sp.fIssueInquiry = TRUE;
      sp.cTimeoutMultiplier = 4;  // ~5 seconds inquiry

      BLUETOOTH_DEVICE_INFO info = {};
      info.dwSize = sizeof(info);
      HBLUETOOTH_DEVICE_FIND hFind = BluetoothFindFirstDevice(&sp, &info);
      if (hFind) {
        do {
          std::string name = WideToUtf8(info.szName);
          std::string addr = FormatBtAddr(info.Address.ullLong);
          bool bonded = info.fAuthenticated == TRUE;
          if (name.empty()) name = addr;
          PostToUi([this, name, addr, bonded]() {
            flutter::EncodableMap payload;
            payload[flutter::EncodableValue("name")] = flutter::EncodableValue(name);
            payload[flutter::EncodableValue("address")] = flutter::EncodableValue(addr);
            payload[flutter::EncodableValue("bonded")] = flutter::EncodableValue(bonded);
            channel_->InvokeMethod("onBtDeviceFound",
                                   std::make_unique<flutter::EncodableValue>(payload));
          });
        } while (BluetoothFindNextDevice(hFind, &info));
        BluetoothFindDeviceClose(hFind);
      }
      PostToUi([this]() {
        channel_->InvokeMethod("onBtDiscoveryFinished", nullptr);
      });
    }).detach();
    return;
  }

  if (method == "stopDiscovery") {
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "pairDevice") {
    ShellExecuteW(nullptr, L"open", L"ms-settings:bluetooth", nullptr, nullptr, SW_SHOWNORMAL);
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "requestPermission") {
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "openBluetoothSettings") {
    ShellExecuteW(nullptr, L"open", L"ms-settings:bluetooth", nullptr, nullptr, SW_SHOWNORMAL);
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "getPairedDevices") {
    flutter::EncodableList list;
    BLUETOOTH_DEVICE_SEARCH_PARAMS sp = {};
    sp.dwSize = sizeof(sp);
    sp.fReturnAuthenticated = TRUE;
    sp.fReturnRemembered = TRUE;
    sp.fReturnConnected = TRUE;
    sp.fReturnUnknown = FALSE;
    sp.fIssueInquiry = FALSE;

    BLUETOOTH_DEVICE_INFO info = {};
    info.dwSize = sizeof(info);
    HBLUETOOTH_DEVICE_FIND hFind = BluetoothFindFirstDevice(&sp, &info);
    if (hFind) {
      do {
        flutter::EncodableMap item;
        std::string name = WideToUtf8(info.szName);
        std::string addr = FormatBtAddr(info.Address.ullLong);
        if (name.empty()) name = addr;
        item[flutter::EncodableValue("name")] = flutter::EncodableValue(name);
        item[flutter::EncodableValue("address")] = flutter::EncodableValue(addr);
        item[flutter::EncodableValue("bonded")] = flutter::EncodableValue(info.fAuthenticated == TRUE);
        list.push_back(flutter::EncodableValue(item));
      } while (BluetoothFindNextDevice(hFind, &info));
      BluetoothFindDeviceClose(hFind);
    }
    result->Success(flutter::EncodableValue(list));
    return;
  }

  if (method == "startServer") {
    std::string dir;
    if (call.arguments() && std::holds_alternative<flutter::EncodableMap>(*call.arguments())) {
      dir = GetStringArg(std::get<flutter::EncodableMap>(*call.arguments()), "saveDir");
    }
    bool ok = StartServer(dir);
    result->Success(flutter::EncodableValue(ok));
    return;
  }

  if (method == "stopServer") {
    StopServer();
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "sendText") {
    if (!call.arguments() || !std::holds_alternative<flutter::EncodableMap>(*call.arguments())) {
      result->Success(flutter::EncodableValue(flutter::EncodableMap{
          {flutter::EncodableValue("ok"), flutter::EncodableValue(false)},
          {flutter::EncodableValue("message"), flutter::EncodableValue("参数无效")}}));
      return;
    }
    auto args = std::get<flutter::EncodableMap>(*call.arguments());
    auto addr = GetStringArg(args, "address");
    auto sender = GetStringArg(args, "senderName");
    auto text = GetStringArg(args, "text");
    bool open_with_app = false;
    auto open_it = args.find(flutter::EncodableValue("openWithApp"));
    if (open_it != args.end() && std::holds_alternative<bool>(open_it->second)) {
      open_with_app = std::get<bool>(open_it->second);
    }
    auto shared_res = std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>>(std::move(result));

    std::thread([this, addr, sender, text, open_with_app, shared_res]() {
      auto resp = SendTextSync(addr, sender, text, open_with_app);
      PostToUi([shared_res, resp]() {
        shared_res->Success(flutter::EncodableValue(resp));
      });
    }).detach();
    return;
  }

  if (method == "sendFile") {
    if (!call.arguments() || !std::holds_alternative<flutter::EncodableMap>(*call.arguments())) {
      result->Success(flutter::EncodableValue(flutter::EncodableMap{
          {flutter::EncodableValue("ok"), flutter::EncodableValue(false)},
          {flutter::EncodableValue("message"), flutter::EncodableValue("参数无效")}}));
      return;
    }
    auto args = std::get<flutter::EncodableMap>(*call.arguments());
    auto addr = GetStringArg(args, "address");
    auto sender = GetStringArg(args, "senderName");
    auto file_path = GetStringArg(args, "filePath");
    auto file_name = GetStringArg(args, "fileName");
    auto sha256 = GetStringArg(args, "sha256");
    auto shared_res = std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>>(std::move(result));

    std::thread([this, addr, sender, file_path, file_name, sha256, shared_res]() {
      auto resp = SendFileSync(addr, sender, file_path, file_name, sha256);
      PostToUi([shared_res, resp]() {
        shared_res->Success(flutter::EncodableValue(resp));
      });
    }).detach();
    return;
  }

  result->NotImplemented();
}

bool BluetoothChannel::StartServer(const std::string& save_dir) {
  if (!save_dir.empty()) save_dir_ = save_dir;
  if (server_running_.load()) return true;
  if (!wsa_initialized_) return false;

  SOCKET s = socket(AF_BTH, SOCK_STREAM, BTHPROTO_RFCOMM);
  if (s == INVALID_SOCKET) return false;

  SOCKADDR_BTH addr = {};
  addr.addressFamily = AF_BTH;
  addr.port = BT_PORT_ANY;
  if (bind(s, reinterpret_cast<SOCKADDR*>(&addr), sizeof(addr)) == SOCKET_ERROR) {
    closesocket(s);
    return false;
  }

  int addr_len = sizeof(addr);
  if (getsockname(s, reinterpret_cast<SOCKADDR*>(&addr), &addr_len) == SOCKET_ERROR) {
    closesocket(s);
    return false;
  }

  if (listen(s, 4) == SOCKET_ERROR) {
    closesocket(s);
    return false;
  }

  // Register SDP service UUID so Android phones/boxes can connect to Windows PC
  CSADDR_INFO csAddr = {};
  csAddr.LocalAddr.lpSockaddr = reinterpret_cast<LPSOCKADDR>(&addr);
  csAddr.LocalAddr.iSockaddrLength = sizeof(addr);
  csAddr.iSocketType = SOCK_STREAM;
  csAddr.iProtocol = BTHPROTO_RFCOMM;

  GUID svc_uuid = kLocalTransferBtUuid;
  WSAQUERYSETW qs = {};
  qs.dwSize = sizeof(qs);
  qs.lpszServiceInstanceName = const_cast<LPWSTR>(L"LocalTransfer");
  qs.lpServiceClassId = &svc_uuid;
  qs.dwNameSpace = NS_BTH;
  qs.dwNumberOfCsAddrs = 1;
  qs.lpcsaBuffer = &csAddr;
  WSASetServiceW(&qs, RNRSERVICE_REGISTER, 0);

  listen_socket_ = static_cast<uintptr_t>(s);
  server_running_.store(true);
  accept_thread_ = std::thread(&BluetoothChannel::AcceptLoop, this);
  return true;
}

void BluetoothChannel::StopServer() {
  server_running_.store(false);
  if (listen_socket_ != ~uintptr_t(0)) {
    closesocket(static_cast<SOCKET>(listen_socket_));
    listen_socket_ = ~uintptr_t(0);
  }
  if (accept_thread_.joinable()) {
    accept_thread_.join();
  }
}

void BluetoothChannel::AcceptLoop() {
  while (server_running_.load()) {
    SOCKET srv = static_cast<SOCKET>(listen_socket_);
    if (srv == INVALID_SOCKET) break;
    SOCKET client = accept(srv, nullptr, nullptr);
    if (client == INVALID_SOCKET) break;
    std::thread(&BluetoothChannel::HandleIncomingClient, this,
                static_cast<uintptr_t>(client))
        .detach();
  }
  server_running_.store(false);
}

void BluetoothChannel::HandleIncomingClient(uintptr_t client_socket) {
  SOCKET s = static_cast<SOCKET>(client_socket);
  std::string header;
  if (!ReadFrame(s, &header)) {
    closesocket(s);
    return;
  }

  std::string type = ExtractJsonString(header, "type");
  std::string sender = ExtractJsonString(header, "senderName");
  if (sender.empty()) sender = "蓝牙设备";

  if (type == "text") {
    std::string text = ExtractJsonString(header, "text");
    WriteFrame(s, "{\"ok\":true}");
    PostToUi([this, sender, text]() {
      flutter::EncodableMap payload;
      payload[flutter::EncodableValue("senderName")] = flutter::EncodableValue(sender);
      payload[flutter::EncodableValue("text")] = flutter::EncodableValue(text);
      channel_->InvokeMethod("onBtTextReceived",
                             std::make_unique<flutter::EncodableValue>(payload));
    });
  } else if (type == "file") {
    std::string fname = ExtractJsonString(header, "fileName");
    if (fname.empty()) fname = "bt_received_file";
    int64_t total_size = ExtractJsonInt(header, "size");

    std::filesystem::path dir = save_dir_.empty()
                                    ? std::filesystem::temp_directory_path()
                                    : std::filesystem::path(Utf8ToWide(save_dir_));
    std::error_code ec;
    std::filesystem::create_directories(dir, ec);
    auto target = ResolveUniquePath(dir, fname);

    std::ofstream ofs(target, std::ios::binary);
    if (!ofs.is_open()) {
      WriteFrame(s, "{\"ok\":false,\"error\":\"无法创建目标文件\"}");
      closesocket(s);
      return;
    }

    std::vector<char> buf(32 * 1024);
    int64_t received = 0;
    ULONGLONG last_tick = 0;
    while (received < total_size) {
      int to_read = static_cast<int>(
          (total_size - received) < static_cast<int64_t>(buf.size())
              ? (total_size - received)
              : static_cast<int64_t>(buf.size()));
      int n = recv(s, buf.data(), to_read, 0);
      if (n <= 0) break;
      ofs.write(buf.data(), n);
      received += n;

      ULONGLONG now = GetTickCount64();
      if (now - last_tick >= 120 || received == total_size) {
        last_tick = now;
        int64_t got_now = received;
        PostToUi([this, fname, got_now, total_size]() {
          flutter::EncodableMap prog;
          prog[flutter::EncodableValue("direction")] = flutter::EncodableValue("receive");
          prog[flutter::EncodableValue("fileName")] = flutter::EncodableValue(fname);
          prog[flutter::EncodableValue("sent")] = flutter::EncodableValue(got_now);
          prog[flutter::EncodableValue("total")] = flutter::EncodableValue(total_size);
          channel_->InvokeMethod("onBtProgress",
                                 std::make_unique<flutter::EncodableValue>(prog));
        });
      }
    }
    ofs.close();

    if (received != total_size) {
      std::filesystem::remove(target, ec);
      WriteFrame(s, "{\"ok\":false,\"error\":\"文件接收不完整\"}");
    } else {
      WriteFrame(s, "{\"ok\":true}");
      std::string saved_utf8 = WideToUtf8(target.wstring());
      std::string saved_name = WideToUtf8(target.filename().wstring());
      PostToUi([this, sender, saved_utf8, saved_name]() {
        flutter::EncodableMap payload;
        payload[flutter::EncodableValue("senderName")] = flutter::EncodableValue(sender);
        payload[flutter::EncodableValue("savedPath")] = flutter::EncodableValue(saved_utf8);
        payload[flutter::EncodableValue("fileName")] = flutter::EncodableValue(saved_name);
        channel_->InvokeMethod("onBtFileReceived",
                               std::make_unique<flutter::EncodableValue>(payload));
      });
    }
  }

  closesocket(s);
}

flutter::EncodableMap BluetoothChannel::SendTextSync(
    const std::string& address,
    const std::string& sender_name,
    const std::string& text,
    bool open_with_app) {
  BTH_ADDR bt_addr = 0;
  if (!ParseBtAddr(address, &bt_addr)) {
    return {{flutter::EncodableValue("ok"), flutter::EncodableValue(false)},
            {flutter::EncodableValue("message"), flutter::EncodableValue("蓝牙地址格式无效")}};
  }

  SOCKET s = socket(AF_BTH, SOCK_STREAM, BTHPROTO_RFCOMM);
  if (s == INVALID_SOCKET) {
    return {{flutter::EncodableValue("ok"), flutter::EncodableValue(false)},
            {flutter::EncodableValue("message"), flutter::EncodableValue("本机蓝牙不可用")}};
  }

  SOCKADDR_BTH remote = {};
  remote.addressFamily = AF_BTH;
  remote.btAddr = bt_addr;
  remote.serviceClassId = kLocalTransferBtUuid;
  remote.port = 0;

  if (connect(s, reinterpret_cast<SOCKADDR*>(&remote), sizeof(remote)) == SOCKET_ERROR) {
    closesocket(s);
    return {{flutter::EncodableValue("ok"), flutter::EncodableValue(false)},
            {flutter::EncodableValue("message"),
             flutter::EncodableValue("蓝牙连接失败，请确认已与对方配对且对方已打开 LocalTransfer")}};
  }

  std::string json = "{\"type\":\"text\",\"senderName\":\"" +
                     JsonEscape(sender_name) + "\",\"text\":\"" +
                     JsonEscape(text) + "\",\"openWithApp\":" +
                     (open_with_app ? "true" : "false") + "}";
  bool ok = WriteFrame(s, json);
  std::string reply;
  if (ok) ok = ReadFrame(s, &reply, 64 * 1024);
  closesocket(s);

  if (ok && reply.find("\"ok\":true") != std::string::npos) {
    return {{flutter::EncodableValue("ok"), flutter::EncodableValue(true)},
            {flutter::EncodableValue("message"), flutter::EncodableValue("已通过蓝牙发送文本/链接")}};
  }
  return {{flutter::EncodableValue("ok"), flutter::EncodableValue(false)},
          {flutter::EncodableValue("message"), flutter::EncodableValue("对方接收失败或已断开")}};
}

flutter::EncodableMap BluetoothChannel::SendFileSync(
    const std::string& address,
    const std::string& sender_name,
    const std::string& file_path,
    const std::string& file_name,
    const std::string& sha256) {
  BTH_ADDR bt_addr = 0;
  if (!ParseBtAddr(address, &bt_addr)) {
    return {{flutter::EncodableValue("ok"), flutter::EncodableValue(false)},
            {flutter::EncodableValue("message"), flutter::EncodableValue("蓝牙地址格式无效")}};
  }

  std::filesystem::path fpath(Utf8ToWide(file_path));
  std::error_code ec;
  if (!std::filesystem::exists(fpath, ec)) {
    return {{flutter::EncodableValue("ok"), flutter::EncodableValue(false)},
            {flutter::EncodableValue("message"), flutter::EncodableValue("本地文件不存在")}};
  }
  int64_t total_size = static_cast<int64_t>(std::filesystem::file_size(fpath, ec));

  SOCKET s = socket(AF_BTH, SOCK_STREAM, BTHPROTO_RFCOMM);
  if (s == INVALID_SOCKET) {
    return {{flutter::EncodableValue("ok"), flutter::EncodableValue(false)},
            {flutter::EncodableValue("message"), flutter::EncodableValue("本机蓝牙不可用")}};
  }

  SOCKADDR_BTH remote = {};
  remote.addressFamily = AF_BTH;
  remote.btAddr = bt_addr;
  remote.serviceClassId = kLocalTransferBtUuid;
  remote.port = 0;

  if (connect(s, reinterpret_cast<SOCKADDR*>(&remote), sizeof(remote)) == SOCKET_ERROR) {
    closesocket(s);
    return {{flutter::EncodableValue("ok"), flutter::EncodableValue(false)},
            {flutter::EncodableValue("message"),
             flutter::EncodableValue("蓝牙连接失败，请确认已与对方配对且对方已打开 LocalTransfer")}};
  }

  std::string fname = file_name.empty() ? WideToUtf8(fpath.filename().wstring()) : file_name;
  std::ostringstream oss;
  oss << "{\"type\":\"file\",\"senderName\":\"" << JsonEscape(sender_name)
      << "\",\"fileName\":\"" << JsonEscape(fname) << "\",\"size\":" << total_size
      << ",\"sha256\":\"" << JsonEscape(sha256) << "\"}";

  if (!WriteFrame(s, oss.str())) {
    closesocket(s);
    return {{flutter::EncodableValue("ok"), flutter::EncodableValue(false)},
            {flutter::EncodableValue("message"), flutter::EncodableValue("发送文件头失败")}};
  }

  std::ifstream ifs(fpath, std::ios::binary);
  std::vector<char> buf(32 * 1024);
  int64_t sent = 0;
  ULONGLONG last_tick = 0;
  bool stream_ok = true;

  while (ifs && sent < total_size) {
    ifs.read(buf.data(), static_cast<std::streamsize>(buf.size()));
    std::streamsize n = ifs.gcount();
    if (n <= 0) break;
    if (!SendAll(s, buf.data(), static_cast<size_t>(n))) {
      stream_ok = false;
      break;
    }
    sent += n;

    ULONGLONG now = GetTickCount64();
    if (now - last_tick >= 120 || sent == total_size) {
      last_tick = now;
      int64_t sent_now = sent;
      PostToUi([this, fname, sent_now, total_size]() {
        flutter::EncodableMap prog;
        prog[flutter::EncodableValue("direction")] = flutter::EncodableValue("send");
        prog[flutter::EncodableValue("fileName")] = flutter::EncodableValue(fname);
        prog[flutter::EncodableValue("sent")] = flutter::EncodableValue(sent_now);
        prog[flutter::EncodableValue("total")] = flutter::EncodableValue(total_size);
        channel_->InvokeMethod("onBtProgress",
                               std::make_unique<flutter::EncodableValue>(prog));
      });
    }
  }

  std::string reply;
  if (stream_ok) stream_ok = ReadFrame(s, &reply, 64 * 1024);
  closesocket(s);

  if (stream_ok && reply.find("\"ok\":true") != std::string::npos) {
    return {{flutter::EncodableValue("ok"), flutter::EncodableValue(true)},
            {flutter::EncodableValue("message"), flutter::EncodableValue("蓝牙文件传输完成")}};
  }
  return {{flutter::EncodableValue("ok"), flutter::EncodableValue(false)},
          {flutter::EncodableValue("message"), flutter::EncodableValue("蓝牙传输中断或校验失败")}};
}
