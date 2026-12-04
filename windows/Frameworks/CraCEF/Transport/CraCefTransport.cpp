#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>

#include "include/CraCefTransport.h"

#include <cstdlib>
#include <cstring>
#include <cwchar>
#include <filesystem>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

namespace {
struct Handle {
    HANDLE value = nullptr;
    ~Handle() { if (value) CloseHandle(value); }
    Handle() = default;
    Handle(const Handle &) = delete;
    Handle &operator=(const Handle &) = delete;
};

struct UserOnlyAccess {
    SECURITY_ATTRIBUTES attributes{sizeof(SECURITY_ATTRIBUTES)};
    SECURITY_DESCRIPTOR descriptor{};
    std::vector<unsigned char> acl;

    bool initialize(DWORD rights) {
        Handle token;
        if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &token.value)) return false;
        DWORD length = 0;
        GetTokenInformation(token.value, TokenUser, nullptr, 0, &length);
        if (!length || GetLastError() != ERROR_INSUFFICIENT_BUFFER) return false;
        std::vector<unsigned char> owner(length);
        if (!GetTokenInformation(token.value, TokenUser, owner.data(), length, &length)) return false;
        const auto sid = reinterpret_cast<const TOKEN_USER *>(owner.data())->User.Sid;
        const auto aclLength = sizeof(ACL) + sizeof(ACCESS_ALLOWED_ACE) - sizeof(DWORD) + GetLengthSid(sid);
        acl.resize(aclLength);
        const auto list = reinterpret_cast<PACL>(acl.data());
        if (!InitializeAcl(list, static_cast<DWORD>(acl.size()), ACL_REVISION) ||
            !AddAccessAllowedAce(list, ACL_REVISION, rights, sid) ||
            !InitializeSecurityDescriptor(&descriptor, SECURITY_DESCRIPTOR_REVISION) ||
            !SetSecurityDescriptorDacl(&descriptor, TRUE, list, FALSE)) return false;
        attributes.lpSecurityDescriptor = &descriptor;
        return true;
    }
};

bool validKey(const wchar_t *key) {
    if (!key || wcslen(key) != 36) return false;
    for (size_t index = 0; index < 36; ++index) {
        const auto letter = key[index];
        if (index == 8 || index == 13 || index == 18 || index == 23) {
            if (letter != L'-') return false;
        } else if (!((letter >= L'0' && letter <= L'9') || (letter >= L'A' && letter <= L'F') ||
                     (letter >= L'a' && letter <= L'f'))) return false;
    }
    return true;
}

constexpr DWORD mutexRights = SYNCHRONIZE | MUTEX_MODIFY_STATE;
constexpr DWORD mappingRights = SECTION_MAP_READ | SECTION_MAP_WRITE;
constexpr size_t maxFrameBytes = CraCefFrameMaxWidth * CraCefFrameMaxHeight * 4;

struct FrameMemory {
    uint64_t sequence;
    int32_t width;
    int32_t height;
    unsigned char pixels[maxFrameBytes];
};

bool validSize(int32_t width, int32_t height) {
    return width > 0 && width <= CraCefFrameMaxWidth && height > 0 && height <= CraCefFrameMaxHeight;
}

std::wstring quoteArgument(const std::wstring &argument) {
    std::wstring result = L"\"";
    size_t slashes = 0;
    for (const auto value : argument) {
        if (value == L'\\') { ++slashes; continue; }
        result.append(value == L'\"' ? 2 * slashes + 1 : slashes, L'\\');
        result.push_back(value);
        slashes = 0;
    }
    result.append(2 * slashes, L'\\');
    result.push_back(L'\"');
    return result;
}
} // namespace

struct CraCefFrame {
    Handle lock;
    Handle section;
    FrameMemory *view = nullptr;
    bool writer = false;
    bool abandoned = false;
    ~CraCefFrame() { if (view) UnmapViewOfFile(view); }
};

