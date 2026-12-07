/*
 * hlproto.c - Hotline protocol: transaction encoding and decoding.
 */
#include "hlproto.h"

#include <stdlib.h>
#include <string.h>

/* ---- Big-endian helpers ---- */

uint16_t hl_get16(const uint8_t *p)
{
    return (uint16_t)(((uint16_t)p[0] << 8) | p[1]);
}

uint32_t hl_get32(const uint8_t *p)
{
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | p[3];
}

void hl_put16(uint8_t *p, uint16_t v)
{
    p[0] = (uint8_t)(v >> 8);
    p[1] = (uint8_t)v;
}

void hl_put32(uint8_t *p, uint32_t v)
{
    p[0] = (uint8_t)(v >> 24);
    p[1] = (uint8_t)(v >> 16);
    p[2] = (uint8_t)(v >> 8);
    p[3] = (uint8_t)v;
}

/* ---- Building ---- */

void hl_txbuf_init(hl_txbuf *b)
{
    memset(b, 0, sizeof *b);
}

void hl_txbuf_free(hl_txbuf *b)
{
    free(b->data);
    memset(b, 0, sizeof *b);
}

/* Make room for `more` bytes. Sets b->error on failure. */
static int reserve(hl_txbuf *b, size_t more)
{
    size_t need, cap;
    uint8_t *p;

    if (b->error)
        return -1;
    if (more > HL_MAX_TX_DATA || b->len > HL_MAX_TX_DATA + HL_HEADER_SIZE - more) {
        b->error = HL_ERR_TOOBIG;
        return -1;
    }
    need = b->len + more;
    if (need <= b->cap)
        return 0;
    cap = b->cap ? b->cap : 256;
    while (cap < need)
        cap *= 2;
    p = (uint8_t *)realloc(b->data, cap);
    if (!p) {
        b->error = HL_ERR_NOMEM;
        return -1;
    }
    b->data = p;
    b->cap = cap;
    return 0;
}

void hl_tx_begin(hl_txbuf *b, uint16_t type, uint32_t id, int is_reply, uint32_t error)
{
    b->len = 0;
    b->nfields = 0;
    b->error = HL_OK;
    if (reserve(b, HL_HEADER_SIZE + 2) != 0)
        return;
    memset(b->data, 0, HL_HEADER_SIZE + 2);
    b->data[1] = is_reply ? 1 : 0;
    hl_put16(b->data + 2, type);
    hl_put32(b->data + 4, id);
    hl_put32(b->data + 8, error);
    /* sizes (12..19) and the field count (20..21) are filled in by hl_tx_end */
    b->len = HL_HEADER_SIZE + 2;
}

void hl_tx_add(hl_txbuf *b, uint16_t field, const void *data, size_t len)
{
    if (b->error)
        return;
    if (len > 0xFFFF || b->nfields == 0xFFFF) {
        b->error = HL_ERR_TOOBIG;
        return;
    }
    if (reserve(b, 4 + len) != 0)
        return;
    hl_put16(b->data + b->len, field);
    hl_put16(b->data + b->len + 2, (uint16_t)len);
    if (len)
        memcpy(b->data + b->len + 4, data, len);
    b->len += 4 + len;
    b->nfields++;
}

void hl_tx_add_int(hl_txbuf *b, uint16_t field, uint32_t value)
{
    uint8_t v[4];

    if (value <= 0xFFFF) {
        hl_put16(v, (uint16_t)value);
        hl_tx_add(b, field, v, 2);
    } else {
        hl_put32(v, value);
        hl_tx_add(b, field, v, 4);
    }
}

void hl_tx_add_cstr(hl_txbuf *b, uint16_t field, const char *s)
{
    hl_tx_add(b, field, s, s ? strlen(s) : 0);
}

