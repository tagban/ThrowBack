/*
 * hlconn.c - A Hotline server connection over a blocking TCP socket.
 */
#include "hlconn.h"

#include <errno.h>
#include <fcntl.h>
#include <netdb.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/select.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/types.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <unistd.h>

/* err points at a buffer of HL_ERROR_SIZE bytes (hl_conn.error, or the caller's). */
static void set_err(char *err, const char *fmt, ...)
{
    va_list ap;

    va_start(ap, fmt);
    vsnprintf(err, HL_ERROR_SIZE, fmt, ap);
    va_end(ap);
}

#define set_error(c, ...) set_err((c)->error, __VA_ARGS__)

void hl_conn_init(hl_conn *c)
{
    memset(c, 0, sizeof *c);
    c->fd = -1;
    c->next_id = 1;
    pthread_mutex_init(&c->lock, NULL);
}

/* Write all of buf. Returns 0 or -1 (errno set). */
static int write_all(int fd, const uint8_t *buf, size_t len)
{
    while (len > 0) {
        ssize_t n = send(fd, buf, len, 0);
        if (n < 0) {
            if (errno == EINTR)
                continue;
            return -1;
        }
        buf += n;
        len -= (size_t)n;
    }
    return 0;
}

/* Read exactly len bytes. Returns 0, 1 on orderly close, -1 on error (errno set). */
static int read_all(int fd, uint8_t *buf, size_t len)
{
    while (len > 0) {
        ssize_t n = recv(fd, buf, len, 0);
        if (n == 0)
            return 1;
        if (n < 0) {
            if (errno == EINTR)
                continue;
            return -1;
        }
        buf += n;
        len -= (size_t)n;
    }
    return 0;
}

/* Wait for fd to become readable or writable within timeout_ms. Returns 1, 0 on timeout, -1 on error. */
static int wait_fd(int fd, int for_write, int timeout_ms)
{
    fd_set set;
    struct timeval tv;
    int rc;

    do {
        FD_ZERO(&set);
        FD_SET(fd, &set);
        tv.tv_sec = timeout_ms / 1000;
        tv.tv_usec = (timeout_ms % 1000) * 1000;
        rc = select(fd + 1, for_write ? NULL : &set, for_write ? &set : NULL, NULL, &tv);
    } while (rc < 0 && errno == EINTR);
    return rc;
}

/* Non-blocking connect with a timeout. Returns a connected blocking socket, or -1. */
static int connect_timeout(char *err, const struct addrinfo *ai, int timeout_ms)
{
    int fd, flags, rc, soerr = 0;
    socklen_t slen = sizeof soerr;

    fd = socket(ai->ai_family, ai->ai_socktype, ai->ai_protocol);
    if (fd < 0) {
        set_err(err, "socket: %s", strerror(errno));
        return -1;
    }
    flags = fcntl(fd, F_GETFL, 0);
    fcntl(fd, F_SETFL, flags | O_NONBLOCK);
    rc = connect(fd, ai->ai_addr, ai->ai_addrlen);
    if (rc < 0 && errno != EINPROGRESS) {
        set_err(err, "connect: %s", strerror(errno));
        close(fd);
        return -1;
    }
    if (rc < 0) {
        rc = wait_fd(fd, 1, timeout_ms);
        if (rc == 0) {
            set_err(err, "connection timed out");
            close(fd);
            return -1;
        }
        if (rc < 0 || getsockopt(fd, SOL_SOCKET, SO_ERROR, &soerr, &slen) < 0 || soerr != 0) {
            set_err(err, "connect: %s", strerror(soerr ? soerr : errno));
            close(fd);
            return -1;
        }
    }
    fcntl(fd, F_SETFL, flags & ~O_NONBLOCK);
    return fd;
}

int hl_tcp_connect(const char *host, unsigned short port, int timeout_ms, char *err)
{
    struct addrinfo hints, *res = NULL, *ai;
    char portstr[8];
    int fd = -1, rc, one = 1;

    memset(&hints, 0, sizeof hints);
    hints.ai_family = AF_UNSPEC;
    hints.ai_socktype = SOCK_STREAM;
    snprintf(portstr, sizeof portstr, "%u", (unsigned)port);
    rc = getaddrinfo(host, portstr, &hints, &res);
    if (rc != 0) {
        set_err(err, "%s: %s", host, gai_strerror(rc));
        return -1;
    }
    for (ai = res; ai; ai = ai->ai_next) {
        fd = connect_timeout(err, ai, timeout_ms);
        if (fd >= 0)
            break;
    }
    freeaddrinfo(res);
    if (fd < 0)
        return -1;
#ifdef SO_NOSIGPIPE
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof one);
#endif
    setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, sizeof one);
    return fd;
}

int hl_write_all(int fd, const void *buf, size_t len)
{
    return write_all(fd, (const uint8_t *)buf, len);
}

int hl_read_all(int fd, void *buf, size_t len)
{
    return read_all(fd, (uint8_t *)buf, len);
}

