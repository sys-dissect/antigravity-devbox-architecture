#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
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

static void print_stats_us(const char *label, uint64_t *samples_ns, size_t n, int trailing_comma) {
    qsort(samples_ns, n, sizeof(uint64_t), cmp_u64);
    double sum = 0.0;
    for (size_t i = 0; i < n; i++) sum += (double)samples_ns[i];
    size_t i50 = n / 2;
    size_t i95 = (size_t)(n * 0.95);
    size_t i99 = (size_t)(n * 0.99);
    if (i95 >= n) i95 = n - 1;
    if (i99 >= n) i99 = n - 1;
    printf("    \"%s\": {\"n\": %zu, \"min_us\": %.2f, \"p50_us\": %.2f, \"p95_us\": %.2f, \"p99_us\": %.2f, \"max_us\": %.2f, \"mean_us\": %.2f}%s\n",
           label, n,
           samples_ns[0] / 1000.0,
           samples_ns[i50] / 1000.0,
           samples_ns[i95] / 1000.0,
           samples_ns[i99] / 1000.0,
           samples_ns[n - 1] / 1000.0,
           (sum / (double)n) / 1000.0,
           trailing_comma ? "," : "");
}

static int write_full(int fd, const void *buf, size_t len) {
    const uint8_t *p = (const uint8_t *)buf;
    size_t done = 0;
    while (done < len) {
        ssize_t r = write(fd, p + done, len - done);
        if (r < 0) {
            if (errno == EINTR) continue;
            return -1;
        }
        done += (size_t)r;
    }
    return 0;
}

static ssize_t read_full(int fd, void *buf, size_t len) {
    uint8_t *p = (uint8_t *)buf;
    size_t done = 0;
    while (done < len) {
        ssize_t r = read(fd, p + done, len - done);
        if (r < 0) {
            if (errno == EINTR) continue;
            return -1;
        }
        if (r == 0) break;
        done += (size_t)r;
    }
    return (ssize_t)done;
}

/* ---------------- 1. Buffered write size sweep ---------------- */
static void emit_write_sweep(const char *dir, const uint8_t *buf, size_t blk) {
    const size_t sizes_mib[] = {16, 64, 256, 512};
    char path[512];
    snprintf(path, sizeof(path), "%s/.phase8_sweep_%d.tmp", dir, (int)getpid());
    printf("  \"buffered_write_sweep\": [\n");
    for (size_t i = 0; i < 4; i++) {
        size_t mib = sizes_mib[i];
        size_t bytes = mib * 1024ULL * 1024ULL;
        int fd = open(path, O_CREAT | O_TRUNC | O_WRONLY, 0600);
        if (fd < 0) { perror("open sweep"); exit(1); }
        uint64_t t0 = now_ns();
        for (size_t off = 0; off < bytes; off += blk) {
            if (write_full(fd, buf, blk) != 0) { perror("write sweep"); exit(2); }
        }
        uint64_t t_w = now_ns();
        if (fdatasync(fd) != 0) { perror("fdatasync sweep"); exit(3); }
        uint64_t t_s = now_ns();
        close(fd);
        unlink(path);
        double ws = (double)(t_w - t0) / 1e9;
        double fs = (double)(t_s - t_w) / 1e9;
        double ts = (double)(t_s - t0) / 1e9;
        printf("    {\"size_mib\": %zu, \"write_only_s\": %.4f, \"write_only_mib_s\": %.2f, \"fdatasync_s\": %.4f, \"total_synced_s\": %.4f, \"synced_mib_s\": %.2f}%s\n",
               mib, ws, (double)mib / ws, fs, ts, (double)mib / ts, (i < 3) ? "," : "");
    }
    printf("  ],\n");
}

/* ---------------- 2. O_DIRECT rand4k read QD scaling ---------------- */
struct qd_arg {
    int fd;
    size_t n_4k;
    size_t ops;
    uint64_t seed;
    uint64_t *samples;
    pthread_barrier_t *bar;
};

static void *qd_worker(void *arg) {
    struct qd_arg *a = (struct qd_arg *)arg;
    void *buf = NULL;
    if (posix_memalign(&buf, 4096, 4096) != 0) exit(4);
    uint64_t rng = a->seed;
    pthread_barrier_wait(a->bar);
    for (size_t i = 0; i < a->ops; i++) {
        rng ^= rng >> 12; rng ^= rng << 25; rng ^= rng >> 27;
        off_t off = (off_t)((rng * 2685821657736338717ULL) % a->n_4k) * 4096;
        uint64_t s0 = now_ns();
        ssize_t r = pread(a->fd, buf, 4096, off);
        uint64_t s1 = now_ns();
        if (r != 4096) { perror("pread qd"); exit(5); }
        a->samples[i] = s1 - s0;
    }
    free(buf);
    return NULL;
}

