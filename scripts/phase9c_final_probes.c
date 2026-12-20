#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <immintrin.h>
#include <linux/io_uring.h>
#include <pthread.h>
#include <sched.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/syscall.h>
#include <time.h>
#include <unistd.h>

static inline uint64_t now_ns(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000000000ULL + (uint64_t)ts.tv_nsec;
}

static void pin_cpu(int cpu) {
    cpu_set_t set;
    CPU_ZERO(&set);
    CPU_SET(cpu, &set);
    (void)pthread_setaffinity_np(pthread_self(), sizeof(set), &set);
}

/* ---------------- 1. Scalar vs AVX2 vs AVX-512 FMA ---------------- */
__attribute__((target("sse2")))
static double bench_scalar(uint64_t iters) {
    double a0=1.0, a1=2.0, a2=3.0, a3=4.0;
    double b=1.0000001, c=0.0000003;
    for (uint64_t i = 0; i < iters; i++) {
        a0 = a0 * b + c;
        a1 = a1 * b + c;
        a2 = a2 * b + c;
        a3 = a3 * b + c;
    }
    return a0 + a1 + a2 + a3;
}

__attribute__((target("avx2,fma")))
static double bench_avx2(uint64_t iters) {
    __m256d v0 = _mm256_set1_pd(1.0);
    __m256d v1 = _mm256_set1_pd(2.0);
    __m256d v2 = _mm256_set1_pd(3.0);
    __m256d v3 = _mm256_set1_pd(4.0);
    __m256d b  = _mm256_set1_pd(1.0000001);
    __m256d c  = _mm256_set1_pd(0.0000003);
    for (uint64_t i = 0; i < iters; i++) {
        v0 = _mm256_fmadd_pd(v0, b, c);
        v1 = _mm256_fmadd_pd(v1, b, c);
        v2 = _mm256_fmadd_pd(v2, b, c);
        v3 = _mm256_fmadd_pd(v3, b, c);
    }
    __m256d s = _mm256_add_pd(_mm256_add_pd(v0, v1), _mm256_add_pd(v2, v3));
    double out[4];
    _mm256_storeu_pd(out, s);
    return out[0] + out[1] + out[2] + out[3];
}

__attribute__((target("avx512f")))
static double bench_avx512(uint64_t iters) {
    __m512d v0 = _mm512_set1_pd(1.0);
    __m512d v1 = _mm512_set1_pd(2.0);
    __m512d v2 = _mm512_set1_pd(3.0);
    __m512d v3 = _mm512_set1_pd(4.0);
    __m512d b  = _mm512_set1_pd(1.0000001);
    __m512d c  = _mm512_set1_pd(0.0000003);
    for (uint64_t i = 0; i < iters; i++) {
        v0 = _mm512_fmadd_pd(v0, b, c);
        v1 = _mm512_fmadd_pd(v1, b, c);
        v2 = _mm512_fmadd_pd(v2, b, c);
        v3 = _mm512_fmadd_pd(v3, b, c);
    }
    __m512d s = _mm512_add_pd(_mm512_add_pd(v0, v1), _mm512_add_pd(v2, v3));
    double out[8];
    _mm512_storeu_pd(out, s);
    return out[0] + out[1] + out[2] + out[3] + out[4] + out[5] + out[6] + out[7];
}

struct simd_arg {
    int cpu;
    int mode; /* 0=scalar, 1=avx2, 2=avx512 */
    uint64_t iters;
    pthread_barrier_t *bar;
    double elapsed_s;
    double sink;
};

static void *simd_worker(void *arg) {
    struct simd_arg *a = (struct simd_arg *)arg;
    pin_cpu(a->cpu);
    /* Short warm-up */
    if (a->mode == 0) a->sink = bench_scalar(5000000ULL);
    else if (a->mode == 1) a->sink = bench_avx2(5000000ULL);
    else a->sink = bench_avx512(5000000ULL);
    pthread_barrier_wait(a->bar);
    uint64_t t0 = now_ns();
    if (a->mode == 0) a->sink += bench_scalar(a->iters);
    else if (a->mode == 1) a->sink += bench_avx2(a->iters);
    else a->sink += bench_avx512(a->iters);
    uint64_t t1 = now_ns();
    a->elapsed_s = (double)(t1 - t0) / 1e9;
    return NULL;
}

