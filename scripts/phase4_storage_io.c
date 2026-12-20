#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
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

static void print_stats_us(const char *name, uint64_t *samples_ns, size_t n, int trailing_comma) {
    qsort(samples_ns, n, sizeof(uint64_t), cmp_u64);
    double sum = 0.0;
    for (size_t i = 0; i < n; i++) sum += (double)samples_ns[i];
    double mean_us = (sum / (double)n) / 1000.0;
    size_t i50 = (size_t)(n * 0.50);
    size_t i95 = (size_t)(n * 0.95);
    size_t i99 = (size_t)(n * 0.99);
    if (i50 >= n) i50 = n - 1;
    if (i95 >= n) i95 = n - 1;
    if (i99 >= n) i99 = n - 1;
    printf("  \"%s\": {\"n\": %zu, \"unit\": \"us\", \"min\": %.2f, \"p50\": %.2f, \"p95\": %.2f, \"p99\": %.2f, \"max\": %.2f, \"mean\": %.2f}%s\n",
           name, n,
           samples_ns[0] / 1000.0,
           samples_ns[i50] / 1000.0,
           samples_ns[i95] / 1000.0,
           samples_ns[i99] / 1000.0,
           samples_ns[n - 1] / 1000.0,
           mean_us,
           trailing_comma ? "," : "");
}

