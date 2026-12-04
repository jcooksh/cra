#include "CraUpdateHost.h"
#include "NativeUpdate.h"
#include "Velopack.h"

#include <array>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <memory>
#include <string>
#include <string_view>
#include <vector>

namespace fs = std::filesystem;

namespace {
struct FileHandle {
    HANDLE value = INVALID_HANDLE_VALUE;
    explicit FileHandle(HANDLE initial) : value(initial) {}
    ~FileHandle() { close(); }
    void close() {
        if (value != INVALID_HANDLE_VALUE) CloseHandle(value);
        value = INVALID_HANDLE_VALUE;
    }
    HANDLE release() {
        auto result = value;
        value = INVALID_HANDLE_VALUE;
        return result;
    }
};

bool SafeAssetName(std::string_view name) {
    constexpr std::string_view suffix = ".nupkg";
    if (name.size() <= suffix.size() || name.size() > 240 ||
        name.substr(name.size() - suffix.size()) != suffix) return false;
    for (char c : name) {
        if (!((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') ||
              (c >= '0' && c <= '9') || c == '.' || c == '-' || c == '_')) return false;
    }
    return true;
}

bool Missing(DWORD error) {
    return error == ERROR_FILE_NOT_FOUND || error == ERROR_PATH_NOT_FOUND;
}

bool VerifiedFile(HANDLE file, const vpkc_asset_t &asset) {
    BY_HANDLE_FILE_INFORMATION info{};
    return GetFileInformationByHandle(file, &info) &&
           (info.dwFileAttributes & (FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT)) == 0 &&
           CraUpdate::VerifyFile(file, asset.Size, asset.SHA256);
}

std::string VelopackError() {
    std::array<char, 1024> buffer{};
    vpkc_get_last_error(buffer.data(), buffer.size());
    return buffer.data();
}
}

struct CraUpdateManager {
    vpkc_update_manager_t *native = nullptr;
    vpkc_update_info_t *pending = nullptr;
    FileHandle approvedPackage{INVALID_HANDLE_VALUE};
    fs::path packages;
    std::string baseURL;
    std::string channel;
    std::string error;
    CraUpdateDecodeFeed decode = nullptr;
    void *context = nullptr;

    ~CraUpdateManager() {
        if (pending) vpkc_free_update_info(pending);
        if (native) vpkc_free_update_manager(native);
    }

    static char *ReleaseFeed(void *context, const char *releasesName) {
        auto &manager = *static_cast<CraUpdateManager *>(context);
        try {
            if (!releasesName || "releases." + manager.channel + ".json" != releasesName) return nullptr;
            std::vector<uint8_t> bytes;
            bool received = CraUpdate::Receive(manager.baseURL + "Cra-updates-" + manager.channel + ".json",
                1024 * 1024, [&](const uint8_t *chunk, DWORD length) {
                    bytes.insert(bytes.end(), chunk, chunk + length);
                    return true;
                }, manager.error);
            if (!received) return nullptr;
            auto *json = manager.decode(manager.context, bytes.data(), bytes.size());
            if (!json) manager.error = "The signed Cra release feed failed validation.";
            return json;
        } catch (...) {
            return nullptr;
        }
    }

    static void FreeFeed(void *, char *json) { std::free(json); }

    static bool DownloadAsset(void *context, const vpkc_asset_t *asset, const char *localPath, size_t) {
        auto &manager = *static_cast<CraUpdateManager *>(context);
        try {
            if (!asset || !asset->FileName || !SafeAssetName(asset->FileName) || !localPath) return false;
            const fs::path path = fs::u8path(localPath);
            auto expected = manager.packages / fs::u8path(asset->FileName);
            expected.replace_extension(L".partial");
            if (expected != path) {
                manager.error = "Velopack selected an unexpected package directory.";
                return false;
            }
            if (!DeleteFileW(path.c_str()) && !Missing(GetLastError())) {
                manager.error = "Cra could not replace its previous partial download.";
                return false;
            }
            FileHandle file(CreateFileW(path.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_NEW,
                                       FILE_ATTRIBUTE_NORMAL, nullptr));
            if (file.value == INVALID_HANDLE_VALUE) {
                manager.error = "Cra could not create the update package.";
                return false;
            }
            uint64_t total = 0;
            bool received = CraUpdate::Receive(manager.baseURL + asset->FileName, asset->Size,
                [&](const uint8_t *chunk, DWORD length) {
                    DWORD written = 0;
                    if (!WriteFile(file.value, chunk, length, &written, nullptr) || written != length)
                        return false;
                    total += written;
                    return true;
                }, manager.error);
            file.close();
            if (!received || total != asset->Size) {
                if (received) manager.error = "The Cra update package is incomplete.";
                DeleteFileW(path.c_str());
                return false;
            }

            // Velopack validates the signed SHA-256 and length before promoting this file.
            return true;
        } catch (...) {
            return false;
        }
    }

