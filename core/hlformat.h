/*
 * hlformat.h - Binary structures carried inside Hotline fields and file transfers:
 * file list entries, dates, news category and article lists, and the flattened file
 * object ("FILP") sent over the transfer port. Pure C99, no I/O.
 *
 * Every parser takes untrusted bytes and a length, never reads past it, and returns
 * 0 on success or -1 when the data is malformed. Pointers in the results point into
 * the caller's buffer.
 */
#ifndef HLFORMAT_H
#define HLFORMAT_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define HL_FOURCC(a, b, c, d) \
    (((uint32_t)(a) << 24) | ((uint32_t)(b) << 16) | ((uint32_t)(c) << 8) | (uint32_t)(d))

#define HL_TYPE_FOLDER      HL_FOURCC('f', 'l', 'd', 'r')
#define HL_FORK_INFO        HL_FOURCC('I', 'N', 'F', 'O')
#define HL_FORK_DATA        HL_FOURCC('D', 'A', 'T', 'A')
#define HL_FORK_MACR        HL_FOURCC('M', 'A', 'C', 'R')
#define HL_FILP             HL_FOURCC('F', 'I', 'L', 'P')
#define HL_HTXF             HL_FOURCC('H', 'T', 'X', 'F')
#define HL_PLATFORM_AMAC    HL_FOURCC('A', 'M', 'A', 'C')

/* ---- File Name with Info (field 200) ---- */

typedef struct {
    uint32_t type;          /* HL_TYPE_FOLDER for folders */
    uint32_t creator;
    uint32_t size;          /* bytes; for folders, the number of items */
    uint16_t name_script;
    const uint8_t *name;    /* Mac Roman, not terminated */
    size_t name_len;
} hl_file_entry;

int hl_parse_file_entry(const uint8_t *p, size_t len, hl_file_entry *e);

/* ---- Dates (8 bytes: year, milliseconds, seconds) ----
 *
 * The 1.9 protocol counts the seconds from the start of the given year. mobius sends
 * file dates as seconds since 1904-01-01 instead (and news dates the protocol's way),
 * so a seconds value too large for one year is read as counting from 1904.
 * Times are wall-clock times with no zone; these work in UTC, so callers that want
 * the server's local time shown as-is should format the result as UTC.
 */
int64_t hl_date_to_unix(const uint8_t d[8]);
void hl_date_from_unix(int64_t t, uint8_t d[8]);

/* ---- News ---- */

/* News Category List Data 1.5 (field 323). */
#define HL_NEWS_BUNDLE      2
#define HL_NEWS_CATEGORY    3

typedef struct {
    unsigned type;          /* HL_NEWS_BUNDLE or HL_NEWS_CATEGORY */
    unsigned count;         /* items inside */
    const uint8_t *name;
    size_t name_len;
} hl_news_cat;

int hl_parse_news_cat(const uint8_t *p, size_t len, hl_news_cat *c);

/* News Article List Data (field 321): a header, then the articles. */
typedef struct {
    uint32_t id;
    uint32_t count;
    const uint8_t *name;
    size_t name_len;
    const uint8_t *desc;
    size_t desc_len;
    const uint8_t *arts;    /* the article records; walk them with hl_next_news_art */
    size_t arts_len;
} hl_news_list;

typedef struct {
    uint32_t id;
    uint8_t date[8];
    uint32_t parent;        /* 0 for a thread's first article */
    uint32_t flags;
    const uint8_t *title;
    size_t title_len;
    const uint8_t *poster;
    size_t poster_len;
    uint32_t size;          /* of the text/plain flavor, when there is one */
} hl_news_art;

int hl_parse_news_list(const uint8_t *p, size_t len, hl_news_list *l);

/* Reads the next article at *p (*len bytes left) and advances past it.
 * Returns 0 for an article, 1 at the end, -1 if malformed. */
int hl_next_news_art(const uint8_t **p, size_t *len, hl_news_art *a);

/* ---- Paths (File Path 202, News Path 325) ----
 * Count (2), then for each level: 2 reserved bytes, a name length (1) and the name.
 * hl_path_size gives the bytes needed; hl_path_build writes them (names in Mac Roman). */
size_t hl_path_size(const size_t *name_lens, unsigned count);
size_t hl_path_build(uint8_t *out, size_t cap, const uint8_t *const *names,
                     const size_t *name_lens, unsigned count);

/* ---- File transfers ---- */

#define HL_HTXF_SIZE        16
#define HL_FILP_HEADER_SIZE 24
#define HL_FORK_HEADER_SIZE 16
#define HL_INFO_FIXED_SIZE  74      /* before the name and comment: 72 + the comment length (2) */

/* The 16 bytes a client sends first on the transfer port. */
void hl_build_htxf(uint8_t out[HL_HTXF_SIZE], uint32_t ref, uint32_t data_size);

void hl_build_filp_header(uint8_t out[HL_FILP_HEADER_SIZE], unsigned forks);
int hl_parse_filp_header(const uint8_t in[HL_FILP_HEADER_SIZE], unsigned *forks);

void hl_build_fork_header(uint8_t out[HL_FORK_HEADER_SIZE], uint32_t type, uint32_t size);
void hl_parse_fork_header(const uint8_t in[HL_FORK_HEADER_SIZE], uint32_t *type, uint32_t *size);

/* The INFO fork. */
typedef struct {
    uint32_t platform;      /* 'AMAC' or 'MWIN' */
    uint32_t type;
    uint32_t creator;
    uint32_t flags;
    uint32_t platform_flags;
    uint8_t create_date[8];
    uint8_t modify_date[8];
    uint16_t name_script;
    const uint8_t *name;
    size_t name_len;        /* at most 255 when building */
    const uint8_t *comment;
    size_t comment_len;     /* at most 255 when building */
} hl_file_info;

int hl_parse_info_fork(const uint8_t *p, size_t len, hl_file_info *i);
size_t hl_info_fork_size(const hl_file_info *i);
/* Writes the fork into out; returns its size, or 0 if cap is too small. */
size_t hl_build_info_fork(uint8_t *out, size_t cap, const hl_file_info *i);

#ifdef __cplusplus
}
#endif

#endif /* HLFORMAT_H */
