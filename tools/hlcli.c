/*
 * hlcli - a minimal command-line Hotline client, to test the protocol core.
 *
 *   hlcli [-l login] [-n nick] [-i icon] [-s "line|line"] [-t seconds] [-v] host[:port]
 *
 * The password comes from the HL_PASSWORD environment variable (empty: guest).
 * Lines typed on stdin are sent as chat; "/me text" sends an emote,
 * "/msg <id> text" a private message, "/who" lists users, "/quit" leaves.
 * -s sends the given chat lines (separated by |) once logged in; -t exits after
 * that many seconds (for scripted tests); -v prints every transaction received.
 *
 * Threads: one reader thread prints what the server sends; the main thread
 * sends. That is the same split the Cocoa app uses.
 */
#include "hlproto.h"
#include "hlconn.h"

#include <iconv.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define MAX_USERS 512

typedef struct {
    uint16_t id, icon, flags;
    char     name[256];          /* UTF-8 */
} user_t;

static hl_conn conn;
static pthread_mutex_t state_lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t  state_cond = PTHREAD_COND_INITIALIZER;
static user_t users[MAX_USERS];
static int nusers;
static int logged_in;            /* 1 after the user list arrived, -1 on failure */
static int verbose;
static volatile int quitting;     /* we closed the connection ourselves */
static uint32_t login_id, agreed_id, userlist_id;
static uint16_t server_version;
static const char *nick = "unnamed";
static unsigned icon = 414;

/* Mac Roman bytes -> UTF-8, with \r turned into \n. */
static void to_utf8(const uint8_t *in, size_t inlen, char *out, size_t outsize)
{
    iconv_t cd = iconv_open("UTF-8", "MACINTOSH");
    char *ip = (char *)in, *op = out;
    size_t il = inlen, ol = outsize - 1, i;

    if (cd == (iconv_t)-1 || iconv(cd, &ip, &il, &op, &ol) == (size_t)-1) {
        /* Fall back to the raw bytes. */
        size_t n = inlen < outsize - 1 ? inlen : outsize - 1;
        memcpy(out, in, n);
        op = out + n;
    }
    if (cd != (iconv_t)-1)
        iconv_close(cd);
    *op = '\0';
    for (i = 0; out[i]; i++)
        if (out[i] == '\r')
            out[i] = '\n';
}

/* UTF-8 -> Mac Roman (characters with no Mac Roman form become '?'). Returns length. */
static size_t to_macroman(const char *in, char *out, size_t outsize)
{
    iconv_t cd = iconv_open("MACINTOSH//TRANSLIT", "UTF-8");
    char *ip = (char *)in, *op = out;
    size_t il = strlen(in), ol = outsize - 1;

    if (cd == (iconv_t)-1) {
        size_t n = il < outsize - 1 ? il : outsize - 1;
        memcpy(out, in, n);
        return n;
    }
    while (il > 0 && ol > 0) {
        if (iconv(cd, &ip, &il, &op, &ol) != (size_t)-1)
            break;
        /* Skip one unconvertible character. */
        do { ip++; il--; } while (il > 0 && ((unsigned char)*ip & 0xC0) == 0x80);
        *op++ = '?';
        ol--;
    }
    iconv_close(cd);
    return (size_t)(op - out);
}

static void field_utf8(const hl_tx *tx, uint16_t id, char *out, size_t outsize)
{
    const hl_field *f = hl_tx_find(tx, id);
    if (f)
        to_utf8(f->data, f->len, out, outsize);
    else
        out[0] = '\0';
}

static int send_simple(uint16_t type, uint32_t *id_out)
{
    hl_txbuf b;
    uint32_t id = hl_conn_next_id(&conn);
    int rc;

    hl_txbuf_init(&b);
    hl_tx_begin(&b, type, id, 0, 0);
    hl_tx_end(&b);
    rc = hl_conn_send(&conn, &b);
    hl_txbuf_free(&b);
    if (id_out)
        *id_out = id;
    return rc;
}

static size_t to_macroman(const char *in, char *out, size_t outsize);

/* The nickname in Mac Roman, as Hotline servers and classic clients expect. */
static void add_nick(hl_txbuf *b)
{
    char mr[256];
    size_t n = to_macroman(nick, mr, sizeof mr);
    hl_tx_add(b, HL_FIELD_USER_NAME, mr, n);
}