int hl_conn_open(hl_conn *c, const char *host, unsigned short port, int timeout_ms)
{
    static const uint8_t hello[HL_HANDSHAKE_SIZE] = {
        'T', 'R', 'T', 'P', 'H', 'O', 'T', 'L', 0, 1, 0, 2
    };
    uint8_t reply[HL_HANDSHAKE_REPLY];
    int fd, rc;
    uint32_t err;
    struct timeval tv;

    fd = hl_tcp_connect(host, port, timeout_ms, c->error);
    if (fd < 0)
        return -1;

    /* Bound the handshake by the same timeout, then go back to blocking forever. */
    tv.tv_sec = timeout_ms / 1000;
    tv.tv_usec = (timeout_ms % 1000) * 1000;
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof tv);

    if (write_all(fd, hello, sizeof hello) != 0) {
        set_error(c, "handshake: %s", strerror(errno));
        close(fd);
        return -1;
    }
    rc = read_all(fd, reply, sizeof reply);
    if (rc != 0) {
        if (rc > 0)
            set_error(c, "server closed the connection during the handshake");
        else
            set_error(c, "handshake: %s", strerror(errno));
        close(fd);
        return -1;
    }
    if (memcmp(reply, "TRTP", 4) != 0) {
        set_error(c, "not a Hotline server (bad handshake reply)");
        close(fd);
        return -1;
    }
    err = hl_get32(reply + 4);
    if (err != 0) {
        set_error(c, "server refused the handshake (error %lu)", (unsigned long)err);
        close(fd);
        return -1;
    }

    tv.tv_sec = 0;
    tv.tv_usec = 0;
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof tv);

    pthread_mutex_lock(&c->lock);
    c->fd = fd;
    pthread_mutex_unlock(&c->lock);
    c->error[0] = '\0';
    return 0;
}

uint32_t hl_conn_next_id(hl_conn *c)
{
    uint32_t id;

    pthread_mutex_lock(&c->lock);
    id = c->next_id++;
    if (c->next_id == 0)
        c->next_id = 1;
    pthread_mutex_unlock(&c->lock);
    return id;
}

int hl_conn_send(hl_conn *c, const hl_txbuf *b)
{
    int rc;

    if (b->error) {
        set_error(c, "%s", hl_strerror(b->error));
        return -1;
    }
    pthread_mutex_lock(&c->lock);
    if (c->fd < 0) {
        pthread_mutex_unlock(&c->lock);
        set_error(c, "not connected");
        return -1;
    }
    rc = write_all(c->fd, b->data, b->len);
    if (rc != 0)
        set_error(c, "send: %s", strerror(errno));
    pthread_mutex_unlock(&c->lock);
    return rc;
}

int hl_conn_read(hl_conn *c, hl_tx *tx)
{
    hl_tx head;
    size_t need;
    int rc;

    memset(tx, 0, sizeof *tx);
    if (c->fd < 0) {
        set_error(c, "not connected");
        return -1;
    }
    if (c->rcap < HL_HEADER_SIZE) {
        uint8_t *p = (uint8_t *)realloc(c->rbuf, 4096);
        if (!p) {
            set_error(c, "out of memory");
            return -1;
        }
        c->rbuf = p;
        c->rcap = 4096;
    }
    rc = read_all(c->fd, c->rbuf, HL_HEADER_SIZE);
    if (rc != 0)
        goto io_error;
    rc = hl_tx_parse_header(c->rbuf, &head);
    if (rc != HL_OK) {
        set_error(c, "%s", hl_strerror(rc));
        return -1;
    }
    need = HL_HEADER_SIZE + (size_t)head.data_size;
    if (need > c->rcap) {
        size_t cap = c->rcap;
        uint8_t *p;
        while (cap < need)
            cap *= 2;
        p = (uint8_t *)realloc(c->rbuf, cap);
        if (!p) {
            set_error(c, "out of memory");
            return -1;
        }
        c->rbuf = p;
        c->rcap = cap;
    }
    rc = read_all(c->fd, c->rbuf + HL_HEADER_SIZE, head.data_size);
    if (rc != 0)
        goto io_error;
    rc = hl_tx_parse(c->rbuf, need, tx);
    if (rc != HL_OK) {
        set_error(c, "%s", hl_strerror(rc));
        return -1;
    }
    return 0;

io_error:
    if (rc > 0)
        set_error(c, "the server closed the connection");
    else
        set_error(c, "receive: %s", strerror(errno));
    return -1;
}

void hl_conn_shutdown(hl_conn *c)
{
    pthread_mutex_lock(&c->lock);
    if (c->fd >= 0)
        shutdown(c->fd, SHUT_RDWR);
    pthread_mutex_unlock(&c->lock);
}

void hl_conn_close(hl_conn *c)
{
    pthread_mutex_lock(&c->lock);
    if (c->fd >= 0)
        close(c->fd);
    c->fd = -1;
    pthread_mutex_unlock(&c->lock);
    free(c->rbuf);
    c->rbuf = NULL;
    c->rcap = 0;
}