static void run_simd(const char *label, int mode, int nthr, uint64_t iters, double flops_per_iter, int comma) {
    pthread_barrier_t bar;
    pthread_barrier_init(&bar, NULL, (unsigned)nthr);
    pthread_t th[4];
    struct simd_arg args[4];
    for (int i = 0; i < nthr; i++) {
        args[i] = (struct simd_arg){ .cpu = i, .mode = mode, .iters = iters, .bar = &bar };
        pthread_create(&th[i], NULL, simd_worker, &args[i]);
    }
    double max_s = 0.0, sink = 0.0;
    for (int i = 0; i < nthr; i++) {
        pthread_join(th[i], NULL);
        if (args[i].elapsed_s > max_s) max_s = args[i].elapsed_s;
        sink += args[i].sink;
    }
    pthread_barrier_destroy(&bar);
    double gflops = ((double)nthr * (double)iters * flops_per_iter / max_s) / 1e9;
    printf("    \"%s\": {\"threads\": %d, \"iters\": %llu, \"wall_s\": %.4f, \"agg_gflops\": %.2f, \"per_thread_gflops\": %.2f, \"sink\": %.2f}%s\n",
           label, nthr, (unsigned long long)iters, max_s, gflops, gflops / (double)nthr, sink, comma ? "," : "");
}

/* ---------------- 2. tmpfs ftruncate + mmap cold write vs write() ---------------- */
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

static void emit_tmpfs_mmap(void) {
    const size_t mib = 128;
    const size_t bytes = mib * 1024ULL * 1024ULL;
    const size_t blk = 1024ULL * 1024ULL;
    uint8_t *buf = malloc(blk);
    if (!buf) exit(1);
    memset(buf, 0x5A, blk);

    char p1[128], p2[128];
    snprintf(p1, sizeof(p1), "/dev/shm/.p9c_write_%d.tmp", (int)getpid());
    snprintf(p2, sizeof(p2), "/dev/shm/.p9c_mmap_%d.tmp", (int)getpid());

    int fd1 = open(p1, O_CREAT | O_TRUNC | O_RDWR, 0600);
    uint64_t t0 = now_ns();
    for (size_t off = 0; off < bytes; off += blk) {
        if (write_full(fd1, buf, blk) != 0) exit(2);
    }
    uint64_t t1 = now_ns();
    close(fd1);
    unlink(p1);

    int fd2 = open(p2, O_CREAT | O_TRUNC | O_RDWR, 0600);
    if (ftruncate(fd2, (off_t)bytes) != 0) exit(3);
    uint8_t *map = mmap(NULL, bytes, PROT_READ | PROT_WRITE, MAP_SHARED, fd2, 0);
    if (map == MAP_FAILED) exit(4);
    uint64_t m0 = now_ns();
    for (size_t off = 0; off < bytes; off += blk) {
        memcpy(map + off, buf, blk);
    }
    uint64_t m1 = now_ns();
    /* Pass 2 overwrite via mmap */
    uint64_t m2 = now_ns();
    for (size_t off = 0; off < bytes; off += blk) {
        memcpy(map + off, buf, blk);
    }
    uint64_t m3 = now_ns();
    munmap(map, bytes);
    close(fd2);
    unlink(p2);
    free(buf);

    /* Also test pwrite() after fallocate/ftruncate */
    char p3[128];
    snprintf(p3, sizeof(p3), "/dev/shm/.p9c_falloc_%d.tmp", (int)getpid());
    buf = malloc(blk);
    memset(buf, 0x33, blk);
    int fd3 = open(p3, O_CREAT | O_TRUNC | O_RDWR, 0600);
    uint64_t f0 = now_ns();
    int fa_rc = posix_fallocate(fd3, 0, (off_t)bytes);
    uint64_t f1 = now_ns();
    for (size_t off = 0; off < bytes; off += blk) {
        if (write_full(fd3, buf, blk) != 0) exit(5);
    }
    uint64_t f2 = now_ns();
    close(fd3);
    unlink(p3);
    free(buf);

    double ws = (t1 - t0) / 1e9;
    double ms1 = (m1 - m0) / 1e9;
    double ms2 = (m3 - m2) / 1e9;
    double fs_alloc = (f1 - f0) / 1e9;
    double fs_wr = (f2 - f1) / 1e9;
    printf("  \"tmpfs_alloc_comparison\": {\n");
    printf("    \"size_mib\": %zu,\n", mib);
    printf("    \"fresh_write_s\": %.4f, \"fresh_write_mib_s\": %.2f,\n", ws, (double)mib / ws);
    printf("    \"ftruncate_mmap_cold_s\": %.4f, \"ftruncate_mmap_cold_mib_s\": %.2f,\n", ms1, (double)mib / ms1);
    printf("    \"ftruncate_mmap_warm_s\": %.4f, \"ftruncate_mmap_warm_mib_s\": %.2f,\n", ms2, (double)mib / ms2);
    printf("    \"posix_fallocate_rc\": %d, \"fallocate_s\": %.4f, \"write_after_fallocate_s\": %.4f, \"write_after_fallocate_mib_s\": %.2f\n",
           fa_rc, fs_alloc, fs_wr, (double)mib / fs_wr);
    printf("  },\n");
}