void hl_tx_add_obfuscated(hl_txbuf *b, uint16_t field, const void *data, size_t len)
{
    const uint8_t *src = (const uint8_t *)data;
    uint8_t *dst;
    size_t i;

    if (b->error)
        return;
    if (len > 0xFFFF) {
        b->error = HL_ERR_TOOBIG;
        return;
    }
    hl_tx_add(b, field, NULL, 0);           /* header with size 0, fixed below */
    if (b->error || reserve(b, len) != 0)
        return;
    hl_put16(b->data + b->len - 2, (uint16_t)len);
    dst = b->data + b->len;
    for (i = 0; i < len; i++)
        dst[i] = (uint8_t)(255 - src[i]);
    b->len += len;
}

int hl_tx_end(hl_txbuf *b)
{
    uint32_t data_size;

    if (b->error)
        return b->error;
    if (!b->data || b->len < HL_HEADER_SIZE + 2)
        return HL_ERR_FORMAT;
    /* Always send the field count, even when it is 0: mobius rejects a
     * transaction shorter than 22 bytes. */
    data_size = (uint32_t)(b->len - HL_HEADER_SIZE);
    hl_put16(b->data + HL_HEADER_SIZE, b->nfields);
    hl_put32(b->data + 12, data_size);   /* total size */
    hl_put32(b->data + 16, data_size);   /* data size */
    return HL_OK;
}

/* ---- Parsing ---- */

int hl_tx_parse_header(const uint8_t *hdr, hl_tx *tx)
{
    memset(tx, 0, sizeof *tx);
    tx->flags      = hdr[0];
    tx->is_reply   = hdr[1];
    tx->type       = hl_get16(hdr + 2);
    tx->id         = hl_get32(hdr + 4);
    tx->error      = hl_get32(hdr + 8);
    tx->total_size = hl_get32(hdr + 12);
    tx->data_size  = hl_get32(hdr + 16);
    if (tx->data_size > HL_MAX_TX_DATA || tx->total_size > HL_MAX_TX_DATA)
        return HL_ERR_TOOBIG;
    if (tx->total_size != tx->data_size)
        return HL_ERR_SPLIT;
    return HL_OK;
}

long hl_tx_frame_size(const uint8_t *buf, size_t len)
{
    hl_tx tx;
    int rc;

    if (len < HL_HEADER_SIZE)
        return 0;
    rc = hl_tx_parse_header(buf, &tx);
    if (rc != HL_OK)
        return rc;
    return (long)(HL_HEADER_SIZE + tx.data_size);
}

int hl_tx_parse(const uint8_t *buf, size_t len, hl_tx *tx)
{
    const uint8_t *p, *end;
    uint16_t n, i;
    int rc;

    if (len < HL_HEADER_SIZE)
        return HL_ERR_FORMAT;
    rc = hl_tx_parse_header(buf, tx);
    if (rc != HL_OK)
        return rc;
    if (len < HL_HEADER_SIZE + (size_t)tx->data_size)
        return HL_ERR_FORMAT;
    if (tx->data_size == 0)
        return HL_OK;
    if (tx->data_size < 2)
        return HL_ERR_FORMAT;

    p = buf + HL_HEADER_SIZE;
    end = p + tx->data_size;
    n = hl_get16(p);
    p += 2;
    if (n == 0)
        return HL_OK;
    /* Each field takes at least 4 bytes: reject impossible counts before allocating. */
    if ((size_t)n * 4 > (size_t)(end - p))
        return HL_ERR_FORMAT;
    tx->fields = (hl_field *)calloc(n, sizeof(hl_field));
    if (!tx->fields)
        return HL_ERR_NOMEM;
    for (i = 0; i < n; i++) {
        uint16_t flen;
        if (end - p < 4)
            goto bad;
        tx->fields[i].id = hl_get16(p);
        flen = hl_get16(p + 2);
        p += 4;
        if ((size_t)(end - p) < flen)
            goto bad;
        tx->fields[i].len = flen;
        tx->fields[i].data = p;
        p += flen;
    }
    tx->nfields = n;
    return HL_OK;

bad:
    free(tx->fields);
    tx->fields = NULL;
    tx->nfields = 0;
    return HL_ERR_FORMAT;
}