static void emit_qd_scaling(const char *dir, const uint8_t *buf, size_t blk) {
    char path[512];
    snprintf(path, sizeof(path), "%s/.phase8_qd_%d.tmp", dir, (int)getpid());
    const size_t file_mib = 128;
    const size_t file_bytes = file_mib * 1024ULL * 1024ULL;
    const size_t n_4k = file_bytes / 4096;

    int fd = open(path, O_CREAT | O_TRUNC | O_RDWR | O_DIRECT, 0600);
    if (fd < 0) {
        printf("  \"odirect_rand4k_read_qd\": {\"supported\": false, \"error\": \"%s\"},\n", strerror(errno));
        return;
    }
    for (size_t off = 0; off < file_bytes; off += blk) {
        if (write_full(fd, buf, blk) != 0) {
            printf("  \"odirect_rand4k_read_qd\": {\"supported\": false, \"error\": \"%s\"},\n", strerror(errno));
            close(fd);
            unlink(path);
            return;
        }
    }

    const int qds[] = {1, 4, 16};
    const size_t ops_per_thr[] = {2000, 1500, 600};
    printf("  \"odirect_rand4k_read_qd\": [\n");
    for (int i = 0; i < 3; i++) {
        int qd = qds[i];
        size_t opt = ops_per_thr[i];
        size_t total_ops = (size_t)qd * opt;
        uint64_t *all = malloc(total_ops * sizeof(uint64_t));
        pthread_t *th = malloc((size_t)qd * sizeof(pthread_t));
        struct qd_arg *args = malloc((size_t)qd * sizeof(struct qd_arg));
        pthread_barrier_t bar;
        pthread_barrier_init(&bar, NULL, (unsigned)qd + 1);
        for (int t = 0; t < qd; t++) {
            args[t] = (struct qd_arg){
                .fd = fd, .n_4k = n_4k, .ops = opt,
                .seed = 0xabcdef0123456789ULL ^ ((uint64_t)(qd * 100 + t) * 0x9e3779b97f4a7c15ULL),
                .samples = all + (size_t)t * opt,
                .bar = &bar
            };
            pthread_create(&th[t], NULL, qd_worker, &args[t]);
        }
        pthread_barrier_wait(&bar);
        uint64_t t0 = now_ns();
        for (int t = 0; t < qd; t++) pthread_join(th[t], NULL);
        uint64_t t1 = now_ns();
        pthread_barrier_destroy(&bar);

        double wall_s = (double)(t1 - t0) / 1e9;
        double iops = (double)total_ops / wall_s;
        qsort(all, total_ops, sizeof(uint64_t), cmp_u64);
        size_t i50 = total_ops / 2;
        size_t i99 = (size_t)(total_ops * 0.99);
        if (i99 >= total_ops) i99 = total_ops - 1;
        printf("    {\"qd\": %d, \"total_ops\": %zu, \"wall_s\": %.4f, \"iops\": %.0f, \"p50_us\": %.2f, \"p99_us\": %.2f, \"max_us\": %.2f}%s\n",
               qd, total_ops, wall_s, iops,
               all[i50] / 1000.0, all[i99] / 1000.0, all[total_ops - 1] / 1000.0,
               (i < 2) ? "," : "");
        free(all); free(th); free(args);
    }
    printf("  ],\n");
    close(fd);
    unlink(path);
}