    int check() {
        if (pending) return 1;
        error.clear();
        vpkc_update_info_t *raw = nullptr;
        const auto result = vpkc_check_for_updates(native, &raw);
        std::unique_ptr<vpkc_update_info_t, decltype(&vpkc_free_update_info)>
            update(raw, &vpkc_free_update_info);
        if (result == NO_UPDATE_AVAILABLE || result == REMOTE_IS_EMPTY) return 0;
        if (result != UPDATE_AVAILABLE || !update || !update->TargetFullRelease) {
            if (error.empty()) error = VelopackError();
            return -1;
        }

        const auto &asset = *update->TargetFullRelease;
        if (!asset.FileName || !SafeAssetName(asset.FileName)) return -1;
        const auto path = packages / fs::u8path(asset.FileName);
        constexpr DWORD flags = FILE_FLAG_OPEN_REPARSE_POINT | FILE_FLAG_SEQUENTIAL_SCAN;
        FileHandle cached(CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr,
                                      OPEN_EXISTING, flags, nullptr));
        if (cached.value != INVALID_HANDLE_VALUE) {
            if (VerifiedFile(cached.value, asset)) {
                approvedPackage.value = cached.release();
                pending = update.release();
                return 1;
            }
            // Newer Velopack downloads may already exist. Never accept an unchecked cache hit.
            cached.close();
            if (!DeleteFileW(path.c_str()) && !Missing(GetLastError())) {
                error = "Cra could not replace an invalid cached update.";
                return -1;
            }
        } else if (!Missing(GetLastError())) {
            error = "Cra could not open the cached update package.";
            return -1;
        }

        if (!vpkc_download_updates(native, update.get(), nullptr, nullptr)) {
            if (error.empty()) error = VelopackError();
            return -1;
        }
        FileHandle downloaded(CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr,
                                          OPEN_EXISTING, flags, nullptr));
        if (downloaded.value == INVALID_HANDLE_VALUE || !VerifiedFile(downloaded.value, asset)) {
            error = "The staged Cra update failed its SHA-256 or size check.";
            return -1;
        }
        approvedPackage.value = downloaded.release();
        pending = update.release();
        return 1;
    }
};

void CraUpdateInitialize(void) {
    // Automatic Velopack startup application trusts on-disk packages without our signed feed.
    vpkc_app_set_auto_apply_on_startup(false);
    vpkc_app_run(nullptr);
}

CraUpdateManager *CraUpdateCreate(const char *baseURL, const char *packageID, const char *channel,
                                  CraUpdateDecodeFeed decode, void *context) {
    if (!baseURL || !*baseURL || !packageID || !*packageID || !channel || !*channel || !decode) return nullptr;
    try {
        std::vector<wchar_t> executable(32768);
        DWORD length = GetModuleFileNameW(nullptr, executable.data(), static_cast<DWORD>(executable.size()));
        if (length == 0 || length >= executable.size()) return nullptr;
        const fs::path current = fs::path(executable.data()).parent_path();
        const fs::path root = current.parent_path();
        if (_wcsicmp(current.filename().c_str(), L"current") != 0 ||
            !fs::is_regular_file(root / L"Update.exe") || !fs::is_regular_file(current / L"sq.version"))
            return nullptr;

        auto manager = std::make_unique<CraUpdateManager>();
        manager->packages = root / L"packages";
        manager->baseURL = baseURL;
        if (manager->baseURL.back() != '/') manager->baseURL += '/';
        manager->channel = channel;
        manager->decode = decode;
        manager->context = context;
        const auto freeSource = &vpkc_free_source;
        std::unique_ptr<vpkc_update_source_t, decltype(freeSource)> source(
            vpkc_new_source_custom_callback(CraUpdateManager::ReleaseFeed, CraUpdateManager::FreeFeed,
                                            CraUpdateManager::DownloadAsset, manager.get()), freeSource);
        if (!source) return nullptr;
        vpkc_update_options_t options{false, manager->channel.data(), -1};
        if (!vpkc_new_update_manager_with_source(source.get(), &options, nullptr, &manager->native) ||
            vpkc_is_portable(manager->native)) return nullptr;
        std::array<char, 256> id{};
        const size_t idLength = vpkc_get_app_id(manager->native, id.data(), id.size());
        if (idLength == 0 || idLength > id.size() || _stricmp(id.data(), packageID) != 0) return nullptr;
        return manager.release();
    } catch (...) {
        return nullptr;
    }
}

void CraUpdateDestroy(CraUpdateManager *manager) { delete manager; }

int CraUpdateCheck(CraUpdateManager *manager) {
    if (!manager) return -1;
    try {
        return manager->check();
    } catch (...) {
        manager->error = "Cra could not prepare the update.";
        return -1;
    }
}

const char *CraUpdatePendingVersion(const CraUpdateManager *manager) {
    return manager && manager->pending ? manager->pending->TargetFullRelease->Version : nullptr;
}

const char *CraUpdateLastError(const CraUpdateManager *manager) {
    return manager ? manager->error.c_str() : nullptr;
}

bool CraUpdateApplyOnExit(CraUpdateManager *manager) {
    if (!manager || !manager->pending) return true;
    if (manager->approvedPackage.value == INVALID_HANDLE_VALUE) return false;
    // Keep the verified file open without write/delete sharing until Cra exits.
    if (vpkc_wait_exit_then_apply_updates(manager->native, manager->pending->TargetFullRelease,
                                          true, false, nullptr, 0)) return true;
    try {
        manager->error = VelopackError();
    } catch (...) {
    }
    return false;
}

char *CraUpdateCopyFeed(const uint8_t *bytes, size_t length) {
    if (!bytes || !length || length > 1024 * 1024) return nullptr;
    auto *result = static_cast<char *>(std::malloc(length + 1));
    if (!result) return nullptr;
    std::memcpy(result, bytes, length);
    result[length] = '\0';
    return result;
}