namespace {
CraCefFrame *openFrame(const uint16_t *sessionKey, bool writer) {
    const auto key = reinterpret_cast<const wchar_t *>(sessionKey);
    if (!validKey(key)) return nullptr;
    const auto name = std::wstring(L"Local\\Cra.CEF.Frame.") + key;
    const auto lockName = name + L".mutex";
    auto frame = std::make_unique<CraCefFrame>();
    frame->writer = writer;
    if (writer) {
        frame->lock.value = OpenMutexW(mutexRights, FALSE, lockName.c_str());
        frame->section.value = OpenFileMappingW(FILE_MAP_WRITE, FALSE, name.c_str());
    } else {
        UserOnlyAccess lockAccess, mappingAccess;
        if (!lockAccess.initialize(mutexRights) || !mappingAccess.initialize(mappingRights)) return nullptr;
        frame->lock.value = CreateMutexExW(&lockAccess.attributes, lockName.c_str(), 0, mutexRights);
        if (!frame->lock.value || GetLastError() == ERROR_ALREADY_EXISTS) return nullptr;
        frame->section.value = CreateFileMappingW(INVALID_HANDLE_VALUE, &mappingAccess.attributes, PAGE_READWRITE,
                                                   0, static_cast<DWORD>(sizeof(FrameMemory)), name.c_str());
        if (!frame->section.value || GetLastError() == ERROR_ALREADY_EXISTS) return nullptr;
    }
    if (!frame->lock.value || !frame->section.value) return nullptr;
    frame->view = static_cast<FrameMemory *>(MapViewOfFile(frame->section.value, writer ? FILE_MAP_WRITE : FILE_MAP_READ,
                                                           0, 0, sizeof(FrameMemory)));
    return frame->view ? frame.release() : nullptr;
}
} // namespace

CraCefFrame *craCefFrameCreate(const uint16_t *sessionKey) {
    try { return openFrame(sessionKey, false); } catch (...) { return nullptr; }
}

CraCefFrame *craCefFrameOpenWriter(const uint16_t *sessionKey) {
    try { return openFrame(sessionKey, true); } catch (...) { return nullptr; }
}

void craCefFrameRelease(CraCefFrame *frame) { delete frame; }

int craCefFrameWrite(CraCefFrame *frame, const void *pixels, int32_t width, int32_t height) {
    if (!frame || !frame->writer || !pixels || !validSize(width, height)) return 0;
    const DWORD locked = WaitForSingleObject(frame->lock.value, 4);
    if (locked != WAIT_OBJECT_0 && locked != WAIT_ABANDONED) return 0;
    auto &view = *frame->view;
    std::memcpy(view.pixels, pixels, static_cast<size_t>(width) * height * 4);
    view.width = width;
    view.height = height;
    ++view.sequence;
    ReleaseMutex(frame->lock.value);
    return 1;
}

int craCefFrameRead(CraCefFrame *frame, uint64_t after, CraCefFrameSnapshot *snapshot) {
    if (!snapshot) return 0;
    *snapshot = {};
    if (!frame || frame->writer || frame->abandoned) return 0;
    const DWORD locked = WaitForSingleObject(frame->lock.value, 0);
    if (locked == WAIT_ABANDONED) {
        // The writer may have died halfway through the previous frame.
        frame->abandoned = true;
        ReleaseMutex(frame->lock.value);
        return 0;
    }
    if (locked != WAIT_OBJECT_0) return 0;
    const auto &view = *frame->view;
    if (view.sequence > after && validSize(view.width, view.height)) {
        const size_t size = static_cast<size_t>(view.width) * view.height * 4;
        if (auto pixels = std::malloc(size)) {
            std::memcpy(pixels, view.pixels, size);
            *snapshot = {view.sequence, view.width, view.height, pixels};
        }
    }
    ReleaseMutex(frame->lock.value);
    return snapshot->pixels != nullptr;
}

struct CraCefProcess {
    Handle process;
    Handle job;
    PTP_TIMER timer = nullptr;
    std::mutex timerLock;
    uint64_t expiresAt = 0;