/* ---------------- 3. /dev/shm (tmpfs) control ---------------- */
static void emit_tmpfs_control(const uint8_t *buf, size_t blk) {
    char path[256];
    snprintf(path, sizeof(path), "/dev/shm/.phase8_shm_%d.tmp", (int)getpid());
    const size_t mib = 128;
    const size_t bytes = mib * 1024ULL * 1024ULL;
    uint8_t *rbuf = malloc(blk);
    if (!rbuf) exit(6);

    int fd = open(path, O_CREAT | O_TRUNC | O_RDWR, 0600);
    if (fd < 0) {
        printf("  \"tmpfs_control\": {\"supported\": false, \"error\": \"%s\"},\n", strerror(errno));
        free(rbuf);
        return;
    }
    uint64_t w0 = now_ns();
    for (size_t off = 0; off < bytes; off += blk) {
        if (write_full(fd, buf, blk) != 0) { perror("shm write"); exit(7); }
    }
    uint64_t w1 = now_ns();
    lseek(fd, 0, SEEK_SET);
    uint64_t r0 = now_ns();
    size_t got = 0;
    while (got < bytes) {
        ssize_t r = read_full(fd, rbuf, blk);
        if (r <= 0) break;
        got += (size_t)r;
    }
    uint64_t r1 = now_ns();

    const size_t mmap_len = 16ULL * 1024ULL * 1024ULL;
    const size_t n_msync = 1000;
    uint8_t *map = mmap(NULL, mmap_len, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    uint64_t *ms = malloc(n_msync * sizeof(uint64_t));
    size_t np = mmap_len / 4096;
    uint64_t rng = 0x55aa55aa12345678ULL;
    for (size_t i = 0; i < n_msync; i++) {
        rng ^= rng >> 12; rng ^= rng << 25; rng ^= rng >> 27;
        size_t p = (size_t)((rng * 2685821657736338717ULL) % np);
        uint64_t s0 = now_ns();
        map[p * 4096] = (uint8_t)(map[p * 4096] ^ 0x3c);
        int mr = msync(map + p * 4096, 4096, MS_SYNC);
        uint64_t s1 = now_ns();
        ms[i] = (mr == 0) ? (s1 - s0) : 0;
    }
    munmap(map, mmap_len);
    close(fd);
    unlink(path);
    free(rbuf);

    double ws = (double)(w1 - w0) / 1e9;
    double rs = (double)(r1 - r0) / 1e9;
    printf("  \"tmpfs_control\": {\n");
    printf("    \"path\": \"/dev/shm\",\n");
    printf("    \"size_mib\": %zu,\n", mib);
    printf("    \"seq_write_mib_s\": %.2f,\n", (double)mib / ws);
    printf("    \"seq_read_mib_s\": %.2f,\n", ((double)got / (1024.0 * 1024.0)) / rs);
    print_stats_us("mmap_msync_4k", ms, n_msync, 0);
    printf("  },\n");
    free(ms);
}

/* ---------------- 4. OverlayFS metadata ops/sec ---------------- */
static void emit_metadata_ops(const char *dir) {
    char mdir[512];
    snprintf(mdir, sizeof(mdir), "%s/.phase8_meta_%d", dir, (int)getpid());
    if (mkdir(mdir, 0700) != 0) { perror("mkdir meta"); exit(8); }

    const size_t n = 1000;
    const size_t n_sync = 200;
    char fp[600];
    uint8_t payload[64];
    memset(payload, 'A', sizeof(payload));

    /* Create + write 64B + close */
    uint64_t c0 = now_ns();
    for (size_t i = 0; i < n; i++) {
        snprintf(fp, sizeof(fp), "%s/f_%zu", mdir, i);
        int fd = open(fp, O_CREAT | O_WRONLY | O_TRUNC, 0600);
        if (fd < 0 || write_full(fd, payload, sizeof(payload)) != 0) { perror("meta create"); exit(9); }
        close(fd);
    }
    uint64_t c1 = now_ns();

    /* stat */
    struct stat st;
    uint64_t s0 = now_ns();
    for (size_t i = 0; i < n; i++) {
        snprintf(fp, sizeof(fp), "%s/f_%zu", mdir, i);
        if (stat(fp, &st) != 0) { perror("meta stat"); exit(10); }
    }
    uint64_t s1 = now_ns();

    /* unlink */
    uint64_t u0 = now_ns();
    for (size_t i = 0; i < n; i++) {
        snprintf(fp, sizeof(fp), "%s/f_%zu", mdir, i);
        if (unlink(fp) != 0) { perror("meta unlink"); exit(11); }
    }
    uint64_t u1 = now_ns();

    /* create + write 64B + fdatasync + close + unlink */
    uint64_t fs0 = now_ns();
    for (size_t i = 0; i < n_sync; i++) {
        snprintf(fp, sizeof(fp), "%s/s_%zu", mdir, i);
        int fd = open(fp, O_CREAT | O_WRONLY | O_TRUNC, 0600);
        if (fd < 0 || write_full(fd, payload, sizeof(payload)) != 0 || fdatasync(fd) != 0) {
            perror("meta fsync"); exit(12);
        }
        close(fd);
        if (unlink(fp) != 0) { perror("meta sunlink"); exit(13); }
    }
    uint64_t fs1 = now_ns();

    rmdir(mdir);

    double cs = (double)(c1 - c0) / 1e9;
    double ss = (double)(s1 - s0) / 1e9;
    double us = (double)(u1 - u0) / 1e9;
    double fss = (double)(fs1 - fs0) / 1e9;
    printf("  \"overlayfs_metadata_ops\": {\n");
    printf("    \"create_64b_close\": {\"n\": %zu, \"elapsed_s\": %.4f, \"ops_per_s\": %.0f},\n", n, cs, (double)n / cs);
    printf("    \"stat\": {\"n\": %zu, \"elapsed_s\": %.4f, \"ops_per_s\": %.0f},\n", n, ss, (double)n / ss);
    printf("    \"unlink\": {\"n\": %zu, \"elapsed_s\": %.4f, \"ops_per_s\": %.0f},\n", n, us, (double)n / us);
    printf("    \"create_64b_fdatasync_unlink\": {\"n\": %zu, \"elapsed_s\": %.4f, \"ops_per_s\": %.1f, \"avg_ms\": %.2f}\n",
           n_sync, fss, (double)n_sync / fss, (fss * 1000.0) / (double)n_sync);
    printf("  }\n");
}

int main(int argc, char **argv) {
    const char *dir = (argc > 1) ? argv[1] : ".";
    const size_t blk = 1024ULL * 1024ULL;
    void *buf = NULL;
    if (posix_memalign(&buf, 4096, blk) != 0) return 1;
    uint8_t *b = (uint8_t *)buf;
    for (size_t i = 0; i < blk; i++) b[i] = (uint8_t)((i * 37 + 13) & 0xff);

    printf("{\n");
    emit_write_sweep(dir, b, blk);
    emit_qd_scaling(dir, b, blk);
    emit_tmpfs_control(b, blk);
    emit_metadata_ops(dir);
    printf("}\n");
    free(buf);
    return 0;
}
