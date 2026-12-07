/*
 * hlproto.h - Hotline protocol: transaction encoding and decoding.
 *
 * Pure byte handling, no I/O. Written for Apple's gcc 4.0/4.2 on Mac OS X 10.5
 * (PowerPC) as well as modern compilers, so it sticks to C99 and stdint.h.
 *
 * Wire format (all integers big-endian):
 *   header (20 bytes): flags u8, is_reply u8, type u16, id u32, error u32,
 *                      total_size u32, data_size u32
 *   data:              field count u16, then per field: id u16, size u16, bytes
 */
#ifndef HLPROTO_H
#define HLPROTO_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define HL_HEADER_SIZE      20
#define HL_HANDSHAKE_SIZE   12
#define HL_HANDSHAKE_REPLY  8
#define HL_DEFAULT_PORT     5500
/* Refuse transactions bigger than this (a hostile server could claim 4 GB). */
#define HL_MAX_TX_DATA      (16u * 1024u * 1024u)
/* What we announce in the Login transaction's Version field. */
#define HL_CLIENT_VERSION   190

/* Transaction types. */
enum {
    HL_TRAN_ERROR                   = 100,
    HL_TRAN_GET_MSGS                = 101,
    HL_TRAN_NEW_MSG                 = 102,
    HL_TRAN_OLD_POST_NEWS           = 103,
    HL_TRAN_SERVER_MSG              = 104,
    HL_TRAN_CHAT_SEND               = 105,
    HL_TRAN_CHAT_MSG                = 106,
    HL_TRAN_LOGIN                   = 107,
    HL_TRAN_SEND_INSTANT_MSG        = 108,
    HL_TRAN_SHOW_AGREEMENT          = 109,
    HL_TRAN_DISCONNECT_USER         = 110,
    HL_TRAN_DISCONNECT_MSG          = 111,
    HL_TRAN_INVITE_NEW_CHAT         = 112,
    HL_TRAN_INVITE_TO_CHAT          = 113,
    HL_TRAN_REJECT_CHAT_INVITE      = 114,
    HL_TRAN_JOIN_CHAT               = 115,
    HL_TRAN_LEAVE_CHAT              = 116,
    HL_TRAN_NOTIFY_CHAT_CHANGE_USER = 117,
    HL_TRAN_NOTIFY_CHAT_DELETE_USER = 118,
    HL_TRAN_NOTIFY_CHAT_SUBJECT     = 119,
    HL_TRAN_SET_CHAT_SUBJECT        = 120,
    HL_TRAN_AGREED                  = 121,
    HL_TRAN_SERVER_BANNER           = 122,
    HL_TRAN_GET_FILE_NAME_LIST      = 200,
    HL_TRAN_DOWNLOAD_FILE           = 202,
    HL_TRAN_UPLOAD_FILE             = 203,
    HL_TRAN_DELETE_FILE             = 204,
    HL_TRAN_NEW_FOLDER              = 205,
    HL_TRAN_GET_FILE_INFO           = 206,
    HL_TRAN_SET_FILE_INFO           = 207,
    HL_TRAN_MOVE_FILE               = 208,
    HL_TRAN_MAKE_FILE_ALIAS         = 209,
    HL_TRAN_DOWNLOAD_FOLDER         = 210,
    HL_TRAN_DOWNLOAD_INFO           = 211,
    HL_TRAN_DOWNLOAD_BANNER         = 212,
    HL_TRAN_UPLOAD_FOLDER           = 213,
    HL_TRAN_GET_USER_NAME_LIST      = 300,
    HL_TRAN_NOTIFY_CHANGE_USER      = 301,
    HL_TRAN_NOTIFY_DELETE_USER      = 302,
    HL_TRAN_GET_CLIENT_INFO_TEXT    = 303,
    HL_TRAN_SET_CLIENT_USER_INFO    = 304,
    HL_TRAN_LIST_USERS              = 348,
    HL_TRAN_UPDATE_USER             = 349,
    HL_TRAN_NEW_USER                = 350,
    HL_TRAN_DELETE_USER             = 351,
    HL_TRAN_GET_USER                = 352,
    HL_TRAN_SET_USER                = 353,
    HL_TRAN_USER_ACCESS             = 354,
    HL_TRAN_USER_BROADCAST          = 355,
    HL_TRAN_GET_NEWS_CAT_NAME_LIST  = 370,
    HL_TRAN_GET_NEWS_ART_NAME_LIST  = 371,
    HL_TRAN_DEL_NEWS_ITEM           = 380,
    HL_TRAN_NEW_NEWS_FOLDER         = 381,
    HL_TRAN_NEW_NEWS_CAT            = 382,
    HL_TRAN_GET_NEWS_ART_DATA       = 400,
    HL_TRAN_POST_NEWS_ART           = 410,
    HL_TRAN_DEL_NEWS_ART            = 411,
    HL_TRAN_KEEP_ALIVE              = 500
};

