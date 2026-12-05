#ifndef CRA_WINDOWS_PROFILE_LOCK_WIN_H_
#define CRA_WINDOWS_PROFILE_LOCK_WIN_H_

#include <windows.h>

namespace cra {

// Chromium's Windows ProcessSingleton excludes other writers to this same
// file. Keep the handle open for maintenance and release it before ChromeMain
// asks ProcessSingleton to take ownership. Preserve any pre-existing file.
inline HANDLE AcquireProfileMaintenanceLock(const wchar_t* path) {
  HANDLE lock = ::CreateFileW(path, GENERIC_WRITE, FILE_SHARE_READ, nullptr,
                              CREATE_NEW,
                              FILE_ATTRIBUTE_NORMAL | FILE_FLAG_DELETE_ON_CLOSE,
                              nullptr);
  if (lock != INVALID_HANDLE_VALUE) {
    return lock;
  }
  const DWORD error = ::GetLastError();
  if (error != ERROR_FILE_EXISTS && error != ERROR_ALREADY_EXISTS) {
    return nullptr;
  }

  lock = ::CreateFileW(path, GENERIC_WRITE, FILE_SHARE_READ, nullptr,
                       OPEN_EXISTING, FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
  if (lock == INVALID_HANDLE_VALUE) {
    return nullptr;
  }
  FILE_ATTRIBUTE_TAG_INFO attributes{};
  if (!::GetFileInformationByHandleEx(lock, FileAttributeTagInfo, &attributes,
                                       sizeof(attributes)) ||
      (attributes.FileAttributes &
       (FILE_ATTRIBUTE_REPARSE_POINT | FILE_ATTRIBUTE_DIRECTORY))) {
    ::CloseHandle(lock);
    return nullptr;
  }
  return lock;
}

}  // namespace cra

#endif  // CRA_WINDOWS_PROFILE_LOCK_WIN_H_
