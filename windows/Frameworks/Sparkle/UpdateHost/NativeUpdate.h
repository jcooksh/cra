#ifndef CRA_NATIVE_UPDATE_H
#define CRA_NATIVE_UPDATE_H

#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>

#include <cstdint>
#include <functional>
#include <string>

namespace CraUpdate {
using ReceiveBytes = std::function<bool(const uint8_t *, DWORD)>;

bool Receive(const std::string &url, uint64_t maximumSize,
             const ReceiveBytes &receive, std::string &error);
bool VerifyFile(HANDLE file, uint64_t expectedSize, const char *expectedHash);
}

#endif
