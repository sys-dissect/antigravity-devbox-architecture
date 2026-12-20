#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

static inline uint64_t now_ns(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000000000ULL + (uint64_t)ts.tv_nsec;
}

static int write_full(int fd, const void *buf, size_t len) {
    const uint8_t *p = (const uint8_t *)buf;
    size_t done = 0;
    while (done < len) {
        ssize_t r = write(fd, p + done, len - done);
        if (r < 0) { if (errno == EINTR) continue; return -1; }
        done += (size_t)r;
    }
    return 0;
}

static ssize_t read_full(int fd, void *buf, size_t len) {
    uint8_t *p = (uint8_t *)buf;
    size_t done = 0;
    while (done < len) {
        ssize_t r = read(fd, p + done, len - done);
        if (r < 0) { if (errno == EINTR) continue; return -1; }
        if (r == 0) break;
        done += (size_t)r;
    }
    return (ssize_t)done;
}

int main(void) {
    const size_t mib = 128;
    const size_t bytes = mib * 1024ULL * 1024ULL;
    const size_t blk = 1024ULL * 1024ULL;
    uint8_t *buf = malloc(blk);
    uint8_t *rbuf = malloc(blk);
    if (!buf || !rbuf) return 1;
    for (size_t i = 0; i < blk; i++) buf[i] = (uint8_t)((i * 17 + 3) & 0xff);

    char path[256];
    snprintf(path, sizeof(path), "/dev/shm/.phase9b_shm_%d.tmp", (int)getpid());
    int fd = open(path, O_CREAT | O_TRUNC | O_RDWR, 0600);
    if (fd < 0) { perror("open shm"); return 2; }

    /* Pass 1: fresh write (allocates tmpfs pages + faults) */
    uint64_t t0 = now_ns();
    for (size_t off = 0; off < bytes; off += blk) {
        if (write_full(fd, buf, blk) != 0) { perror("pass1"); return 3; }
    }
    uint64_t t1 = now_ns();

    /* Pass 2: overwrite in-place (no O_TRUNC, pages already allocated) */
    lseek(fd, 0, SEEK_SET);
    uint64_t t2 = now_ns();
    for (size_t off = 0; off < bytes; off += blk) {
        if (write_full(fd, buf, blk) != 0) { perror("pass2"); return 4; }
    }
    uint64_t t3 = now_ns();

    /* Pass 3: overwrite in-place again */
    lseek(fd, 0, SEEK_SET);
    uint64_t t4 = now_ns();
    for (size_t off = 0; off < bytes; off += blk) {
        if (write_full(fd, buf, blk) != 0) { perror("pass3"); return 5; }
    }
    uint64_t t5 = now_ns();

    /* Warm read */
    lseek(fd, 0, SEEK_SET);
    uint64_t t6 = now_ns();
    size_t got = 0;
    while (got < bytes) {
        ssize_t r = read_full(fd, rbuf, blk);
        if (r <= 0) break;
        got += (size_t)r;
    }
    uint64_t t7 = now_ns();
    close(fd);
    unlink(path);

    /* Anonymous mmap first-touch (4K stride) vs full memset pass 1 & pass 2 */
    uint8_t *m1 = mmap(NULL, bytes, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (m1 == MAP_FAILED) { perror("mmap m1"); return 6; }
    uint64_t a0 = now_ns();
    for (size_t off = 0; off < bytes; off += 4096) m1[off] = (uint8_t)(off >> 12);
    uint64_t a1 = now_ns();
    memset(m1, 0x22, bytes);
    uint64_t a2 = now_ns();
    memset(m1, 0x44, bytes);
    uint64_t a3 = now_ns();
    munmap(m1, bytes);

    /* Anonymous mmap full memset from cold (no 4K pre-touch) */
    uint8_t *m2 = mmap(NULL, bytes, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (m2 == MAP_FAILED) { perror("mmap m2"); return 7; }
    uint64_t b0 = now_ns();
    memset(m2, 0x77, bytes);
    uint64_t b1 = now_ns();
    memset(m2, 0x88, bytes);
    uint64_t b2 = now_ns();
    munmap(m2, bytes);

    double n_pages = (double)(bytes / 4096);
    printf("{\n");
    printf("  \"size_mib\": %zu,\n", mib);
    printf("  \"tmpfs_write_passes\": {\n");
    printf("    \"fresh_pass1_s\": %.4f, \"fresh_pass1_mib_s\": %.2f,\n", (t1-t0)/1e9, (double)mib/((t1-t0)/1e9));
    printf("    \"overwrite_pass2_s\": %.4f, \"overwrite_pass2_mib_s\": %.2f,\n", (t3-t2)/1e9, (double)mib/((t3-t2)/1e9));
    printf("    \"overwrite_pass3_s\": %.4f, \"overwrite_pass3_mib_s\": %.2f,\n", (t5-t4)/1e9, (double)mib/((t5-t4)/1e9));
    printf("    \"warm_read_s\": %.4f, \"warm_read_mib_s\": %.2f\n", (t7-t6)/1e9, ((double)got/(1024.0*1024.0))/((t7-t6)/1e9));
    printf("  },\n");
    printf("  \"anon_mmap_fault_vs_warm\": {\n");
    printf("    \"stride_4k_touch_s\": %.4f, \"stride_4k_touch_us_per_page\": %.2f, \"stride_4k_equiv_mib_s\": %.2f,\n",
           (a1-a0)/1e9, ((a1-a0)/1e3)/n_pages, (double)mib/((a1-a0)/1e9));
    printf("    \"memset_after_touch_s\": %.4f, \"memset_after_touch_mib_s\": %.2f,\n",
           (a2-a1)/1e9, (double)mib/((a2-a1)/1e9));
    printf("    \"memset_warm_repeat_s\": %.4f, \"memset_warm_repeat_mib_s\": %.2f,\n",
           (a3-a2)/1e9, (double)mib/((a3-a2)/1e9));
    printf("    \"cold_memset_pass1_s\": %.4f, \"cold_memset_pass1_mib_s\": %.2f,\n",
           (b1-b0)/1e9, (double)mib/((b1-b0)/1e9));
    printf("    \"cold_memset_pass2_s\": %.4f, \"cold_memset_pass2_mib_s\": %.2f\n",
           (b2-b1)/1e9, (double)mib/((b2-b1)/1e9));
    printf("  }\n");
    printf("}\n");

    free(buf);
    free(rbuf);
    return 0;
}
