#ifndef CRA_COMMON_CRYPTO_H
#define CRA_COMMON_CRYPTO_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef uint32_t CCOperation;
typedef uint32_t CCAlgorithm;
typedef uint32_t CCOptions;
typedef uint32_t CCPBKDFAlgorithm;
typedef uint32_t CCPseudoRandomAlgorithm;
typedef int32_t CCCryptorStatus;

enum {
    kCCEncrypt = 0,
    kCCDecrypt = 1,
    kCCAlgorithmAES = 0,
    kCCOptionPKCS7Padding = 1,
    kCCKeySizeAES128 = 16,
    kCCBlockSizeAES128 = 16,
    kCCPBKDF2 = 2,
    kCCPRFHmacAlgSHA1 = 1,
};

enum {
    kCCSuccess = 0,
    kCCParamError = -4300,
    kCCBufferTooSmall = -4301,
    kCCMemoryFailure = -4302,
    kCCAlignmentError = -4303,
    kCCDecodeError = -4304,
    kCCUnimplemented = -4305,
    kCCOverflow = -4306,
    kCCUnspecifiedError = -4308,
    kCCKeySizeError = -4310,
};

CCCryptorStatus CCCrypt(CCOperation operation, CCAlgorithm algorithm, CCOptions options,
                       const void *key, size_t keyLength, const void *iv,
                       const void *input, size_t inputLength, void *output, size_t outputLength,
                       size_t *moved);

int CCKeyDerivationPBKDF(CCPBKDFAlgorithm algorithm, const char *password, size_t passwordLength,
                        const uint8_t *salt, size_t saltLength, CCPseudoRandomAlgorithm prf,
                        unsigned rounds, uint8_t *derivedKey, size_t derivedKeyLength);

#ifdef __cplusplus
}
#endif

#endif