/* Field IDs. */
enum {
    HL_FIELD_ERROR_TEXT             = 100,
    HL_FIELD_DATA                   = 101,
    HL_FIELD_USER_NAME              = 102,
    HL_FIELD_USER_ID                = 103,
    HL_FIELD_USER_ICON_ID           = 104,
    HL_FIELD_USER_LOGIN             = 105,
    HL_FIELD_USER_PASSWORD          = 106,
    HL_FIELD_REF_NUM                = 107,
    HL_FIELD_TRANSFER_SIZE          = 108,
    HL_FIELD_CHAT_OPTIONS           = 109,
    HL_FIELD_USER_ACCESS            = 110,
    HL_FIELD_USER_ALIAS             = 111,
    HL_FIELD_USER_FLAGS             = 112,
    HL_FIELD_OPTIONS                = 113,
    HL_FIELD_CHAT_ID                = 114,
    HL_FIELD_CHAT_SUBJECT           = 115,
    HL_FIELD_WAITING_COUNT          = 116,
    HL_FIELD_SERVER_AGREEMENT       = 150,
    HL_FIELD_SERVER_BANNER          = 151,
    HL_FIELD_SERVER_BANNER_TYPE     = 152,
    HL_FIELD_SERVER_BANNER_URL      = 153,
    HL_FIELD_NO_SERVER_AGREEMENT    = 154,
    HL_FIELD_VERSION                = 160,
    HL_FIELD_COMMUNITY_BANNER_ID    = 161,
    HL_FIELD_SERVER_NAME            = 162,
    HL_FIELD_FILE_NAME_WITH_INFO    = 200,
    HL_FIELD_FILE_NAME              = 201,
    HL_FIELD_FILE_PATH              = 202,
    HL_FIELD_FILE_RESUME_DATA       = 203,
    HL_FIELD_FILE_TRANSFER_OPTIONS  = 204,
    HL_FIELD_FILE_TYPE_STRING       = 205,
    HL_FIELD_FILE_CREATOR_STRING    = 206,
    HL_FIELD_FILE_SIZE              = 207,
    HL_FIELD_FILE_CREATE_DATE       = 208,
    HL_FIELD_FILE_MODIFY_DATE       = 209,
    HL_FIELD_FILE_COMMENT           = 210,
    HL_FIELD_FILE_NEW_NAME          = 211,
    HL_FIELD_FILE_NEW_PATH          = 212,
    HL_FIELD_FILE_TYPE              = 213,
    HL_FIELD_QUOTING_MSG            = 214,
    HL_FIELD_AUTOMATIC_RESPONSE     = 215,
    HL_FIELD_FOLDER_ITEM_COUNT      = 220,
    HL_FIELD_USER_NAME_WITH_INFO    = 300,
    HL_FIELD_NEWS_CAT_GUID          = 319,
    HL_FIELD_NEWS_CAT_LIST_DATA     = 320,
    HL_FIELD_NEWS_ART_LIST_DATA     = 321,
    HL_FIELD_NEWS_CAT_NAME          = 322,
    HL_FIELD_NEWS_CAT_LIST_DATA15   = 323,
    HL_FIELD_NEWS_PATH              = 325,
    HL_FIELD_NEWS_ART_ID            = 326,
    HL_FIELD_NEWS_ART_DATA_FLAVOR   = 327,
    HL_FIELD_NEWS_ART_TITLE         = 328,
    HL_FIELD_NEWS_ART_POSTER        = 329,
    HL_FIELD_NEWS_ART_DATE          = 330,
    HL_FIELD_NEWS_ART_PREV_ART      = 331,
    HL_FIELD_NEWS_ART_NEXT_ART      = 332,
    HL_FIELD_NEWS_ART_DATA          = 333,
    HL_FIELD_NEWS_ART_FLAGS         = 334,
    HL_FIELD_NEWS_ART_PARENT_ART    = 335,
    HL_FIELD_NEWS_ART_FIRST_CHILD   = 336,
    HL_FIELD_NEWS_ART_RECURSE_DEL   = 337
};

/* User flags (field 112), as bits. */
enum {
    HL_USER_FLAG_AWAY          = 1 << 0,
    HL_USER_FLAG_ADMIN         = 1 << 1,
    HL_USER_FLAG_REFUSE_PM     = 1 << 2,
    HL_USER_FLAG_REFUSE_PCHAT  = 1 << 3
};

/* User options (field 113 in Agreed / Set Client User Info), as bits. */
enum {
    HL_USER_OPT_REFUSE_PM      = 1 << 0,
    HL_USER_OPT_REFUSE_PCHAT   = 1 << 1,
    HL_USER_OPT_AUTO_RESPONSE  = 1 << 2
};