static void send_agreed(void)
{
    hl_txbuf b;

    agreed_id = hl_conn_next_id(&conn);
    hl_txbuf_init(&b);
    hl_tx_begin(&b, HL_TRAN_AGREED, agreed_id, 0, 0);
    add_nick(&b);
    hl_tx_add_int(&b, HL_FIELD_USER_ICON_ID, icon);
    hl_tx_add_int(&b, HL_FIELD_OPTIONS, 0);
    hl_tx_end(&b);
    hl_conn_send(&conn, &b);
    hl_txbuf_free(&b);
}

static void send_set_user_info(void)
{
    hl_txbuf b;

    hl_txbuf_init(&b);
    hl_tx_begin(&b, HL_TRAN_SET_CLIENT_USER_INFO, hl_conn_next_id(&conn), 0, 0);
    add_nick(&b);
    hl_tx_add_int(&b, HL_FIELD_USER_ICON_ID, icon);
    hl_tx_end(&b);
    hl_conn_send(&conn, &b);
    hl_txbuf_free(&b);
}

static void upsert_user(const hl_user *u)
{
    int i;

    pthread_mutex_lock(&state_lock);
    for (i = 0; i < nusers; i++)
        if (users[i].id == u->id)
            break;
    if (i == nusers) {
        if (nusers == MAX_USERS) {
            pthread_mutex_unlock(&state_lock);
            return;
        }
        nusers++;
    }
    users[i].id = u->id;
    users[i].icon = u->icon;
    users[i].flags = u->flags;
    to_utf8(u->name, u->name_len, users[i].name, sizeof users[i].name);
    pthread_mutex_unlock(&state_lock);
}

static void remove_user(uint16_t id, char *name_out, size_t outsize)
{
    int i;

    name_out[0] = '\0';
    pthread_mutex_lock(&state_lock);
    for (i = 0; i < nusers; i++) {
        if (users[i].id == id) {
            snprintf(name_out, outsize, "%s", users[i].name);
            users[i] = users[--nusers];
            break;
        }
    }
    pthread_mutex_unlock(&state_lock);
}

static void print_users(void)
{
    int i;

    pthread_mutex_lock(&state_lock);
    printf("-- %d user%s online --\n", nusers, nusers == 1 ? "" : "s");
    for (i = 0; i < nusers; i++)
        printf("  [%u] %-24s icon %u%s%s\n", users[i].id, users[i].name, users[i].icon,
               (users[i].flags & HL_USER_FLAG_ADMIN) ? " admin" : "",
               (users[i].flags & HL_USER_FLAG_AWAY) ? " away" : "");
    pthread_mutex_unlock(&state_lock);
    fflush(stdout);
}

static void set_logged_in(int v)
{
    pthread_mutex_lock(&state_lock);
    logged_in = v;
    pthread_cond_broadcast(&state_cond);
    pthread_mutex_unlock(&state_lock);
}

static void handle_reply(const hl_tx *tx)
{
    char text[4096];

    if (tx->error) {
        field_utf8(tx, HL_FIELD_ERROR_TEXT, text, sizeof text);
        printf("!! error %lu for transaction %lu: %s\n", (unsigned long)tx->error,
               (unsigned long)tx->id, text[0] ? text : "(no text)");
        if (tx->id == login_id)
            set_logged_in(-1);
        fflush(stdout);
        return;
    }
    if (tx->id == login_id) {
        server_version = (uint16_t)hl_tx_uint(tx, HL_FIELD_VERSION, 0);
        field_utf8(tx, HL_FIELD_SERVER_NAME, text, sizeof text);
        printf("== logged in: server \"%s\", version %u\n", text, server_version);
        if (server_version < 151) {
            /* Old servers send no agreement: announce ourselves, then ask for users. */
            send_set_user_info();
            send_simple(HL_TRAN_GET_USER_NAME_LIST, &userlist_id);
        }
    } else if (tx->id == agreed_id) {
        send_simple(HL_TRAN_GET_USER_NAME_LIST, &userlist_id);
    } else if (tx->id == userlist_id) {
        const hl_field *f = NULL;
        hl_user u;
        pthread_mutex_lock(&state_lock);
        nusers = 0;
        pthread_mutex_unlock(&state_lock);
        while ((f = hl_tx_find_next(tx, f, HL_FIELD_USER_NAME_WITH_INFO)) != NULL)
            if (hl_parse_user_info(f, &u) == 0)
                upsert_user(&u);
        print_users();
        set_logged_in(1);
    }
    fflush(stdout);
}

