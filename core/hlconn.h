/*
 * hlconn.h - A Hotline server connection over a blocking TCP socket.
 *
 * Meant for one reader thread (hl_conn_read) plus any number of writer threads
 * (hl_conn_send, hl_conn_next_id), which are serialized by a mutex. Another
 * thread can call hl_conn_shutdown to wake a blocked reader.
 */
#ifndef HLCONN_H
#define HLCONN_H

#include <pthread.h>
#include "hlproto.h"

#ifdef __cplusplus
extern "C" {
#endif

#define HL_ERROR_SIZE 256

typedef struct {
    int              fd;
    uint32_t         next_id;
    pthread_mutex_t  lock;       /* guards fd writes and next_id */
    uint8_t         *rbuf;       /* reader thread only */
    size_t           rcap;
    char             error[HL_ERROR_SIZE]; /* last error, for display */
} hl_conn;

void hl_conn_init(hl_conn *c);

/*
 * Connect to host:port (a name or an IPv4/IPv6 address), within timeout_ms,
 * and do the TRTP/HOTL handshake. Returns 0, or -1 with c->error set.
 */
int hl_conn_open(hl_conn *c, const char *host, unsigned short port, int timeout_ms);

/*
 * Plain TCP connect (no handshake), for file transfers and trackers: a blocking socket
 * with SIGPIPE off, or -1 with err (HL_ERROR_SIZE bytes) set.
 */
int hl_tcp_connect(const char *host, unsigned short port, int timeout_ms, char *err);

/* Write or read exactly len bytes on a socket (send/recv, so not for files).
   0 on success; -1 on error (errno); read: 1 at EOF. */
int hl_write_all(int fd, const void *buf, size_t len);
int hl_read_all(int fd, void *buf, size_t len);

/* A fresh, non-zero transaction ID. */
uint32_t hl_conn_next_id(hl_conn *c);

/* Send a finished transaction (hl_tx_end done). Returns 0, or -1 with c->error set. */
int hl_conn_send(hl_conn *c, const hl_txbuf *b);

/*
 * Block until one whole transaction arrives and parse it into tx. The fields
 * point into the connection's buffer and stay valid until the next call.
 * Call hl_tx_free(tx) when done. Returns 0, or -1 (closed or error; c->error says which).
 */
int hl_conn_read(hl_conn *c, hl_tx *tx);

/* Wake a reader blocked in hl_conn_read (it then returns -1). Safe from any thread. */
void hl_conn_shutdown(hl_conn *c);

/* Close the socket and free buffers. Call after the reader thread has finished. */
void hl_conn_close(hl_conn *c);

#ifdef __cplusplus
}
#endif

#endif /* HLCONN_H */
