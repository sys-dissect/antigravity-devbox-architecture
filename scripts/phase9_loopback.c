#define _GNU_SOURCE
#include <arpa/inet.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>

static inline uint64_t now_ns(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000000000ULL + (uint64_t)ts.tv_nsec;
}

static int cmp_u64(const void *a, const void *b) {
    uint64_t x = *(const uint64_t *)a;
    uint64_t y = *(const uint64_t *)b;
    return (x > y) - (x < y);
}

struct srv_arg {
    int lfd;
    size_t mode; /* 0 = rtt echo, 1 = throughput sink */
    size_t iters;
    size_t received;
};

static void *srv_thread(void *arg) {
    struct srv_arg *a = (struct srv_arg *)arg;
    int cfd = accept(a->lfd, NULL, NULL);
    if (cfd < 0) return NULL;
    if (a->mode == 0) {
        int one = 1;
        setsockopt(cfd, IPPROTO_TCP, TCP_NODELAY, &one, sizeof(one));
        char ch;
        for (size_t i = 0; i < a->iters; i++) {
            if (recv(cfd, &ch, 1, 0) != 1) break;
            if (send(cfd, &ch, 1, 0) != 1) break;
        }
    } else {
        uint8_t *buf = malloc(65536);
        if (buf) {
            for (;;) {
                ssize_t r = recv(cfd, buf, 65536, 0);
                if (r <= 0) break;
                a->received += (size_t)r;
            }
            free(buf);
        }
    }
    close(cfd);
    return NULL;
}

static int make_listener(uint16_t *port_out) {
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) return -1;
    int one = 1;
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, sizeof(one));
    struct sockaddr_in addr = {0};
    addr.sin_family = AF_INET;
    addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    addr.sin_port = 0;
    if (bind(fd, (struct sockaddr *)&addr, sizeof(addr)) != 0 || listen(fd, 1) != 0) {
        close(fd);
        return -1;
    }
    socklen_t len = sizeof(addr);
    if (getsockname(fd, (struct sockaddr *)&addr, &len) != 0) {
        close(fd);
        return -1;
    }
    *port_out = ntohs(addr.sin_port);
    return fd;
}

static int connect_loopback(uint16_t port, int nodelay) {
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) return -1;
    if (nodelay) {
        int one = 1;
        setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, sizeof(one));
    }
    struct sockaddr_in addr = {0};
    addr.sin_family = AF_INET;
    addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    addr.sin_port = htons(port);
    if (connect(fd, (struct sockaddr *)&addr, sizeof(addr)) != 0) {
        close(fd);
        return -1;
    }
    return fd;
}

int main(void) {
    const size_t N_RTT = 10000;
    const size_t WARM = 500;
    uint16_t port = 0;
    int lfd = make_listener(&port);
    if (lfd < 0) { perror("make_listener rtt"); return 1; }

    struct srv_arg sa = { .lfd = lfd, .mode = 0, .iters = N_RTT + WARM, .received = 0 };
    pthread_t th;
    pthread_create(&th, NULL, srv_thread, &sa);

    int cfd = connect_loopback(port, 1);
    if (cfd < 0) { perror("connect rtt"); return 2; }
    char ch = 'z';
    for (size_t i = 0; i < WARM; i++) {
        if (send(cfd, &ch, 1, 0) != 1 || recv(cfd, &ch, 1, 0) != 1) return 3;
    }
    uint64_t *samples = malloc(N_RTT * sizeof(uint64_t));
    if (!samples) return 4;
    for (size_t i = 0; i < N_RTT; i++) {
        uint64_t t0 = now_ns();
        if (send(cfd, &ch, 1, 0) != 1 || recv(cfd, &ch, 1, 0) != 1) return 5;
        uint64_t t1 = now_ns();
        samples[i] = t1 - t0;
    }
    close(cfd);
    pthread_join(th, NULL);
    close(lfd);

    qsort(samples, N_RTT, sizeof(uint64_t), cmp_u64);
    double sum = 0.0;
    for (size_t i = 0; i < N_RTT; i++) sum += (double)samples[i];

    /* Throughput: 512 MiB in 64 KiB chunks */
    const size_t total_mib = 512;
    const size_t total_bytes = total_mib * 1024ULL * 1024ULL;
    const size_t chunk = 65536;
    uint8_t *buf = malloc(chunk);
    if (!buf) return 6;
    memset(buf, 0x55, chunk);

    lfd = make_listener(&port);
    if (lfd < 0) { perror("make_listener tput"); return 7; }
    sa = (struct srv_arg){ .lfd = lfd, .mode = 1, .iters = 0, .received = 0 };
    pthread_create(&th, NULL, srv_thread, &sa);

    cfd = connect_loopback(port, 0);
    if (cfd < 0) { perror("connect tput"); return 8; }
    uint64_t t0 = now_ns();
    size_t sent = 0;
    while (sent < total_bytes) {
        ssize_t s = send(cfd, buf, chunk, 0);
        if (s <= 0) break;
        sent += (size_t)s;
    }
    close(cfd);
    pthread_join(th, NULL);
    uint64_t t1 = now_ns();
    close(lfd);
    free(buf);

    double elapsed_s = (double)(t1 - t0) / 1e9;
    double gib_s = ((double)sa.received / (1024.0 * 1024.0 * 1024.0)) / elapsed_s;
    double gbps = ((double)sa.received * 8.0 / 1e9) / elapsed_s;

    printf("{\n");
    printf("  \"rtt_tcp_nodelay_1b\": {\"n\": %zu, \"min_us\": %.2f, \"p50_us\": %.2f, \"p95_us\": %.2f, \"p99_us\": %.2f, \"max_us\": %.2f, \"mean_us\": %.2f},\n",
           N_RTT,
           samples[0] / 1000.0,
           samples[N_RTT / 2] / 1000.0,
           samples[(size_t)(N_RTT * 0.95)] / 1000.0,
           samples[(size_t)(N_RTT * 0.99)] / 1000.0,
           samples[N_RTT - 1] / 1000.0,
           (sum / (double)N_RTT) / 1000.0);
    printf("  \"throughput_tcp_stream\": {\"total_mib\": %zu, \"chunk_kib\": 64, \"bytes_transferred\": %zu, \"elapsed_s\": %.4f, \"throughput_gib_s\": %.2f, \"throughput_gbps\": %.2f}\n",
           total_mib, sa.received, elapsed_s, gib_s, gbps);
    printf("}\n");
    free(samples);
    return 0;
}