void hl_tx_free(hl_tx *tx)
{
    free(tx->fields);
    tx->fields = NULL;
    tx->nfields = 0;
}

const hl_field *hl_tx_find_next(const hl_tx *tx, const hl_field *prev, uint16_t id)
{
    uint16_t i = prev ? (uint16_t)(prev - tx->fields + 1) : 0;

    for (; i < tx->nfields; i++)
        if (tx->fields[i].id == id)
            return &tx->fields[i];
    return NULL;
}

const hl_field *hl_tx_find(const hl_tx *tx, uint16_t id)
{
    return hl_tx_find_next(tx, NULL, id);
}

int hl_field_uint(const hl_field *f, uint32_t *out)
{
    if (!f)
        return -1;
    switch (f->len) {
    case 1: *out = f->data[0]; return 0;
    case 2: *out = hl_get16(f->data); return 0;
    case 4: *out = hl_get32(f->data); return 0;
    case 8: *out = hl_get32(f->data + 4); return 0;
    default: return -1;
    }
}

uint32_t hl_tx_uint(const hl_tx *tx, uint16_t id, uint32_t dflt)
{
    uint32_t v;

    if (hl_field_uint(hl_tx_find(tx, id), &v) != 0)
        return dflt;
    return v;
}

/* ---- Compound fields ---- */

int hl_parse_user_info(const hl_field *f, hl_user *u)
{
    if (!f || f->len < 8)
        return -1;
    u->id       = hl_get16(f->data);
    u->icon     = hl_get16(f->data + 2);
    u->flags    = hl_get16(f->data + 4);
    u->name_len = hl_get16(f->data + 6);
    if ((size_t)u->name_len > (size_t)f->len - 8)
        return -1;
    u->name = f->data + 8;
    return 0;
}

int hl_tx_user(const hl_tx *tx, hl_user *u)
{
    const hl_field *name;
    uint32_t id;

    if (hl_field_uint(hl_tx_find(tx, HL_FIELD_USER_ID), &id) != 0)
        return -1;
    u->id    = (uint16_t)id;
    u->icon  = (uint16_t)hl_tx_uint(tx, HL_FIELD_USER_ICON_ID, 0);
    u->flags = (uint16_t)hl_tx_uint(tx, HL_FIELD_USER_FLAGS, 0);
    name = hl_tx_find(tx, HL_FIELD_USER_NAME);
    u->name     = name ? name->data : NULL;
    u->name_len = name ? name->len : 0;
    return 0;
}