static void handle_tx(const hl_tx *tx)
{
    char text[65536], name[512];
    hl_user u;

    if (verbose)
        printf("<< %s (%u) id=%lu reply=%u error=%lu fields=%u\n", hl_tran_name(tx->type),
               tx->type, (unsigned long)tx->id, tx->is_reply, (unsigned long)tx->error,
               tx->nfields);
    if (tx->is_reply) {
        handle_reply(tx);
        return;
    }
    switch (tx->type) {
    case HL_TRAN_SHOW_AGREEMENT:
        if (hl_tx_uint(tx, HL_FIELD_NO_SERVER_AGREEMENT, 0) != 1) {
            field_utf8(tx, HL_FIELD_DATA, text, sizeof text);
            printf("== agreement:\n%s\n== (accepted)\n", text);
        }
        send_agreed();
        break;
    case HL_TRAN_CHAT_MSG:
        field_utf8(tx, HL_FIELD_DATA, text, sizeof text);
        /* Chat lines start with a \r (now \n) that we don't need. */
        printf("%s\n", text[0] == '\n' ? text + 1 : text);
        break;
    case HL_TRAN_SERVER_MSG:
        field_utf8(tx, HL_FIELD_DATA, text, sizeof text);
        field_utf8(tx, HL_FIELD_USER_NAME, name, sizeof name);
        if (hl_tx_find(tx, HL_FIELD_USER_ID))
            printf("** private message from %s [%lu]: %s\n", name,
                   (unsigned long)hl_tx_uint(tx, HL_FIELD_USER_ID, 0), text);
        else
            printf("** server message: %s\n", text);
        break;
    case HL_TRAN_NOTIFY_CHANGE_USER:
        if (hl_tx_user(tx, &u) == 0) {
            upsert_user(&u);
            to_utf8(u.name, u.name_len, name, sizeof name);
            printf("-- %s [%u] is here (icon %u, flags %u)\n", name, u.id, u.icon, u.flags);
        }
        break;
    case HL_TRAN_NOTIFY_DELETE_USER: {
        uint16_t id = (uint16_t)hl_tx_uint(tx, HL_FIELD_USER_ID, 0);
        remove_user(id, name, sizeof name);
        printf("-- %s [%u] left\n", name[0] ? name : "?", id);
        break;
    }
    case HL_TRAN_DISCONNECT_MSG:
        field_utf8(tx, HL_FIELD_DATA, text, sizeof text);
        printf("== disconnected by server: %s\n", text);
        break;
    case HL_TRAN_USER_ACCESS:
    case HL_TRAN_SERVER_BANNER:
        break;
    default:
        if (!verbose)
            printf("<< %s (%u)\n", hl_tran_name(tx->type), tx->type);
        break;
    }
    fflush(stdout);
}

static void *reader(void *arg)
{
    hl_tx tx;

    (void)arg;
    while (hl_conn_read(&conn, &tx) == 0) {
        handle_tx(&tx);
        hl_tx_free(&tx);
    }
    if (!quitting)
        printf("== connection closed: %s\n", conn.error);
    fflush(stdout);
    set_logged_in(-1);
    return NULL;
}

static void send_chat(const char *line, int emote)
{
    char mr[8192];
    size_t n = to_macroman(line, mr, sizeof mr);
    hl_txbuf b;

    hl_txbuf_init(&b);
    hl_tx_begin(&b, HL_TRAN_CHAT_SEND, hl_conn_next_id(&conn), 0, 0);
    if (emote)
        hl_tx_add_int(&b, HL_FIELD_CHAT_OPTIONS, 1);
    hl_tx_add(&b, HL_FIELD_DATA, mr, n);
    hl_tx_end(&b);
    hl_conn_send(&conn, &b);
    hl_txbuf_free(&b);
}

static void send_pm(unsigned id, const char *line)
{
    char mr[8192];
    size_t n = to_macroman(line, mr, sizeof mr);
    hl_txbuf b;

    hl_txbuf_init(&b);
    hl_tx_begin(&b, HL_TRAN_SEND_INSTANT_MSG, hl_conn_next_id(&conn), 0, 0);
    hl_tx_add_int(&b, HL_FIELD_USER_ID, id);
    hl_tx_add_int(&b, HL_FIELD_OPTIONS, 1);
    hl_tx_add(&b, HL_FIELD_DATA, mr, n);
    hl_tx_end(&b);
    hl_conn_send(&conn, &b);
    hl_txbuf_free(&b);
}

