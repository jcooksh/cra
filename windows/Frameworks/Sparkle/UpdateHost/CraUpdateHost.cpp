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
#include <utility>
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

bool VerifiedFile(HANDLE file, uint64_t size, const char *sha256) {
    BY_HANDLE_FILE_INFORMATION info{};
    return GetFileInformationByHandle(file, &info) &&
           (info.dwFileAttributes & (FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT)) == 0 &&
           CraUpdate::VerifyFile(file, size, sha256);
}

std::string VelopackError() {
    std::array<char, 1024> buffer{};
    vpkc_get_last_error(buffer.data(), buffer.size());
    return buffer.data();
}
}

struct CraUpdateManager {
    vpkc_update_manager_t *native = nullptr;
    vpkc_update_info_t *offered = nullptr;
    vpkc_update_info_t *pending = nullptr;
    FileHandle approvedPackage{INVALID_HANDLE_VALUE};
    fs::path packages;
    std::string baseURL;
    std::string channel;
    std::string installedVersion;
    std::string error;
    CraUpdateDecodeFeed decode = nullptr;
    void *context = nullptr;
    CraUpdateProgress progress = nullptr;
    void *progressContext = nullptr;

    ~CraUpdateManager() {
        if (offered) vpkc_free_update_info(offered);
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
                    if (manager.progress) manager.progress(manager.progressContext, written);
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

    int discover() {
        if (pending) return 2;
        error.clear();
        if (offered) vpkc_free_update_info(std::exchange(offered, nullptr));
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
        if (!asset.FileName || !SafeAssetName(asset.FileName)) {
            error = "The signed Cra release has an invalid package name.";
            return -1;
        }
        offered = update.release();
        return 1;
    }

    bool stage() {
        if (pending) return true;
        if (!offered) return false;
        error.clear();
        const auto &asset = *offered->TargetFullRelease;
        const auto path = packages / fs::u8path(asset.FileName);
        constexpr DWORD flags = FILE_FLAG_OPEN_REPARSE_POINT | FILE_FLAG_SEQUENTIAL_SCAN;
        FileHandle cached(CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr,
                                      OPEN_EXISTING, flags, nullptr));
        if (cached.value != INVALID_HANDLE_VALUE) {
            if (VerifiedFile(cached.value, asset.Size, asset.SHA256)) {
                approvedPackage.value = cached.release();
                pending = std::exchange(offered, nullptr);
                return true;
            }
            // Newer Velopack downloads may already exist. Never accept an unchecked cache hit.
            cached.close();
            if (!DeleteFileW(path.c_str()) && !Missing(GetLastError())) {
                error = "Cra could not replace an invalid cached update.";
                return false;
            }
        } else if (!Missing(GetLastError())) {
            error = "Cra could not open the cached update package.";
            return false;
        }

        if (!vpkc_download_updates(native, offered, nullptr, nullptr)) {
            if (error.empty()) error = VelopackError();
            return false;
        }
        FileHandle downloaded(CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr,
                                          OPEN_EXISTING, flags, nullptr));
        if (downloaded.value == INVALID_HANDLE_VALUE || !VerifiedFile(downloaded.value, asset.Size, asset.SHA256)) {
            error = "The staged Cra update failed its SHA-256 or size check.";
            return false;
        }
        approvedPackage.value = downloaded.release();
        pending = std::exchange(offered, nullptr);
        return true;
    }
};

void CraUpdateInitialize(void) {
    // Automatic Velopack startup application trusts on-disk packages without our signed feed.
    vpkc_app_set_auto_apply_on_startup(false);
    vpkc_app_run(nullptr);
}

void CraUpdateInitializeLauncher(void (*beforeUninstall)(void *, const char *)) {
    vpkc_app_set_hook_before_uninstall(beforeUninstall);
    CraUpdateInitialize();
}

bool CraUpdateVerifyPackageFile(const uint16_t *path, uint64_t size, const char *sha256) {
    if (!path || !sha256) return false;
    constexpr DWORD flags = FILE_FLAG_OPEN_REPARSE_POINT | FILE_FLAG_SEQUENTIAL_SCAN;
    FileHandle file(CreateFileW(reinterpret_cast<const wchar_t *>(path), GENERIC_READ, FILE_SHARE_READ,
                                nullptr, OPEN_EXISTING, flags, nullptr));
    return file.value != INVALID_HANDLE_VALUE && VerifiedFile(file.value, size, sha256);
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
        std::array<char, 256> version{};
        const size_t versionLength = vpkc_get_current_version(manager->native, version.data(), version.size());
        if (versionLength == 0 || versionLength > version.size() ||
            version.front() == '\0' || version.back() != '\0') return nullptr;
        manager->installedVersion = version.data();
        return manager.release();
    } catch (...) {
        return nullptr;
    }
}

void CraUpdateDestroy(CraUpdateManager *manager) { delete manager; }

const char *CraUpdateInstalledVersion(const CraUpdateManager *manager) {
    return manager ? manager->installedVersion.c_str() : nullptr;
}

int CraUpdateDiscover(CraUpdateManager *manager) {
    if (!manager) return -1;
    try {
        return manager->discover();
    } catch (...) {
        manager->error = "Cra could not prepare the update.";
        return -1;
    }
}

const char *CraUpdateOfferedVersion(const CraUpdateManager *manager) {
    return manager && manager->offered ? manager->offered->TargetFullRelease->Version : nullptr;
}

const char *CraUpdateOfferedNotes(const CraUpdateManager *manager) {
    return manager && manager->offered ? manager->offered->TargetFullRelease->NotesHtml : nullptr;
}

uint64_t CraUpdateOfferedSize(const CraUpdateManager *manager) {
    return manager && manager->offered ? manager->offered->TargetFullRelease->Size : 0;
}

bool CraUpdateStage(CraUpdateManager *manager, CraUpdateProgress progress, void *context) {
    if (!manager) return false;
    manager->progress = progress;
    manager->progressContext = context;
    bool success = false;
    try {
        success = manager->stage();
    } catch (...) {
        manager->error = "Cra could not stage the verified update.";
    }
    manager->progress = nullptr;
    manager->progressContext = nullptr;
    return success;
}

void CraUpdateDiscard(CraUpdateManager *manager) {
    if (!manager) return;
    manager->approvedPackage.close();
    if (manager->offered) vpkc_free_update_info(std::exchange(manager->offered, nullptr));
    if (manager->pending) vpkc_free_update_info(std::exchange(manager->pending, nullptr));
}

const char *CraUpdatePendingVersion(const CraUpdateManager *manager) {
    return manager && manager->pending ? manager->pending->TargetFullRelease->Version : nullptr;
}

const char *CraUpdateLastError(const CraUpdateManager *manager) {
    return manager ? manager->error.c_str() : nullptr;
}

bool CraUpdateApplyOnExit(CraUpdateManager *manager, bool relaunch) {
    if (!manager || !manager->pending) return true;
    if (manager->approvedPackage.value == INVALID_HANDLE_VALUE) return false;
    // Keep the verified file open without write/delete sharing until Cra exits.
    if (vpkc_wait_exit_then_apply_updates(manager->native, manager->pending->TargetFullRelease,
                                          true, relaunch, nullptr, 0)) return true;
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
