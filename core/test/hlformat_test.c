/*
 * hlformat_test.c - Tests for the binary structures in hlformat.c.
 */
#include "hlformat.h"
#include "hlproto.h"

#include <stdio.h>
#include <string.h>

static int failures, checks;

#define CHECK(cond) do { \
    checks++; \
    if (!(cond)) { failures++; fprintf(stderr, "%s:%d: CHECK(%s) failed\n", __FILE__, __LINE__, #cond); } \
} while (0)

static void test_file_entry(void)
{
    uint8_t b[64];
    hl_file_entry e;
    size_t cut;

    memset(b, 0, sizeof b);
    memcpy(b, "fldr", 4);
    memcpy(b + 4, "n/a ", 4);
    hl_put32(b + 8, 7);
    hl_put16(b + 18, 5);
    memcpy(b + 20, "Stuff", 5);
    CHECK(hl_parse_file_entry(b, 25, &e) == 0);
    CHECK(e.type == HL_TYPE_FOLDER && e.size == 7);
    CHECK(e.name_len == 5 && memcmp(e.name, "Stuff", 5) == 0);
    for (cut = 0; cut < 25; cut++)
        CHECK(hl_parse_file_entry(b, cut, &e) == -1);
}

static void test_dates(void)
{
    uint8_t d[8];
    /* 2026-12-07 12:00:00 UTC */
    int64_t t = 1796644800LL;

    hl_date_from_unix(t, d);
    CHECK(hl_get16(d) == 2026);
    CHECK(hl_date_to_unix(d) == t);
    hl_date_from_unix(0, d);
    CHECK(hl_get16(d) == 1970 && hl_get32(d + 4) == 0);
    /* Leap year: 2024-12-31 00:00 UTC is day 365 (0-based) of 2024. */
    hl_date_from_unix(1735603200LL, d);
    CHECK(hl_get16(d) == 2024 && hl_get32(d + 4) == 365u * 86400u);
    /* mobius file dates: seconds since 1904 in the seconds field. */
    hl_put16(d, 2026);
    hl_put16(d + 2, 0);
    hl_put32(d + 4, (uint32_t)(t + 2082844800LL));
    CHECK(hl_date_to_unix(d) == t);
    memset(d, 0, 8);
    CHECK(hl_date_to_unix(d) == 0);
}

static void test_news_cat(void)
{
    uint8_t bundle[] = { 0, 2, 0, 3, 4, 'N', 'e', 'w', 's' };
    uint8_t cat[64];
    hl_news_cat c;
    size_t cut;

    CHECK(hl_parse_news_cat(bundle, sizeof bundle, &c) == 0);
    CHECK(c.type == HL_NEWS_BUNDLE && c.count == 3 && c.name_len == 4 && memcmp(c.name, "News", 4) == 0);
    for (cut = 0; cut < sizeof bundle; cut++)
        CHECK(hl_parse_news_cat(bundle, cut, &c) == -1);

    memset(cat, 0, sizeof cat);
    hl_put16(cat, 3);
    hl_put16(cat + 2, 12);
    cat[28] = 7;
    memcpy(cat + 29, "General", 7);
    CHECK(hl_parse_news_cat(cat, 36, &c) == 0);
    CHECK(c.type == HL_NEWS_CATEGORY && c.count == 12 && c.name_len == 7);
    CHECK(hl_parse_news_cat(cat, 35, &c) == -1);
}

static size_t put_art(uint8_t *p, uint32_t id, uint32_t parent, const char *title, const char *poster,
                      uint16_t size)
{
    size_t off = 0, n;

    hl_put32(p, id);
    memset(p + 4, 0, 8);
    hl_put16(p + 4, 2026);
    hl_put32(p + 12, parent);
    hl_put32(p + 16, 0);
    hl_put16(p + 20, 1);
    off = 22;
    n = strlen(title);
    p[off++] = (uint8_t)n;
    memcpy(p + off, title, n);
    off += n;
    n = strlen(poster);
    p[off++] = (uint8_t)n;
    memcpy(p + off, poster, n);
    off += n;
    p[off++] = 10;
    memcpy(p + off, "text/plain", 10);
    off += 10;
    hl_put16(p + off, size);
    return off + 2;
}

static void test_news_list(void)
{
    uint8_t b[256];
    size_t off, total, cut;
    hl_news_list l;
    hl_news_art a;
    const uint8_t *p;
    size_t left;
    int n = 0, rc;

    memset(b, 0, sizeof b);
    hl_put32(b + 4, 2);
    b[8] = 0;   /* name */
    b[9] = 0;   /* description */
    off = 10;
    off += put_art(b + off, 1, 0, "Hello", "Ann", 42);
    off += put_art(b + off, 2, 1, "Re: Hello", "Bob", 7);
    total = off;

    CHECK(hl_parse_news_list(b, total, &l) == 0);
    CHECK(l.count == 2);
    p = l.arts;
    left = l.arts_len;
    while ((rc = hl_next_news_art(&p, &left, &a)) == 0) {
        n++;
        if (n == 1)
            CHECK(a.id == 1 && a.parent == 0 && a.size == 42 && a.title_len == 5 && a.poster_len == 3);
        if (n == 2)
            CHECK(a.id == 2 && a.parent == 1 && a.size == 7 && memcmp(a.title, "Re: Hello", 9) == 0);
    }
    CHECK(rc == 1 && n == 2);
    CHECK(hl_parse_news_list(b, 0, &l) == 0 && l.count == 0 && l.arts_len == 0);

    /* Truncating the list anywhere inside the articles gives an error, never a misread. */
    for (cut = 10; cut < total; cut++) {
        CHECK(hl_parse_news_list(b, cut, &l) == 0);
        p = l.arts;
        left = l.arts_len;
        n = 0;
        while ((rc = hl_next_news_art(&p, &left, &a)) == 0)
            n++;
        CHECK(rc == -1 || (rc == 1 && left == 0));
        CHECK(n < 2 || cut == total);
    }
}

static void test_path(void)
{
    const uint8_t *names[2] = { (const uint8_t *)"Uploads", (const uint8_t *)"Mac" };
    size_t lens[2] = { 7, 3 };
    uint8_t b[64];
    size_t n = hl_path_build(b, sizeof b, names, lens, 2);

    CHECK(n == hl_path_size(lens, 2) && n == 2 + 3 + 7 + 3 + 3);
    CHECK(hl_get16(b) == 2 && b[2] == 0 && b[3] == 0 && b[4] == 7 && memcmp(b + 5, "Uploads", 7) == 0);
    CHECK(b[12] == 0 && b[13] == 0 && b[14] == 3 && memcmp(b + 15, "Mac", 3) == 0);
    CHECK(hl_path_build(b, n - 1, names, lens, 2) == 0);
    CHECK(hl_path_build(b, sizeof b, names, lens, 0) == 2 && hl_get16(b) == 0);
}

static void test_transfer(void)
{
    uint8_t h[HL_HTXF_SIZE], f[HL_FILP_HEADER_SIZE], k[HL_FORK_HEADER_SIZE], info[600];
    hl_file_info in, out;
    unsigned forks;
    uint32_t type, size;
    size_t n, cut;

    hl_build_htxf(h, 0x01020304, 99);
    CHECK(memcmp(h, "HTXF", 4) == 0 && hl_get32(h + 4) == 0x01020304 && hl_get32(h + 8) == 99 &&
          hl_get32(h + 12) == 0);

    hl_build_filp_header(f, 3);
    CHECK(memcmp(f, "FILP", 4) == 0 && hl_get16(f + 4) == 1);
    CHECK(hl_parse_filp_header(f, &forks) == 0 && forks == 3);
    f[0] = 'X';
    CHECK(hl_parse_filp_header(f, &forks) == -1);

    hl_build_fork_header(k, HL_FORK_DATA, 12345);
    hl_parse_fork_header(k, &type, &size);
    CHECK(type == HL_FORK_DATA && size == 12345 && memcmp(k, "DATA", 4) == 0);

    memset(&in, 0, sizeof in);
    in.type = HL_FOURCC('T', 'E', 'X', 'T');
    in.creator = HL_FOURCC('t', 't', 'x', 't');
    hl_date_from_unix(1796644800LL, in.modify_date);
    in.name = (const uint8_t *)"Read Me";
    in.name_len = 7;
    in.comment = (const uint8_t *)"hi";
    in.comment_len = 2;
    n = hl_build_info_fork(info, sizeof info, &in);
    CHECK(n == hl_info_fork_size(&in) && n == 74 + 7 + 2);
    CHECK(memcmp(info, "AMAC", 4) == 0);
    CHECK(hl_parse_info_fork(info, n, &out) == 0);
    CHECK(out.type == in.type && out.creator == in.creator && out.name_len == 7 &&
          memcmp(out.name, "Read Me", 7) == 0 && out.comment_len == 2 &&
          memcmp(out.modify_date, in.modify_date, 8) == 0);
    /* Without the comment (older servers) it still parses. */
    CHECK(hl_parse_info_fork(info, 72 + 7, &out) == 0 && out.comment_len == 0);
    for (cut = 0; cut < 72 + 7; cut++)
        CHECK(hl_parse_info_fork(info, cut, &out) == -1);
    CHECK(hl_build_info_fork(info, n - 1, &in) == 0);
}

int main(void)
{
    test_file_entry();
    test_dates();
    test_news_cat();
    test_news_list();
    test_path();
    test_transfer();
    printf("hlformat_test: %d checks, %d failed\n", checks, failures);
    return failures ? 1 : 0;
}