    static void setTimer(PTP_TIMER timer, uint32_t milliseconds) {
        const auto ticks = -static_cast<int64_t>(milliseconds) * 10000;
        ULARGE_INTEGER stamp{};
        stamp.QuadPart = static_cast<uint64_t>(ticks);
        FILETIME duration{stamp.LowPart, stamp.HighPart};
        SetThreadpoolTimer(timer, milliseconds ? &duration : nullptr, 0, 0);
    }

    static void CALLBACK deadline(PTP_CALLBACK_INSTANCE, void *context, PTP_TIMER) {
        const auto child = static_cast<CraCefProcess *>(context);
        {
            const std::lock_guard guard(child->timerLock);
            if (!child->expiresAt) return;
            const auto now = GetTickCount64();
            if (now < child->expiresAt) {
                setTimer(child->timer, static_cast<uint32_t>(child->expiresAt - now));
                return;
            }
            child->expiresAt = 0;
        }
        if (WaitForSingleObject(child->process.value, 0) == WAIT_TIMEOUT) TerminateJobObject(child->job.value, 1);
    }

    ~CraCefProcess() {
        if (!timer) return;
        {
            const std::lock_guard guard(timerLock);
            expiresAt = 0;
            setTimer(timer, 0);
        }
        WaitForThreadpoolTimerCallbacks(timer, TRUE);
        CloseThreadpoolTimer(timer);
    }
};

CraCefProcess *craCefProcessStart(const uint16_t *helper, const uint16_t *directory,
                                 const uint16_t *sessionKey, uint16_t fixturePort) {
    const auto executable = reinterpret_cast<const wchar_t *>(helper);
    const auto browserDirectory = reinterpret_cast<const wchar_t *>(directory);
    const auto key = reinterpret_cast<const wchar_t *>(sessionKey);
    if (!executable || !browserDirectory || !validKey(key) || !fixturePort) return nullptr;
    try {
        auto child = std::make_unique<CraCefProcess>();
        child->job.value = CreateJobObjectW(nullptr, nullptr);
        JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits{};
        limits.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
        if (!child->job.value || !SetInformationJobObject(child->job.value, JobObjectExtendedLimitInformation,
                                                          &limits, sizeof(limits))) return nullptr;
        child->timer = CreateThreadpoolTimer(CraCefProcess::deadline, child.get(), nullptr);
        if (!child->timer) return nullptr;
        std::wstring command = quoteArgument(executable) + L" " +
            quoteArgument(std::wstring(L"--cra-page=") + browserDirectory) + L" " +
            quoteArgument(std::wstring(L"--cra-frame=") + key) + L" --cra-fixture-port=" + std::to_wstring(fixturePort);
        const auto working = std::filesystem::path(executable).parent_path();
        STARTUPINFOW startup{sizeof(STARTUPINFOW)};
        PROCESS_INFORMATION process{};
        if (!CreateProcessW(executable, command.data(), nullptr, nullptr, FALSE, CREATE_NO_WINDOW | CREATE_SUSPENDED,
                            nullptr, working.c_str(), &startup, &process)) return nullptr;
        child->process.value = process.hProcess;
        Handle thread;
        thread.value = process.hThread;
        if (!AssignProcessToJobObject(child->job.value, child->process.value)) {
            TerminateProcess(child->process.value, 1);
            return nullptr;
        }
        if (ResumeThread(thread.value) == static_cast<DWORD>(-1)) return nullptr;
        craCefProcessSetTimeout(child.get(), 15000);
        return child.release();
    } catch (...) {
        return nullptr;
    }
}

void craCefProcessSetTimeout(CraCefProcess *process, uint32_t milliseconds) {
    if (!process || !process->timer) return;
    const std::lock_guard guard(process->timerLock);
    process->expiresAt = milliseconds ? GetTickCount64() + milliseconds : 0;
    CraCefProcess::setTimer(process->timer, milliseconds);
}

int craCefProcessIsRunning(CraCefProcess *process) {
    return process && WaitForSingleObject(process->process.value, 0) == WAIT_TIMEOUT;
}

void craCefProcessRelease(CraCefProcess *process) { delete process; }