static ssize_t write_full(int fd, const void *buf, size_t len) {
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
    return (ssize_t)done;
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

int main(int argc, char **argv) {
    const char *dir = (argc > 1) ? argv[1] : ".";
    char path[512];
    snprintf(path, sizeof(path), "%s/.phase4_io_probe_%d.tmp", dir, (int)getpid());

    const size_t seq_mib = 256;
    const size_t seq_bytes = seq_mib * 1024ULL * 1024ULL;
    const size_t blk = 1024ULL * 1024ULL; /* 1 MiB */
    const size_t direct_mib = 128;
    const size_t direct_bytes = direct_mib * 1024ULL * 1024ULL;

    void *buf = NULL;
    if (posix_memalign(&buf, 4096, blk) != 0) {
        perror("posix_memalign");
        return 1;
    }
    /* Non-zero deterministic pattern to avoid sparse/zero-page shortcuts */
    uint8_t *b = (uint8_t *)buf;
    for (size_t i = 0; i < blk; i++) b[i] = (uint8_t)((i * 31 + 17) & 0xff);

    printf("{\n");
    printf("  \"probe_path\": \"%s\",\n", dir);

    /* 1. Buffered sequential write + fdatasync */
    int fd = open(path, O_CREAT | O_TRUNC | O_RDWR, 0600);
    if (fd < 0) {
        perror("open buffered write");
        free(buf);
        return 2;
    }
    uint64_t t0 = now_ns();
    for (size_t off = 0; off < seq_bytes; off += blk) {
        if (write_full(fd, buf, blk) != (ssize_t)blk) {
            perror("write_full");
            close(fd);
            unlink(path);
            free(buf);
            return 3;
        }
    }
    uint64_t t_written = now_ns();
    if (fdatasync(fd) != 0) {
        perror("fdatasync");
    }
    uint64_t t_synced = now_ns();
    double buf_write_s = (double)(t_written - t0) / 1e9;
    double sync_total_s = (double)(t_synced - t0) / 1e9;
    double fdatasync_s = (double)(t_synced - t_written) / 1e9;
    printf("  \"seq_write_buffered\": {\"size_mib\": %zu, \"block_kib\": 1024, \"write_only_s\": %.4f, \"write_only_mib_s\": %.2f, \"fdatasync_s\": %.4f, \"total_synced_s\": %.4f, \"synced_mib_s\": %.2f},\n",
           seq_mib, buf_write_s, (double)seq_mib / buf_write_s, fdatasync_s, sync_total_s, (double)seq_mib / sync_total_s);

    /* 2. Warm page-cache sequential read */
    lseek(fd, 0, SEEK_SET);
    uint64_t r0 = now_ns();
    size_t total_read = 0;
    while (total_read < seq_bytes) {
        ssize_t r = read_full(fd, buf, blk);
        if (r <= 0) break;
        total_read += (size_t)r;
    }
    uint64_t r1 = now_ns();
    double read_warm_s = (double)(r1 - r0) / 1e9;
    printf("  \"seq_read_cached\": {\"size_mib\": %zu, \"block_kib\": 1024, \"elapsed_s\": %.4f, \"mib_s\": %.2f},\n",
           seq_mib, read_warm_s, ((double)total_read / (1024.0 * 1024.0)) / read_warm_s);
    close(fd);

    /* 3. O_DIRECT sequential write (bypasses page cache if supported) */
    int dfd = open(path, O_CREAT | O_TRUNC | O_RDWR | O_DIRECT, 0600);
    int odirect_ok = 0;
    if (dfd < 0) {
        printf("  \"o_direct\": {\"supported\": false, \"errno\": %d, \"error\": \"%s\"},\n", errno, strerror(errno));
    } else {
        odirect_ok = 1;
        uint64_t dw0 = now_ns();
        int dw_err = 0;
        for (size_t off = 0; off < direct_bytes; off += blk) {
            if (write_full(dfd, buf, blk) != (ssize_t)blk) {
                dw_err = errno;
                break;
            }
        }
        uint64_t dw1 = now_ns();
        if (dw_err != 0) {
            printf("  \"o_direct\": {\"supported\": false, \"errno\": %d, \"error\": \"%s\"},\n", dw_err, strerror(dw_err));
            odirect_ok = 0;
        } else {
            double dw_s = (double)(dw1 - dw0) / 1e9;
            /* O_DIRECT sequential read */
            lseek(dfd, 0, SEEK_SET);
            uint64_t dr0 = now_ns();
            size_t dr_total = 0;
            while (dr_total < direct_bytes) {
                ssize_t r = read_full(dfd, buf, blk);
                if (r <= 0) break;
                dr_total += (size_t)r;
            }
            uint64_t dr1 = now_ns();
            double dr_s = (double)(dr1 - dr0) / 1e9;
            printf("  \"o_direct\": {\"supported\": true, \"size_mib\": %zu, \"block_kib\": 1024, \"write_s\": %.4f, \"write_mib_s\": %.2f, \"read_s\": %.4f, \"read_mib_s\": %.2f},\n",
                   direct_mib, dw_s, (double)direct_mib / dw_s, dr_s, ((double)dr_total / (1024.0 * 1024.0)) / dr_s);

            /* 4. O_DIRECT random 4 KiB read latency (QD=1, 2000 ops over 128 MiB) */
            const size_t n_rand_r = 2000;
            const size_t n_4k = direct_bytes / 4096;
            uint64_t *r_samples = malloc(n_rand_r * sizeof(uint64_t));
            uint64_t rng = 0x123456789abcdef1ULL;
            for (size_t i = 0; i < 50; i++) {
                rng ^= rng >> 12; rng ^= rng << 25; rng ^= rng >> 27;
                off_t off = (off_t)((rng * 2685821657736338717ULL) % n_4k) * 4096;
                if (pread(dfd, buf, 4096, off) != 4096) break;
            }
            double sum_r = 0.0;
            for (size_t i = 0; i < n_rand_r; i++) {
                rng ^= rng >> 12; rng ^= rng << 25; rng ^= rng >> 27;
                off_t off = (off_t)((rng * 2685821657736338717ULL) % n_4k) * 4096;
                uint64_t s0 = now_ns();
                ssize_t rr = pread(dfd, buf, 4096, off);
                uint64_t s1 = now_ns();
                if (rr != 4096) { r_samples[i] = 0; continue; }
                r_samples[i] = s1 - s0;
                sum_r += (double)r_samples[i];
            }
            double iops_r = (double)n_rand_r / (sum_r / 1e9);
            printf("  \"rand4k_read_odirect_iops\": %.0f,\n", iops_r);
            print_stats_us("rand4k_read_odirect_latency", r_samples, n_rand_r, 1);
            free(r_samples);
        }
        close(dfd);
    }

    /* Ensure file exists at least 64 MiB for sync write + mmap tests */
    fd = open(path, O_CREAT | O_RDWR, 0600);
    if (fd < 0) {
        perror("open sync test");
        unlink(path);
        free(buf);
        return 4;
    }
    const size_t sync_file_bytes = 64ULL * 1024ULL * 1024ULL;
    if (odirect_ok == 0) {
        for (size_t off = 0; off < sync_file_bytes; off += blk) {
            if (write_full(fd, buf, blk) != (ssize_t)blk) break;
        }
        fdatasync(fd);
    }

    /* 5. Random 4 KiB pwrite + fdatasync latency (1000 samples over 64 MiB) */
    const size_t n_sync = 1000;
    const size_t n_4k_sync = sync_file_bytes / 4096;
    uint64_t *w_samples = malloc(n_sync * sizeof(uint64_t));
    uint64_t rng = 0xfedcba9876543211ULL;
    for (size_t i = 0; i < 20; i++) {
        rng ^= rng >> 12; rng ^= rng << 25; rng ^= rng >> 27;
        off_t off = (off_t)((rng * 2685821657736338717ULL) % n_4k_sync) * 4096;
        b[0] = (uint8_t)i;
        ssize_t warm_wr = pwrite(fd, buf, 4096, off);
        if (warm_wr < 0) { /* warm-up only; ignore */ }
        fdatasync(fd);
    }
    for (size_t i = 0; i < n_sync; i++) {
        rng ^= rng >> 12; rng ^= rng << 25; rng ^= rng >> 27;
        off_t off = (off_t)((rng * 2685821657736338717ULL) % n_4k_sync) * 4096;
        b[0] = (uint8_t)(i & 0xff);
        uint64_t s0 = now_ns();
        ssize_t wr = pwrite(fd, buf, 4096, off);
        int sr = fdatasync(fd);
        uint64_t s1 = now_ns();
        w_samples[i] = (wr == 4096 && sr == 0) ? (s1 - s0) : 0;
    }
    print_stats_us("rand4k_pwrite_fdatasync_latency", w_samples, n_sync, 1);
    free(w_samples);

    /* 6. mmap dirty 4 KiB + msync(MS_SYNC) latency (1000 samples over 16 MiB) */
    const size_t mmap_len = 16ULL * 1024ULL * 1024ULL;
    const size_t n_msync = 1000;
    uint8_t *map = mmap(NULL, mmap_len, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    if (map == MAP_FAILED) {
        printf("  \"mmap_msync_4k_latency\": {\"supported\": false, \"error\": \"%s\"}\n", strerror(errno));
    } else {
        uint64_t *m_samples = malloc(n_msync * sizeof(uint64_t));
        size_t n_pages = mmap_len / 4096;
        for (size_t i = 0; i < 20; i++) {
            size_t p = (i * 131) % n_pages;
            map[p * 4096] = (uint8_t)(i + 1);
            msync(map + p * 4096, 4096, MS_SYNC);
        }
        for (size_t i = 0; i < n_msync; i++) {
            rng ^= rng >> 12; rng ^= rng << 25; rng ^= rng >> 27;
            size_t p = (size_t)((rng * 2685821657736338717ULL) % n_pages);
            uint64_t s0 = now_ns();
            map[p * 4096] = (uint8_t)(map[p * 4096] ^ 0x5a);
            int mr = msync(map + p * 4096, 4096, MS_SYNC);
            uint64_t s1 = now_ns();
            m_samples[i] = (mr == 0) ? (s1 - s0) : 0;
        }
        print_stats_us("mmap_msync_4k_latency", m_samples, n_msync, 0);
        free(m_samples);
        munmap(map, mmap_len);
    }

    close(fd);
    unlink(path);
    free(buf);
    printf("}\n");
    return 0;
}
