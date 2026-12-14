#ifndef RUNNER_SHUTDOWN_TIMINGS_H_
#define RUNNER_SHUTDOWN_TIMINGS_H_

#include <windows.h>
#include <shlobj.h>
#include <cstdio>
#include <string>
#include <memory>

// One short diagnostic file, separate from Dart's rotating log. The test runner
// supplies a directory so native probes never write to the user's data folder.
struct ShutdownTimingData { ULONGLONG window_ms; ULONGLONG com_ms; };

inline DWORD WINAPI WriteShutdownTimingsWorker(void* context) {
  const std::unique_ptr<ShutdownTimingData> data(static_cast<ShutdownTimingData*>(context));
  wchar_t override_path[32768];
  std::wstring directory;
  const DWORD length = GetEnvironmentVariableW(
      L"CORIANDER_DIAGNOSTICS_DIR", override_path, 32768);
  if (length > 0 && length < 32768) {
    directory.assign(override_path, length);
  } else {
    wchar_t documents[MAX_PATH];
    if (FAILED(SHGetFolderPathW(nullptr, CSIDL_PERSONAL, nullptr,
                               SHGFP_TYPE_CURRENT, documents))) {
      return 0;
    }
    directory = std::wstring(documents) + L"\\coriander_player";
  }
  const auto filename = directory + L"\\runtime_shutdown_native.log";
  HANDLE file = CreateFileW(filename.c_str(), GENERIC_WRITE,
                           FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                           nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) return 0;
  char line[256];
  const int count = std::snprintf(
      line, sizeof(line),
      "[native shutdown] pid=%lu; window_engine=%llums; com=%llums\r\n",
      GetCurrentProcessId(), data->window_ms, data->com_ms);
  DWORD written = 0;
  if (count > 0) WriteFile(file, line, static_cast<DWORD>(count), &written, nullptr);
  CloseHandle(file);
  return 0;
}

inline void WriteShutdownTimings(ULONGLONG window_ms, ULONGLONG com_ms) {
  auto* data = new ShutdownTimingData{window_ms, com_ms};
  HANDLE worker = CreateThread(nullptr, 0, WriteShutdownTimingsWorker, data, 0, nullptr);
  if (!worker) { delete data; return; }
  // Diagnostics on a redirected/unavailable Documents folder cannot delay exit.
  WaitForSingleObject(worker, 50);
  CloseHandle(worker);
}

#endif  // RUNNER_SHUTDOWN_TIMINGS_H_