/* ---------------- 3. Verify MADV_HUGEPAGE via /proc/self/smaps ---------------- */
static void read_smaps_anon_huge(uintptr_t start, uintptr_t end, long *size_kb, long *rss_kb, long *thp_kb) {
    (void)end;
    *size_kb = *rss_kb = *thp_kb = -1;
    FILE *f = fopen("/proc/self/smaps", "r");
    if (!f) return;
    char line[512];
    int match = 0;
    while (fgets(line, sizeof(line), f)) {
        uintptr_t s = 0, e = 0;
        if (sscanf(line, "%lx-%lx ", &s, &e) == 2 && strchr(line, '-')) {
            match = (s <= start && start < e);
            if (match) {
                *size_kb = *rss_kb = *thp_kb = 0;
            }
            continue;
        }
        if (match) {
            long v = 0;
            if (sscanf(line, "Size: %ld kB", &v) == 1) *size_kb = v;
            else if (sscanf(line, "Rss: %ld kB", &v) == 1) *rss_kb = v;
            else if (sscanf(line, "AnonHugePages: %ld kB", &v) == 1) { *thp_kb = v; break; }
        }
    }
    fclose(f);
}

static void emit_thp_smaps(void) {
    const size_t bytes = 32ULL * 1024ULL * 1024ULL;
    void *p = NULL;
    if (posix_memalign(&p, 2 * 1024 * 1024, bytes) != 0) exit(6);
    int adv_rc = madvise(p, bytes, MADV_HUGEPAGE);
    memset(p, 0x42, bytes);
    long sz_kb = -1, rss_kb = -1, thp_kb = -1;
    read_smaps_anon_huge((uintptr_t)p, (uintptr_t)p + bytes, &sz_kb, &rss_kb, &thp_kb);
    free(p);
    printf("  \"madv_hugepage_smaps_check\": {\"alloc_mib\": 32, \"madvise_rc\": %d, \"vma_size_kb\": %ld, \"vma_rss_kb\": %ld, \"anon_hugepages_kb\": %ld},\n",
           adv_rc, sz_kb, rss_kb, thp_kb);
}

/* ---------------- 4. io_uring_setup availability ---------------- */
static void emit_io_uring(void) {
    struct io_uring_params params;
    memset(&params, 0, sizeof(params));
    errno = 0;
    long fd = syscall(SYS_io_uring_setup, 8, &params);
    int err = errno;
    if (fd >= 0) {
        close((int)fd);
        printf("  \"io_uring_setup\": {\"supported\": true, \"errno\": 0, \"features\": \"0x%x\"}\n", params.features);
    } else {
        printf("  \"io_uring_setup\": {\"supported\": false, \"errno\": %d, \"error\": \"%s\"}\n", err, strerror(err));
    }
}

int main(void) {
    const uint64_t iters = 100000000ULL;
    printf("{\n");
    printf("  \"simd_fma_scaling\": {\n");
    run_simd("scalar_1t", 0, 1, iters, 8.0, 1);
    run_simd("avx2_1t",   1, 1, iters, 32.0, 1);
    run_simd("avx512_1t", 2, 1, iters, 64.0, 1);
    run_simd("avx2_4t",   1, 4, iters, 32.0, 1);
    run_simd("avx512_4t", 2, 4, iters, 64.0, 0);
    printf("  },\n");
    emit_tmpfs_mmap();
    emit_thp_smaps();
    emit_io_uring();
    printf("}\n");
    return 0;
}
