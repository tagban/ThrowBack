/*
 * hlformat.c - Binary structures carried inside Hotline fields and file transfers.
 */
#include "hlformat.h"
#include "hlproto.h"

#include <string.h>

/* ---- File Name with Info ---- */

int hl_parse_file_entry(const uint8_t *p, size_t len, hl_file_entry *e)
{
    size_t n;

    if (len < 20)
        return -1;
    e->type = hl_get32(p);
    e->creator = hl_get32(p + 4);
    e->size = hl_get32(p + 8);
    /* p + 12: reserved */
    e->name_script = hl_get16(p + 16);
    n = hl_get16(p + 18);
    if (n > len - 20)
        return -1;
    e->name = p + 20;
    e->name_len = n;
    return 0;
}

/* ---- Dates ---- */

static int is_leap(long y)
{
    return (y % 4 == 0 && y % 100 != 0) || y % 400 == 0;
}

/* Seconds from 1970-01-01 to January 1 of year y (proleptic Gregorian). */
static int64_t year_start(long y)
{
    int64_t days = 0;
    long i;

    if (y >= 1970)
        for (i = 1970; i < y; i++)
            days += is_leap(i) ? 366 : 365;
    else
        for (i = y; i < 1970; i++)
            days -= is_leap(i) ? 366 : 365;
    return days * 86400;
}

#define SECONDS_1904_TO_1970 2082844800LL

int64_t hl_date_to_unix(const uint8_t d[8])
{
    long year = hl_get16(d);
    uint32_t secs = hl_get32(d + 4);

    if (year == 0 && secs == 0)
        return 0;
    if (secs > 366u * 86400u || year < 1904 || year > 2200)
        return (int64_t)secs - SECONDS_1904_TO_1970;   /* seconds since 1904 (mobius files) */
    return year_start(year) + secs;
}

void hl_date_from_unix(int64_t t, uint8_t d[8])
{
    long y = 1970;
    int64_t start = 0, next;

    if (t < 0)
        t = 0;
    for (;;) {
        next = start + (is_leap(y) ? 366 : 365) * 86400LL;
        if (t < next)
            break;
        start = next;
        y++;
    }
    hl_put16(d, (uint16_t)y);
    hl_put16(d + 2, 0);
    hl_put32(d + 4, (uint32_t)(t - start));
}

/* ---- News ---- */

int hl_parse_news_cat(const uint8_t *p, size_t len, hl_news_cat *c)
{
    size_t off, n;

    if (len < 5)
        return -1;
    c->type = hl_get16(p);
    c->count = hl_get16(p + 2);
    off = 4;
    if (c->type == HL_NEWS_CATEGORY)
        off += 16 + 4 + 4;      /* GUID, add serial, delete serial */
    if (off >= len)
        return -1;
    n = p[off++];
    if (n > len - off)
        return -1;
    c->name = p + off;
    c->name_len = n;
    return 0;
}

int hl_parse_news_list(const uint8_t *p, size_t len, hl_news_list *l)
{
    size_t off = 8, n;

    memset(l, 0, sizeof *l);
    if (len == 0)
        return 0;   /* an empty category */
    if (len < 10)
        return -1;
    l->id = hl_get32(p);
    l->count = hl_get32(p + 4);
    n = p[off++];
    if (n > len - off)
        return -1;
    l->name = p + off;
    l->name_len = n;
    off += n;
    if (off >= len)
        return -1;
    n = p[off++];
    if (n > len - off)
        return -1;
    l->desc = p + off;
    l->desc_len = n;
    off += n;
    l->arts = p + off;
    l->arts_len = len - off;
    return 0;
}

int hl_next_news_art(const uint8_t **pp, size_t *lenp, hl_news_art *a)
{
    const uint8_t *p = *pp;
    size_t len = *lenp, off, n;
    unsigned flavors, i;

    if (len == 0)
        return 1;
    if (len < 23)
        return -1;
    a->id = hl_get32(p);
    memcpy(a->date, p + 4, 8);
    a->parent = hl_get32(p + 12);
    a->flags = hl_get32(p + 16);
    flavors = hl_get16(p + 20);
    off = 22;
    n = p[off++];
    if (n > len - off)
        return -1;
    a->title = p + off;
    a->title_len = n;
    off += n;
    if (off >= len)
        return -1;
    n = p[off++];
    if (n > len - off)
        return -1;
    a->poster = p + off;
    a->poster_len = n;
    off += n;
    a->size = 0;
    for (i = 0; i < flavors; i++) {
        const uint8_t *flavor;
        size_t flen;
        if (off >= len)
            return -1;
        flen = p[off++];
        if (flen > len - off || len - off - flen < 2)
            return -1;
        flavor = p + off;
        off += flen;
        if (flen == 10 && memcmp(flavor, "text/plain", 10) == 0)
            a->size = hl_get16(p + off);
        off += 2;
    }
    *pp = p + off;
    *lenp = len - off;
    return 0;
}