/* Returns 0 to keep going, 1 to quit. */
static int handle_line(char *line)
{
    size_t n = strlen(line);

    while (n > 0 && (line[n - 1] == '\n' || line[n - 1] == '\r'))
        line[--n] = '\0';
    if (n == 0)
        return 0;
    if (strcmp(line, "/quit") == 0)
        return 1;
    if (strcmp(line, "/who") == 0) {
        print_users();
    } else if (strncmp(line, "/me ", 4) == 0) {
        send_chat(line + 4, 1);
    } else if (strncmp(line, "/msg ", 5) == 0) {
        /* /msg <id or nickname> <text> */
        char *who = line + 5, *text = strchr(who, ' '), *end;
        unsigned long id;
        int i, found = 0;
        if (!text) {
            printf("usage: /msg <user id or name> <text>\n");
            return 0;
        }
        *text++ = '\0';
        id = strtoul(who, &end, 10);
        if (end != who && *end == '\0') {
            found = 1;
        } else {
            pthread_mutex_lock(&state_lock);
            for (i = 0; i < nusers; i++)
                if (strcmp(users[i].name, who) == 0) {
                    id = users[i].id;
                    found = 1;
                    break;
                }
            pthread_mutex_unlock(&state_lock);
        }
        if (found)
            send_pm((unsigned)id, text);
        else
            printf("no user named %s\n", who);
    } else {
        send_chat(line, 0);
    }
    return 0;
}

int main(int argc, char **argv)
{
    const char *login = "", *script = NULL, *pass;
    char host[256], *colon;
    unsigned port = HL_DEFAULT_PORT;
    int opt, seconds = 0, ok;
    pthread_t th;
    hl_txbuf b;

    signal(SIGPIPE, SIG_IGN);
    while ((opt = getopt(argc, argv, "l:n:i:s:t:v")) != -1) {
        switch (opt) {
        case 'l': login = optarg; break;
        case 'n': nick = optarg; break;
        case 'i': icon = (unsigned)strtoul(optarg, NULL, 10); break;
        case 's': script = optarg; break;
        case 't': seconds = atoi(optarg); break;
        case 'v': verbose = 1; break;
        default:
            fprintf(stderr, "usage: %s [-l login] [-n nick] [-i icon] [-s \"line|line\"] "
                            "[-t seconds] [-v] host[:port]\n", argv[0]);
            return 2;
        }
    }
    if (optind != argc - 1) {
        fprintf(stderr, "%s: give one host[:port]\n", argv[0]);
        return 2;
    }
    snprintf(host, sizeof host, "%s", argv[optind]);
    colon = strrchr(host, ':');
    if (colon && strchr(host, ':') == colon) {      /* not an IPv6 literal */
        *colon = '\0';
        port = (unsigned)strtoul(colon + 1, NULL, 10);
    }
    pass = getenv("HL_PASSWORD");
    if (!pass)
        pass = "";

    hl_conn_init(&conn);
    if (hl_conn_open(&conn, host, (unsigned short)port, 10000) != 0) {
        fprintf(stderr, "hlcli: %s\n", conn.error);
        return 1;
    }
    printf("== connected to %s:%u\n", host, port);

    if (pthread_create(&th, NULL, reader, NULL) != 0) {
        fprintf(stderr, "hlcli: cannot start reader thread\n");
        return 1;
    }

    login_id = hl_conn_next_id(&conn);
    hl_txbuf_init(&b);
    hl_tx_begin(&b, HL_TRAN_LOGIN, login_id, 0, 0);
    hl_tx_add_obfuscated(&b, HL_FIELD_USER_LOGIN, login, strlen(login));
    hl_tx_add_obfuscated(&b, HL_FIELD_USER_PASSWORD, pass, strlen(pass));
    hl_tx_add_int(&b, HL_FIELD_VERSION, HL_CLIENT_VERSION);
    hl_tx_end(&b);
    if (hl_conn_send(&conn, &b) != 0) {
        fprintf(stderr, "hlcli: %s\n", conn.error);
        return 1;
    }
    hl_txbuf_free(&b);

    /* Wait for the user list (or a failure). */
    pthread_mutex_lock(&state_lock);
    while (logged_in == 0)
        pthread_cond_wait(&state_cond, &state_lock);
    ok = logged_in > 0;
    pthread_mutex_unlock(&state_lock);
    if (!ok) {
        hl_conn_shutdown(&conn);
        pthread_join(th, NULL);
        hl_conn_close(&conn);
        return 1;
    }

    if (script) {
        char *copy = strdup(script), *save = NULL, *line;
        for (line = strtok_r(copy, "|", &save); line; line = strtok_r(NULL, "|", &save)) {
            handle_line(line);
            usleep(200000);
        }
        free(copy);
    }

    if (seconds > 0) {
        sleep((unsigned)seconds);
    } else {
        char line[4096];
        while (fgets(line, sizeof line, stdin))
            if (handle_line(line))
                break;
    }

    quitting = 1;
    hl_conn_shutdown(&conn);
    pthread_join(th, NULL);
    hl_conn_close(&conn);
    return 0;
}
