/*
 * hlproto_test - unit tests for the protocol codec. Exit status 0 when all pass.
 * Runs on any host; big-endian (PowerPC) and little-endian results must match.
 */
#include "hlproto.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int failures, checks;

#define CHECK(cond) do { \
    checks++; \
    if (!(cond)) { failures++; fprintf(stderr, "%s:%d: FAILED: %s\n", __FILE__, __LINE__, #cond); } \
} while (0)

static void test_endian(void)
{
    uint8_t b[4];

    hl_put16(b, 0x1234);
    CHECK(b[0] == 0x12 && b[1] == 0x34);
    CHECK(hl_get16(b) == 0x1234);
    hl_put32(b, 0xA1B2C3D4u);
    CHECK(b[0] == 0xA1 && b[1] == 0xB2 && b[2] == 0xC3 && b[3] == 0xD4);
    CHECK(hl_get32(b) == 0xA1B2C3D4u);
}

/* A Login transaction must come out byte for byte as the protocol describes. */
static void test_login_bytes(void)
{
    static const uint8_t expected[] = {
        0x00, 0x00, 0x00, 0x6B,             /* flags, is_reply, type 107 */
        0x00, 0x00, 0x00, 0x07,             /* id 7 */
        0x00, 0x00, 0x00, 0x00,             /* error */
        0x00, 0x00, 0x00, 0x13,             /* total size 19 */
        0x00, 0x00, 0x00, 0x13,             /* data size 19 */
        0x00, 0x03,                         /* 3 fields */
        0x00, 0x69, 0x00, 0x02, 0x9E, 0x9B, /* login "ad" -> 255-'a', 255-'d' */
        0x00, 0x6A, 0x00, 0x01, 0xCE,       /* password "1" -> 255-'1' */
        0x00, 0xA0, 0x00, 0x02, 0x00, 0xBE  /* version 190 */
    };
    hl_txbuf b;

    hl_txbuf_init(&b);
    hl_tx_begin(&b, HL_TRAN_LOGIN, 7, 0, 0);
    hl_tx_add_obfuscated(&b, HL_FIELD_USER_LOGIN, "ad", 2);
    hl_tx_add_obfuscated(&b, HL_FIELD_USER_PASSWORD, "1", 1);
    hl_tx_add_int(&b, HL_FIELD_VERSION, 190);
    CHECK(hl_tx_end(&b) == HL_OK);
    CHECK(b.len == sizeof expected);
    CHECK(b.len == sizeof expected && memcmp(b.data, expected, sizeof expected) == 0);
    hl_txbuf_free(&b);
}

/* No fields still sends the 2-byte field count (mobius needs at least 22 bytes). */
static void test_empty(void)
{
    hl_txbuf b;
    hl_tx tx;

    hl_txbuf_init(&b);
    hl_tx_begin(&b, HL_TRAN_GET_USER_NAME_LIST, 1, 0, 0);
    CHECK(hl_tx_end(&b) == HL_OK);
    CHECK(b.len == 22);
    CHECK(hl_get32(b.data + 12) == 2 && hl_get32(b.data + 16) == 2);
    CHECK(hl_tx_parse(b.data, b.len, &tx) == HL_OK);
    CHECK(tx.type == HL_TRAN_GET_USER_NAME_LIST && tx.nfields == 0);
    hl_tx_free(&tx);
    hl_txbuf_free(&b);

    /* A server reply with data size 0 parses too. */
    {
        uint8_t raw[HL_HEADER_SIZE] = { 0, 1, 0, 0, 0, 0, 0, 9 };
        CHECK(hl_tx_parse(raw, sizeof raw, &tx) == HL_OK);
        CHECK(tx.is_reply == 1 && tx.id == 9 && tx.nfields == 0);
        hl_tx_free(&tx);
    }
}

static void test_roundtrip(void)
{
    hl_txbuf b;
    hl_tx tx;
    const hl_field *f;
    uint32_t v;
    char big[300];

    memset(big, 'x', sizeof big);
    hl_txbuf_init(&b);
    hl_tx_begin(&b, HL_TRAN_CHAT_MSG, 0x01020304u, 1, 5);
    hl_tx_add_cstr(&b, HL_FIELD_DATA, "\r  guest:  hello");
    hl_tx_add_int(&b, HL_FIELD_USER_ID, 3);
    hl_tx_add_int(&b, HL_FIELD_CHAT_ID, 0x12345678u);
    hl_tx_add(&b, HL_FIELD_DATA, big, sizeof big);
    hl_tx_add(&b, HL_FIELD_FILE_NAME, NULL, 0);
    CHECK(hl_tx_end(&b) == HL_OK);
    CHECK(hl_tx_frame_size(b.data, b.len) == (long)b.len);
    CHECK(hl_tx_frame_size(b.data, 19) == 0);

    CHECK(hl_tx_parse(b.data, b.len, &tx) == HL_OK);
    CHECK(tx.type == HL_TRAN_CHAT_MSG && tx.id == 0x01020304u && tx.is_reply == 1 && tx.error == 5);
    CHECK(tx.nfields == 5);
    f = hl_tx_find(&tx, HL_FIELD_DATA);
    CHECK(f && f->len == 16 && memcmp(f->data, "\r  guest:  hello", 16) == 0);
    f = hl_tx_find_next(&tx, f, HL_FIELD_DATA);
    CHECK(f && f->len == sizeof big && f->data[0] == 'x' && f->data[sizeof big - 1] == 'x');
    CHECK(hl_tx_find_next(&tx, f, HL_FIELD_DATA) == NULL);
    CHECK(hl_tx_uint(&tx, HL_FIELD_USER_ID, 99) == 3);
    f = hl_tx_find(&tx, HL_FIELD_USER_ID);
    CHECK(f && f->len == 2);
    f = hl_tx_find(&tx, HL_FIELD_CHAT_ID);
    CHECK(f && f->len == 4 && hl_field_uint(f, &v) == 0 && v == 0x12345678u);
    f = hl_tx_find(&tx, HL_FIELD_FILE_NAME);
    CHECK(f && f->len == 0);
    CHECK(hl_tx_uint(&tx, HL_FIELD_FILE_NAME, 42) == 42);   /* 0-length int: default */
    CHECK(hl_tx_uint(&tx, HL_FIELD_USER_FLAGS, 42) == 42);  /* absent: default */
    hl_tx_free(&tx);
    hl_txbuf_free(&b);
}

static void test_user_info(void)
{
    static const uint8_t field_data[] = {
        0x00, 0x05, 0x01, 0x9E, 0x00, 0x02, 0x00, 0x05, 'g', 'u', 'e', 's', 't'
    };
    hl_field f;
    hl_user u;
    hl_txbuf b;
    hl_tx tx;

    f.id = HL_FIELD_USER_NAME_WITH_INFO;
    f.len = sizeof field_data;
    f.data = field_data;
    CHECK(hl_parse_user_info(&f, &u) == 0);
    CHECK(u.id == 5 && u.icon == 414 && u.flags == HL_USER_FLAG_ADMIN);
    CHECK(u.name_len == 5 && memcmp(u.name, "guest", 5) == 0);
    f.len = 12;                               /* name claims 5 bytes, only 4 there */
    CHECK(hl_parse_user_info(&f, &u) == -1);
    f.len = 7;
    CHECK(hl_parse_user_info(&f, &u) == -1);

    hl_txbuf_init(&b);
    hl_tx_begin(&b, HL_TRAN_NOTIFY_CHANGE_USER, 0, 0, 0);
    hl_tx_add_cstr(&b, HL_FIELD_USER_NAME, "bob");
    hl_tx_add_int(&b, HL_FIELD_USER_ID, 9);
    hl_tx_add_int(&b, HL_FIELD_USER_ICON_ID, 128);
    hl_tx_add_int(&b, HL_FIELD_USER_FLAGS, 1);
    CHECK(hl_tx_end(&b) == HL_OK);
    CHECK(hl_tx_parse(b.data, b.len, &tx) == HL_OK);
    CHECK(hl_tx_user(&tx, &u) == 0);
    CHECK(u.id == 9 && u.icon == 128 && u.flags == 1 && u.name_len == 3);
    hl_tx_free(&tx);
    hl_txbuf_free(&b);
}

/* Hostile or broken input must be rejected, never read out of bounds. */
static void test_malformed(void)
{
    uint8_t raw[64];
    hl_tx tx;
    hl_txbuf b;
    size_t cut;

    /* Valid two-field transaction to mutilate. */
    hl_txbuf_init(&b);
    hl_tx_begin(&b, HL_TRAN_CHAT_MSG, 1, 0, 0);
    hl_tx_add_cstr(&b, HL_FIELD_DATA, "hi");
    hl_tx_add_int(&b, HL_FIELD_USER_ID, 1);
    CHECK(hl_tx_end(&b) == HL_OK);
    CHECK(b.len <= sizeof raw);
    memcpy(raw, b.data, b.len);

    /* Any truncation of the buffer fails cleanly. */
    for (cut = 0; cut < b.len; cut++)
        CHECK(hl_tx_parse(raw, cut, &tx) != HL_OK);

    /* Field count larger than what follows. */
    hl_put16(raw + 20, 50);
    CHECK(hl_tx_parse(raw, b.len, &tx) == HL_ERR_FORMAT);
    hl_put16(raw + 20, 2);

    /* A field length running past the end. */
    hl_put16(raw + 24, 200);
    CHECK(hl_tx_parse(raw, b.len, &tx) == HL_ERR_FORMAT);
    hl_put16(raw + 24, 2);
    CHECK(hl_tx_parse(raw, b.len, &tx) == HL_OK);
    hl_tx_free(&tx);

    /* Absurd sizes, and split transactions. */
    hl_put32(raw + 12, 0x7FFFFFFFu);
    hl_put32(raw + 16, 0x7FFFFFFFu);
    CHECK(hl_tx_frame_size(raw, b.len) == HL_ERR_TOOBIG);
    hl_put32(raw + 12, 100);
    hl_put32(raw + 16, 50);
    CHECK(hl_tx_frame_size(raw, b.len) == HL_ERR_SPLIT);

    /* Data size 1 (no room for the field count). */
    hl_put32(raw + 12, 1);
    hl_put32(raw + 16, 1);
    CHECK(hl_tx_parse(raw, HL_HEADER_SIZE + 1, &tx) == HL_ERR_FORMAT);
    hl_txbuf_free(&b);

    /* Oversized field on the way out. */
    {
        char *huge = (char *)calloc(1, 70000);
        hl_txbuf_init(&b);
        hl_tx_begin(&b, HL_TRAN_CHAT_SEND, 1, 0, 0);
        hl_tx_add(&b, HL_FIELD_DATA, huge, 70000);
        hl_tx_add_cstr(&b, HL_FIELD_DATA, "after");    /* ignored after the error */
        CHECK(hl_tx_end(&b) == HL_ERR_TOOBIG);
        hl_txbuf_free(&b);
        free(huge);
    }
}

int main(void)
{
    test_endian();
    test_login_bytes();
    test_empty();
    test_roundtrip();
    test_user_info();
    test_malformed();
    printf("hlproto_test: %d checks, %d failed\n", checks, failures);
    return failures ? 1 : 0;
}
