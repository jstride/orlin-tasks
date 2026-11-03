#include "utils.h"

#include <flutter_windows.h>
#include <io.h>
#include <windows.h>
#include <knownfolders.h>
#include <propkey.h>
#include <propvarutil.h>
#include <shlobj.h>
#include <shobjidl.h>
#include <stdio.h>
#include <winrt/base.h>

#include <iostream>
#include <string>

namespace {

constexpr wchar_t kAppUserModelId[] = L"Orlin.OrlinTasks";
constexpr wchar_t kToastActivatorClsid[] =
    L"{9c7f3e0a-55be-4db2-a67a-9e70bb4af76d}";
constexpr wchar_t kShortcutName[] = L"orlin tasks.lnk";

std::wstring GetExecutablePath() {
  std::wstring path(MAX_PATH, L'\0');
  DWORD length = ::GetModuleFileNameW(nullptr, path.data(),
                                      static_cast<DWORD>(path.size()));
  if (length == 0) {
    return std::wstring();
  }

  while (length == path.size() && ::GetLastError() == ERROR_INSUFFICIENT_BUFFER) {
    path.resize(path.size() * 2);
    length = ::GetModuleFileNameW(nullptr, path.data(),
                                  static_cast<DWORD>(path.size()));
    if (length == 0) {
      return std::wstring();
    }
  }

  path.resize(length);
  return path;
}

std::wstring GetStartMenuShortcutPath() {
  PWSTR programs_path = nullptr;
  HRESULT result = ::SHGetKnownFolderPath(FOLDERID_Programs, KF_FLAG_DEFAULT,
                                          nullptr, &programs_path);
  if (FAILED(result) || programs_path == nullptr) {
    return std::wstring();
  }

  std::wstring shortcut_path(programs_path);
  ::CoTaskMemFree(programs_path);
  if (!shortcut_path.empty() && shortcut_path.back() != L'\\') {
    shortcut_path += L'\\';
  }
  shortcut_path += kShortcutName;
  return shortcut_path;
}

bool CreateStartMenuShortcutWithAppId(const std::wstring& shortcut_path,
                                      const std::wstring& executable_path) {
  if (shortcut_path.empty() || executable_path.empty()) {
    return false;
  }

  winrt::com_ptr<IShellLinkW> shell_link;
  HRESULT result = ::CoCreateInstance(CLSID_ShellLink, nullptr, CLSCTX_INPROC_SERVER,
                                      IID_PPV_ARGS(shell_link.put()));
  if (FAILED(result)) {
    return false;
  }

  shell_link->SetPath(executable_path.c_str());
  shell_link->SetArguments(L"");
  shell_link->SetIconLocation(executable_path.c_str(), 0);

  winrt::com_ptr<IPropertyStore> property_store;
  result = shell_link->QueryInterface(IID_PPV_ARGS(property_store.put()));
  if (FAILED(result)) {
    return false;
  }

  PROPVARIANT app_id;
  result = ::InitPropVariantFromString(kAppUserModelId, &app_id);
  if (FAILED(result)) {
    return false;
  }

  result = property_store->SetValue(PKEY_AppUserModel_ID, app_id);
  ::PropVariantClear(&app_id);
  if (FAILED(result)) {
    return false;
  }

  PROPVARIANT toast_activator;
  CLSID toast_activator_clsid;
  result = ::CLSIDFromString(kToastActivatorClsid, &toast_activator_clsid);
  if (FAILED(result)) {
    return false;
  }

  result = ::InitPropVariantFromCLSID(toast_activator_clsid, &toast_activator);
  if (FAILED(result)) {
    return false;
  }

  result = property_store->SetValue(PKEY_AppUserModel_ToastActivatorCLSID,
                                    toast_activator);
  ::PropVariantClear(&toast_activator);
  if (FAILED(result)) {
    return false;
  }

  result = property_store->Commit();
  if (FAILED(result)) {
    return false;
  }

  winrt::com_ptr<IPersistFile> persist_file;
  result = shell_link->QueryInterface(IID_PPV_ARGS(persist_file.put()));
  if (FAILED(result)) {
    return false;
  }

  result = persist_file->Save(shortcut_path.c_str(), TRUE);
  return SUCCEEDED(result);
}

}  // namespace

void CreateAndAttachConsole() {
  if (::AllocConsole()) {
    FILE *unused;
    if (freopen_s(&unused, "CONOUT$", "w", stdout)) {
      _dup2(_fileno(stdout), 1);
    }
    if (freopen_s(&unused, "CONOUT$", "w", stderr)) {
      _dup2(_fileno(stdout), 2);
    }
    std::ios::sync_with_stdio();
    FlutterDesktopResyncOutputStreams();
  }
}

std::vector<std::string> GetCommandLineArguments() {
  // Convert the UTF-16 command line arguments to UTF-8 for the Engine to use.
  int argc;
  wchar_t** argv = ::CommandLineToArgvW(::GetCommandLineW(), &argc);
  if (argv == nullptr) {
    return std::vector<std::string>();
  }

  std::vector<std::string> command_line_arguments;

  // Skip the first argument as it's the binary name.
  for (int i = 1; i < argc; i++) {
    command_line_arguments.push_back(Utf8FromUtf16(argv[i]));
  }

  ::LocalFree(argv);

  return command_line_arguments;
}

std::string Utf8FromUtf16(const wchar_t* utf16_string) {
  if (utf16_string == nullptr) {
    return std::string();
  }
  // First, find the length of the string with a safe upper bound (CWE-126).
  // UNICODE_STRING_MAX_CHARS (32767) is the maximum length of a UNICODE_STRING.
  int input_length = static_cast<int>(wcsnlen(utf16_string, UNICODE_STRING_MAX_CHARS));
  // Now use that bounded length to determine the required buffer size.
  // When an explicit length is passed, WideCharToMultiByte does not include
  // the null terminator in its returned size.
  int target_length = ::WideCharToMultiByte(
      CP_UTF8, WC_ERR_INVALID_CHARS, utf16_string,
      input_length, nullptr, 0, nullptr, nullptr);
  std::string utf8_string;
  if (target_length == 0 || static_cast<size_t>(target_length) > utf8_string.max_size()) {
    return utf8_string;
  }
  utf8_string.resize(target_length);
  int converted_length = ::WideCharToMultiByte(
      CP_UTF8, WC_ERR_INVALID_CHARS, utf16_string,
      input_length, utf8_string.data(), target_length, nullptr, nullptr);
  if (converted_length == 0) {
    return std::string();
  }
  return utf8_string;
}

void EnsureWindowsAppIdentity() {
  ::SetCurrentProcessExplicitAppUserModelID(kAppUserModelId);

  const std::wstring executable_path = GetExecutablePath();
  const std::wstring shortcut_path = GetStartMenuShortcutPath();
  CreateStartMenuShortcutWithAppId(shortcut_path, executable_path);
}
