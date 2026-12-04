#include "CraUpdateHost.h"
#include "NativeUpdate.h"

#include <bcrypt.h>

#include <algorithm>
#include <array>
#include <cstring>
#include <limits>

namespace {
constexpr DWORD digestSize = 32;
constexpr size_t coordinateSize = 32;
constexpr uint8_t p256SPKIHeader[] = {
    0x30, 0x59, 0x30, 0x13, 0x06, 0x07, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x02, 0x01,
    0x06, 0x08, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07, 0x03, 0x42, 0x00, 0x04
};

struct Algorithm {
    BCRYPT_ALG_HANDLE handle = nullptr;
    explicit Algorithm(const wchar_t *name) { BCryptOpenAlgorithmProvider(&handle, name, nullptr, 0); }
    ~Algorithm() { if (handle) BCryptCloseAlgorithmProvider(handle, 0); }
};

struct Hash {
    BCRYPT_HASH_HANDLE handle = nullptr;
    ~Hash() { if (handle) BCryptDestroyHash(handle); }
};

struct Key {
    BCRYPT_KEY_HANDLE handle = nullptr;
    ~Key() { if (handle) BCryptDestroyKey(handle); }
};

bool DecodeInteger(const uint8_t *&cursor, const uint8_t *end, uint8_t *destination) {
    if (end - cursor < 2 || *cursor++ != 0x02) return false;
    size_t length = *cursor++;
    if (length == 0 || length > coordinateSize + 1 || static_cast<size_t>(end - cursor) < length ||
        (*cursor & 0x80) != 0) return false;
    const uint8_t *next = cursor + length;
    if (length > 1 && *cursor == 0) {
        if ((cursor[1] & 0x80) == 0) return false;
        ++cursor;
        --length;
    }
    if (length > coordinateSize) return false;
    std::copy_n(cursor, length, destination + coordinateSize - length);
    cursor = next;
    return true;
}

bool DecodeSignature(const uint8_t *signature, size_t length, uint8_t *raw) {
    if (length < 8 || length > 72 || signature[0] != 0x30 || signature[1] != length - 2) return false;
    const uint8_t *cursor = signature + 2;
    const uint8_t *end = signature + length;
    return DecodeInteger(cursor, end, raw) &&
           DecodeInteger(cursor, end, raw + coordinateSize) && cursor == end;
}

int HexDigit(char digit) {
    if (digit >= '0' && digit <= '9') return digit - '0';
    if (digit >= 'A' && digit <= 'F') return digit - 'A' + 10;
    if (digit >= 'a' && digit <= 'f') return digit - 'a' + 10;
    return -1;
}
}

bool CraUpdateVerifySignature(const uint8_t *publicKey, size_t publicKeyLength,
                              const uint8_t *payload, size_t payloadLength,
                              const uint8_t *signature, size_t signatureLength) {
    if (!publicKey || !payload || !signature ||
        publicKeyLength != sizeof(p256SPKIHeader) + 2 * coordinateSize ||
        std::memcmp(publicKey, p256SPKIHeader, sizeof(p256SPKIHeader)) != 0 ||
        payloadLength > (std::numeric_limits<ULONG>::max)()) return false;

    std::array<uint8_t, 2 * coordinateSize> rawSignature{};
    if (!DecodeSignature(signature, signatureLength, rawSignature.data())) return false;

    Algorithm ecdsa(BCRYPT_ECDSA_P256_ALGORITHM);
    Algorithm sha256(BCRYPT_SHA256_ALGORITHM);
    if (!ecdsa.handle || !sha256.handle) return false;

    struct {
        BCRYPT_ECCKEY_BLOB header{BCRYPT_ECDSA_PUBLIC_P256_MAGIC, coordinateSize};
        uint8_t point[2 * coordinateSize];
    } blob;
    std::memcpy(blob.point, publicKey + sizeof(p256SPKIHeader), sizeof(blob.point));
    Key key;
    if (BCryptImportKeyPair(ecdsa.handle, nullptr, BCRYPT_ECCPUBLIC_BLOB, &key.handle,
                            reinterpret_cast<PUCHAR>(&blob), sizeof(blob), 0) < 0) return false;
    std::array<uint8_t, digestSize> digest{};
    if (BCryptHash(sha256.handle, nullptr, 0, const_cast<PUCHAR>(payload),
                   static_cast<ULONG>(payloadLength), digest.data(), digestSize) < 0) return false;
    return BCryptVerifySignature(key.handle, nullptr, digest.data(), digestSize,
                                 rawSignature.data(), static_cast<ULONG>(rawSignature.size()), 0) >= 0;
}

bool CraUpdate::VerifyFile(HANDLE file, uint64_t expectedSize, const char *expectedHash) {
    if (!expectedHash || std::strlen(expectedHash) != digestSize * 2) return false;
    LARGE_INTEGER size{};
    if (!GetFileSizeEx(file, &size) || size.QuadPart < 0 ||
        static_cast<uint64_t>(size.QuadPart) != expectedSize) return false;

    Algorithm sha256(BCRYPT_SHA256_ALGORITHM);
    Hash hash;
    if (!sha256.handle || BCryptCreateHash(sha256.handle, &hash.handle, nullptr, 0, nullptr, 0, 0) < 0) return false;
    std::array<uint8_t, 64 * 1024> bytes{};
    for (;;) {
        DWORD read = 0;
        if (!ReadFile(file, bytes.data(), static_cast<DWORD>(bytes.size()), &read, nullptr)) return false;
        if (read == 0) break;
        if (BCryptHashData(hash.handle, bytes.data(), read, 0) < 0) return false;
    }

    std::array<uint8_t, digestSize> digest{};
    if (BCryptFinishHash(hash.handle, digest.data(), digestSize, 0) < 0) return false;
    for (size_t index = 0; index < digest.size(); ++index) {
        int high = HexDigit(expectedHash[2 * index]);
        int low = HexDigit(expectedHash[2 * index + 1]);
        if (high < 0 || low < 0 || digest[index] != high * 16 + low) return false;
    }
    return true;
}
