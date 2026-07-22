#ifndef COOKIE_CRYPTO_H
#define COOKIE_CRYPTO_H

#include <stddef.h>
#include <stdint.h>

int decrypt_chrome_cookie(
    const uint8_t *encrypted,
    size_t encrypted_length,
    const uint8_t *password,
    size_t password_length,
    uint8_t **plaintext,
    size_t *plaintext_length);

void free_cookie_plaintext(uint8_t *plaintext);

#endif
