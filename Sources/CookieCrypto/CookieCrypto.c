#include "CookieCrypto.h"

#include <CommonCrypto/CommonCryptor.h>
#include <CommonCrypto/CommonKeyDerivation.h>
#include <stdlib.h>
#include <string.h>

int decrypt_chrome_cookie(
    const uint8_t *encrypted,
    size_t encrypted_length,
    const uint8_t *password,
    size_t password_length,
    uint8_t **plaintext,
    size_t *plaintext_length) {
    static const uint8_t prefix[] = {'v', '1', '0'};
    static const uint8_t salt[] = "saltysalt";
    static const uint8_t iv[16] = {
        ' ', ' ', ' ', ' ', ' ', ' ', ' ', ' ',
        ' ', ' ', ' ', ' ', ' ', ' ', ' ', ' '
    };
    uint8_t key[kCCKeySizeAES128];

    if (!encrypted || !password || !plaintext || !plaintext_length ||
        encrypted_length <= sizeof(prefix) ||
        memcmp(encrypted, prefix, sizeof(prefix)) != 0) {
        return -1;
    }

    int derivation_status = CCKeyDerivationPBKDF(
        kCCPBKDF2,
        (const char *)password,
        password_length,
        salt,
        sizeof(salt) - 1,
        kCCPRFHmacAlgSHA1,
        1003,
        key,
        sizeof(key));
    if (derivation_status != kCCSuccess) {
        return derivation_status;
    }

    const uint8_t *ciphertext = encrypted + sizeof(prefix);
    size_t ciphertext_length = encrypted_length - sizeof(prefix);
    size_t capacity = ciphertext_length + kCCBlockSizeAES128;
    uint8_t *buffer = malloc(capacity);
    if (!buffer) {
        return -2;
    }

    size_t written = 0;
    CCCryptorStatus decrypt_status = CCCrypt(
        kCCDecrypt,
        kCCAlgorithmAES,
        kCCOptionPKCS7Padding,
        key,
        sizeof(key),
        iv,
        ciphertext,
        ciphertext_length,
        buffer,
        capacity,
        &written);
    memset(key, 0, sizeof(key));

    if (decrypt_status != kCCSuccess) {
        memset(buffer, 0, capacity);
        free(buffer);
        return decrypt_status;
    }

    *plaintext = buffer;
    *plaintext_length = written;
    return 0;
}

void free_cookie_plaintext(uint8_t *plaintext) {
    free(plaintext);
}
