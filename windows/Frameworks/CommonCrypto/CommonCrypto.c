#define WIN32_LEAN_AND_MEAN
#define WIN32_NO_STATUS
#include <windows.h>
#undef WIN32_NO_STATUS
#include <ntstatus.h>
#include <bcrypt.h>
#include <limits.h>
#include <string.h>

#include "CommonCrypto.h"

static CCCryptorStatus commonStatus(NTSTATUS status) {
    switch (status) {
        case STATUS_SUCCESS: return kCCSuccess;
        case STATUS_INVALID_PARAMETER: return kCCParamError;
        case STATUS_BUFFER_TOO_SMALL: return kCCBufferTooSmall;
        case STATUS_NO_MEMORY: return kCCMemoryFailure;
        case STATUS_INVALID_BUFFER_SIZE: return kCCAlignmentError;
        case STATUS_DATA_ERROR: return kCCDecodeError;
        case STATUS_NOT_SUPPORTED: return kCCUnimplemented;
        default: return kCCUnspecifiedError;
    }
}

CCCryptorStatus CCCrypt(CCOperation operation, CCAlgorithm algorithm, CCOptions options,
                       const void *key, size_t keyLength, const void *iv,
                       const void *input, size_t inputLength, void *output, size_t outputLength,
                       size_t *moved) {
    if (!moved) return kCCParamError;
    *moved = 0;
    if (algorithm != kCCAlgorithmAES || (options & ~((CCOptions)kCCOptionPKCS7Padding))) return kCCUnimplemented;
    if (operation != kCCEncrypt && operation != kCCDecrypt) return kCCParamError;
    if (!key || (!input && inputLength) || (!output && outputLength)) return kCCParamError;
    if (keyLength != 16 && keyLength != 24 && keyLength != 32) return kCCKeySizeError;
    if (inputLength > ULONG_MAX || outputLength > ULONG_MAX) return kCCOverflow;

    const BOOL encrypt = operation == kCCEncrypt;
    const BOOL padded = (options & kCCOptionPKCS7Padding) != 0;
    if ((!encrypt || !padded) && inputLength % kCCBlockSizeAES128) return kCCAlignmentError;
    if (!inputLength && !padded) return kCCSuccess;
    if (!inputLength && !encrypt) return kCCDecodeError;
    if (!output) return kCCBufferTooSmall;

    BCRYPT_ALG_HANDLE provider = NULL;
    BCRYPT_KEY_HANDLE aesKey = NULL;
    NTSTATUS status = BCryptOpenAlgorithmProvider(&provider, BCRYPT_AES_ALGORITHM, NULL, 0);
    if (status == STATUS_SUCCESS) {
        // CNG owns the key-object buffer when no caller storage is supplied.
        static const WCHAR mode[] = BCRYPT_CHAIN_MODE_CBC;
        status = BCryptSetProperty(provider, BCRYPT_CHAINING_MODE, (PUCHAR)mode, sizeof(mode), 0);
        if (status == STATUS_SUCCESS) {
            status = BCryptGenerateSymmetricKey(provider, &aesKey, NULL, 0, (PUCHAR)key, (ULONG)keyLength, 0);
        }
    }
    CCCryptorStatus result = commonStatus(status);
    if (status == STATUS_SUCCESS) {
        // CNG mutates its IV. A missing IV has CommonCrypto's all-zero CBC value.
        UCHAR mutableIV[kCCBlockSizeAES128] = {0};
        UCHAR empty = 0;
        ULONG written = 0;
        if (iv) memcpy(mutableIV, iv, sizeof(mutableIV));
        PUCHAR bytes = input ? (PUCHAR)input : &empty;
        const ULONG flags = padded ? BCRYPT_BLOCK_PADDING : 0;
        status = encrypt
            ? BCryptEncrypt(aesKey, bytes, (ULONG)inputLength, NULL, mutableIV, sizeof(mutableIV),
                            output, (ULONG)outputLength, &written, flags)
            : BCryptDecrypt(aesKey, bytes, (ULONG)inputLength, NULL, mutableIV, sizeof(mutableIV),
                            output, (ULONG)outputLength, &written, flags);
        result = commonStatus(status);
        if (status == STATUS_SUCCESS) *moved = written;
        else if (!encrypt && result == kCCDecodeError) {
            SecureZeroMemory(output, inputLength < outputLength ? inputLength : outputLength);
        }
        SecureZeroMemory(mutableIV, sizeof(mutableIV));
    }
    if (aesKey) BCryptDestroyKey(aesKey);
    if (provider) BCryptCloseAlgorithmProvider(provider, 0);
    return result;
}

int CCKeyDerivationPBKDF(CCPBKDFAlgorithm algorithm, const char *password, size_t passwordLength,
                        const uint8_t *salt, size_t saltLength, CCPseudoRandomAlgorithm prf,
                        unsigned rounds, uint8_t *derivedKey, size_t derivedKeyLength) {
    if (algorithm != kCCPBKDF2 || prf != kCCPRFHmacAlgSHA1) return kCCParamError;
    if (!password || (!salt && saltLength) || !rounds || !derivedKey || !derivedKeyLength) return kCCParamError;
    if (passwordLength > ULONG_MAX || saltLength > ULONG_MAX || derivedKeyLength > ULONG_MAX) return kCCOverflow;

    BCRYPT_ALG_HANDLE sha1 = NULL;
    NTSTATUS status = BCryptOpenAlgorithmProvider(&sha1, BCRYPT_SHA1_ALGORITHM, NULL, BCRYPT_ALG_HANDLE_HMAC_FLAG);
    if (status == STATUS_SUCCESS) {
        status = BCryptDeriveKeyPBKDF2(sha1, (PUCHAR)password, (ULONG)passwordLength, (PUCHAR)salt,
                                       (ULONG)saltLength, rounds, derivedKey, (ULONG)derivedKeyLength, 0);
        BCryptCloseAlgorithmProvider(sha1, 0);
        if (status != STATUS_SUCCESS) SecureZeroMemory(derivedKey, derivedKeyLength);
    }
    return commonStatus(status);
}