const char *hl_tran_name(uint16_t type)
{
    switch (type) {
    case 0:                                 return "Reply";
    case HL_TRAN_ERROR:                     return "Error";
    case HL_TRAN_GET_MSGS:                  return "Get Messages";
    case HL_TRAN_NEW_MSG:                   return "New Message";
    case HL_TRAN_OLD_POST_NEWS:             return "Old Post News";
    case HL_TRAN_SERVER_MSG:                return "Server Message";
    case HL_TRAN_CHAT_SEND:                 return "Send Chat";
    case HL_TRAN_CHAT_MSG:                  return "Chat Message";
    case HL_TRAN_LOGIN:                     return "Login";
    case HL_TRAN_SEND_INSTANT_MSG:          return "Send Instant Message";
    case HL_TRAN_SHOW_AGREEMENT:            return "Show Agreement";
    case HL_TRAN_DISCONNECT_USER:           return "Disconnect User";
    case HL_TRAN_DISCONNECT_MSG:            return "Disconnect Message";
    case HL_TRAN_INVITE_NEW_CHAT:           return "Invite New Chat";
    case HL_TRAN_INVITE_TO_CHAT:            return "Invite To Chat";
    case HL_TRAN_REJECT_CHAT_INVITE:        return "Reject Chat Invite";
    case HL_TRAN_JOIN_CHAT:                 return "Join Chat";
    case HL_TRAN_LEAVE_CHAT:                return "Leave Chat";
    case HL_TRAN_NOTIFY_CHAT_CHANGE_USER:   return "Notify Chat Change User";
    case HL_TRAN_NOTIFY_CHAT_DELETE_USER:   return "Notify Chat Delete User";
    case HL_TRAN_NOTIFY_CHAT_SUBJECT:       return "Notify Chat Subject";
    case HL_TRAN_SET_CHAT_SUBJECT:          return "Set Chat Subject";
    case HL_TRAN_AGREED:                    return "Agreed";
    case HL_TRAN_SERVER_BANNER:             return "Server Banner";
    case HL_TRAN_GET_FILE_NAME_LIST:        return "Get File Name List";
    case HL_TRAN_DOWNLOAD_FILE:             return "Download File";
    case HL_TRAN_UPLOAD_FILE:               return "Upload File";
    case HL_TRAN_DELETE_FILE:               return "Delete File";
    case HL_TRAN_NEW_FOLDER:                return "New Folder";
    case HL_TRAN_GET_FILE_INFO:             return "Get File Info";
    case HL_TRAN_SET_FILE_INFO:             return "Set File Info";
    case HL_TRAN_MOVE_FILE:                 return "Move File";
    case HL_TRAN_MAKE_FILE_ALIAS:           return "Make File Alias";
    case HL_TRAN_DOWNLOAD_FOLDER:           return "Download Folder";
    case HL_TRAN_DOWNLOAD_INFO:             return "Download Info";
    case HL_TRAN_DOWNLOAD_BANNER:           return "Download Banner";
    case HL_TRAN_UPLOAD_FOLDER:             return "Upload Folder";
    case HL_TRAN_GET_USER_NAME_LIST:        return "Get User Name List";
    case HL_TRAN_NOTIFY_CHANGE_USER:        return "Notify Change User";
    case HL_TRAN_NOTIFY_DELETE_USER:        return "Notify Delete User";
    case HL_TRAN_GET_CLIENT_INFO_TEXT:      return "Get Client Info Text";
    case HL_TRAN_SET_CLIENT_USER_INFO:      return "Set Client User Info";
    case HL_TRAN_LIST_USERS:                return "List Users";
    case HL_TRAN_UPDATE_USER:               return "Update User";
    case HL_TRAN_NEW_USER:                  return "New User";
    case HL_TRAN_DELETE_USER:               return "Delete User";
    case HL_TRAN_GET_USER:                  return "Get User";
    case HL_TRAN_SET_USER:                  return "Set User";
    case HL_TRAN_USER_ACCESS:               return "User Access";
    case HL_TRAN_USER_BROADCAST:            return "User Broadcast";
    case HL_TRAN_GET_NEWS_CAT_NAME_LIST:    return "Get News Category Name List";
    case HL_TRAN_GET_NEWS_ART_NAME_LIST:    return "Get News Article Name List";
    case HL_TRAN_DEL_NEWS_ITEM:             return "Delete News Item";
    case HL_TRAN_NEW_NEWS_FOLDER:           return "New News Folder";
    case HL_TRAN_NEW_NEWS_CAT:              return "New News Category";
    case HL_TRAN_GET_NEWS_ART_DATA:         return "Get News Article Data";
    case HL_TRAN_POST_NEWS_ART:             return "Post News Article";
    case HL_TRAN_DEL_NEWS_ART:              return "Delete News Article";
    case HL_TRAN_KEEP_ALIVE:                return "Keep Alive";
    default:                                return "Unknown";
    }
}

const char *hl_strerror(int err)
{
    switch (err) {
    case HL_OK:         return "no error";
    case HL_ERR_NOMEM:  return "out of memory";
    case HL_ERR_TOOBIG: return "transaction too large";
    case HL_ERR_FORMAT: return "malformed transaction";
    case HL_ERR_SPLIT:  return "multi-part transactions are not supported";
    default:            return "unknown error";
    }
}