/* Error codes returned by this library (negative). */
enum {
    HL_OK          = 0,
    HL_ERR_NOMEM   = -1,
    HL_ERR_TOOBIG  = -2,   /* field over 65535 bytes, or transaction over HL_MAX_TX_DATA */
    HL_ERR_FORMAT  = -3,   /* malformed transaction */
    HL_ERR_SPLIT   = -4    /* multi-part transaction (total size != data size): not supported */
};

/* ---- Big-endian helpers ---- */

uint16_t hl_get16(const uint8_t *p);
uint32_t hl_get32(const uint8_t *p);
void     hl_put16(uint8_t *p, uint16_t v);
void     hl_put32(uint8_t *p, uint32_t v);

/* ---- Building a transaction ----
 *
 *   hl_txbuf b;
 *   hl_txbuf_init(&b);
 *   hl_tx_begin(&b, HL_TRAN_CHAT_SEND, id, 0, 0);
 *   hl_tx_add(&b, HL_FIELD_DATA, text, len);
 *   if (hl_tx_end(&b) == HL_OK) send(b.data, b.len);
 *   hl_txbuf_free(&b);
 *
 * Errors are sticky: after a failed add, hl_tx_end returns the error.
 */
typedef struct {
    uint8_t  *data;
    size_t    len;
    size_t    cap;
    int       error;     /* first error, or HL_OK */
    uint16_t  nfields;
} hl_txbuf;

void hl_txbuf_init(hl_txbuf *b);
void hl_txbuf_free(hl_txbuf *b);
void hl_tx_begin(hl_txbuf *b, uint16_t type, uint32_t id, int is_reply, uint32_t error);
void hl_tx_add(hl_txbuf *b, uint16_t field, const void *data, size_t len);
/* Integers go out as 2 bytes when they fit, otherwise 4 (as the protocol says). */
void hl_tx_add_int(hl_txbuf *b, uint16_t field, uint32_t value);
void hl_tx_add_cstr(hl_txbuf *b, uint16_t field, const char *s);
/* Login and password are "encoded" by replacing each byte b with 255 - b. */
void hl_tx_add_obfuscated(hl_txbuf *b, uint16_t field, const void *data, size_t len);
int  hl_tx_end(hl_txbuf *b);

/* ---- Parsing a transaction ---- */

typedef struct {
    uint16_t        id;
    uint16_t        len;
    const uint8_t  *data;      /* points into the buffer that was parsed */
} hl_field;

typedef struct {
    uint8_t    flags;
    uint8_t    is_reply;
    uint16_t   type;
    uint32_t   id;
    uint32_t   error;
    uint32_t   total_size;
    uint32_t   data_size;
    uint16_t   nfields;
    hl_field  *fields;         /* malloc'd; free with hl_tx_free */
} hl_tx;

/* Header only (needs HL_HEADER_SIZE bytes). Returns HL_OK, HL_ERR_TOOBIG or HL_ERR_SPLIT. */
int hl_tx_parse_header(const uint8_t *hdr, hl_tx *tx);

/*
 * How many bytes the transaction starting at buf takes (header + data).
 * Returns that size, 0 if fewer than HL_HEADER_SIZE bytes are available,
 * or a negative HL_ERR_* for an unacceptable header.
 */
long hl_tx_frame_size(const uint8_t *buf, size_t len);

/*
 * Parse one complete transaction (header + data). The fields point into buf,
 * so buf must outlive tx. Returns HL_OK or a negative HL_ERR_*.
 * An empty data part (data_size 0) is valid and has no fields.
 */
int  hl_tx_parse(const uint8_t *buf, size_t len, hl_tx *tx);
void hl_tx_free(hl_tx *tx);

/* First field with this ID, or NULL. */
const hl_field *hl_tx_find(const hl_tx *tx, uint16_t id);
/* Next field with this ID after `prev` (NULL starts from the beginning). */
const hl_field *hl_tx_find_next(const hl_tx *tx, const hl_field *prev, uint16_t id);
/* Unsigned integer of 1, 2, 4 or 8 bytes (8: the low 32 bits). Returns 0 on success. */
int hl_field_uint(const hl_field *f, uint32_t *out);
/* Integer field value, or dflt when absent or malformed. */
uint32_t hl_tx_uint(const hl_tx *tx, uint16_t id, uint32_t dflt);

/* ---- Compound fields ---- */

typedef struct {
    uint16_t        id;
    uint16_t        icon;
    uint16_t        flags;
    uint16_t        name_len;
    const uint8_t  *name;      /* not NUL-terminated; points into the field */
} hl_user;

/* User Name with Info (field 300). Returns 0 on success, -1 if malformed. */
int hl_parse_user_info(const hl_field *f, hl_user *u);
/* User from separate fields 103/104/112/102 (Notify Change User). 0 if ID is present. */
int hl_tx_user(const hl_tx *tx, hl_user *u);

const char *hl_tran_name(uint16_t type);
const char *hl_strerror(int err);

#ifdef __cplusplus
}
#endif

#endif /* HLPROTO_H */