/* ---- Paths ---- */

size_t hl_path_size(const size_t *name_lens, unsigned count)
{
    size_t n = 2;
    unsigned i;

    for (i = 0; i < count; i++)
        n += 3 + (name_lens[i] > 255 ? 255 : name_lens[i]);
    return n;
}

size_t hl_path_build(uint8_t *out, size_t cap, const uint8_t *const *names,
                     const size_t *name_lens, unsigned count)
{
    size_t need = hl_path_size(name_lens, count), off = 2;
    unsigned i;

    if (need > cap || count > 0xFFFF)
        return 0;
    hl_put16(out, (uint16_t)count);
    for (i = 0; i < count; i++) {
        size_t n = name_lens[i] > 255 ? 255 : name_lens[i];
        out[off] = 0;
        out[off + 1] = 0;
        out[off + 2] = (uint8_t)n;
        memcpy(out + off + 3, names[i], n);
        off += 3 + n;
    }
    return off;
}

/* ---- File transfers ---- */

void hl_build_htxf(uint8_t out[HL_HTXF_SIZE], uint32_t ref, uint32_t data_size)
{
    hl_put32(out, HL_HTXF);
    hl_put32(out + 4, ref);
    hl_put32(out + 8, data_size);
    hl_put32(out + 12, 0);
}

void hl_build_filp_header(uint8_t out[HL_FILP_HEADER_SIZE], unsigned forks)
{
    memset(out, 0, HL_FILP_HEADER_SIZE);
    hl_put32(out, HL_FILP);
    hl_put16(out + 4, 1);
    hl_put16(out + 22, (uint16_t)forks);
}

int hl_parse_filp_header(const uint8_t in[HL_FILP_HEADER_SIZE], unsigned *forks)
{
    if (hl_get32(in) != HL_FILP)
        return -1;
    *forks = hl_get16(in + 22);
    return 0;
}

void hl_build_fork_header(uint8_t out[HL_FORK_HEADER_SIZE], uint32_t type, uint32_t size)
{
    memset(out, 0, HL_FORK_HEADER_SIZE);
    hl_put32(out, type);
    hl_put32(out + 12, size);
}

void hl_parse_fork_header(const uint8_t in[HL_FORK_HEADER_SIZE], uint32_t *type, uint32_t *size)
{
    *type = hl_get32(in);
    *size = hl_get32(in + 12);
}

int hl_parse_info_fork(const uint8_t *p, size_t len, hl_file_info *i)
{
    size_t off, n;

    memset(i, 0, sizeof *i);
    if (len < 72)
        return -1;
    i->platform = hl_get32(p);
    i->type = hl_get32(p + 4);
    i->creator = hl_get32(p + 8);
    i->flags = hl_get32(p + 12);
    i->platform_flags = hl_get32(p + 16);
    memcpy(i->create_date, p + 52, 8);
    memcpy(i->modify_date, p + 60, 8);
    i->name_script = hl_get16(p + 68);
    n = hl_get16(p + 70);
    off = 72;
    if (n > len - off)
        return -1;
    i->name = p + off;
    i->name_len = n;
    off += n;
    if (len - off >= 2) {       /* the comment is optional on the wire */
        n = hl_get16(p + off);
        off += 2;
        if (n > len - off)
            return -1;
        i->comment = p + off;
        i->comment_len = n;
    }
    return 0;
}

size_t hl_info_fork_size(const hl_file_info *i)
{
    size_t name = i->name_len > 255 ? 255 : i->name_len;
    size_t comment = i->comment_len > 255 ? 255 : i->comment_len;
    return HL_INFO_FIXED_SIZE + name + comment;
}

size_t hl_build_info_fork(uint8_t *out, size_t cap, const hl_file_info *i)
{
    size_t name = i->name_len > 255 ? 255 : i->name_len;
    size_t comment = i->comment_len > 255 ? 255 : i->comment_len;
    size_t need = HL_INFO_FIXED_SIZE + name + comment;

    if (need > cap)
        return 0;
    memset(out, 0, 72);
    hl_put32(out, i->platform ? i->platform : HL_PLATFORM_AMAC);
    hl_put32(out + 4, i->type);
    hl_put32(out + 8, i->creator);
    hl_put32(out + 12, i->flags);
    hl_put32(out + 16, i->platform_flags);
    memcpy(out + 52, i->create_date, 8);
    memcpy(out + 60, i->modify_date, 8);
    hl_put16(out + 68, i->name_script);
    hl_put16(out + 70, (uint16_t)name);
    if (name)
        memcpy(out + 72, i->name, name);
    hl_put16(out + 72 + name, (uint16_t)comment);
    if (comment)
        memcpy(out + 74 + name, i->comment, comment);
    return need;
}
