#define _GNU_SOURCE
#include <cpuid.h>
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

static int cmp_u64(const void *a, const void *b) {
    uint64_t x = *(const uint64_t *)a;
    uint64_t y = *(const uint64_t *)b;
    return (x > y) - (x < y);
}

static void print_stats(const char *name, uint64_t *samples, size_t n, const char *unit) {
    qsort(samples, n, sizeof(uint64_t), cmp_u64);
    double sum = 0.0;
    for (size_t i = 0; i < n; i++) sum += (double)samples[i];
    double mean = sum / (double)n;
    size_t i50 = (size_t)(n * 0.50);
    size_t i95 = (size_t)(n * 0.95);
    size_t i99 = (size_t)(n * 0.99);
    if (i50 >= n) i50 = n - 1;
    if (i95 >= n) i95 = n - 1;
    if (i99 >= n) i99 = n - 1;
    printf("    \"%s\": {\"n\": %zu, \"unit\": \"%s\", \"min\": %llu, \"p50\": %llu, \"p95\": %llu, \"p99\": %llu, \"max\": %llu, \"mean\": %.2f}",
           name, n, unit,
           (unsigned long long)samples[0],
           (unsigned long long)samples[i50],
           (unsigned long long)samples[i95],
           (unsigned long long)samples[i99],
           (unsigned long long)samples[n - 1],
           mean);
}

static void cpuid_leaf(uint32_t leaf, uint32_t subleaf, uint32_t *a, uint32_t *b, uint32_t *c, uint32_t *d) {
    __cpuid_count(leaf, subleaf, *a, *b, *c, *d);
}

static void emit_cpuid(void) {
    uint32_t a, b, c, d;
    char vendor[13] = {0};
    cpuid_leaf(0, 0, &a, &b, &c, &d);
    uint32_t max_basic = a;
    memcpy(vendor + 0, &b, 4);
    memcpy(vendor + 4, &d, 4);
    memcpy(vendor + 8, &c, 4);

    cpuid_leaf(1, 0, &a, &b, &c, &d);
    uint32_t stepping = a & 0xf;
    uint32_t model = (a >> 4) & 0xf;
    uint32_t family = (a >> 8) & 0xf;
    uint32_t ext_model = (a >> 16) & 0xf;
    uint32_t ext_family = (a >> 20) & 0xff;
    uint32_t disp_family = (family == 0xf) ? (family + ext_family) : family;
    uint32_t disp_model = (family == 0x6 || family == 0xf) ? ((ext_model << 4) + model) : model;
    int hypervisor_present = (c >> 31) & 1;

    char hv_vendor[13] = {0};
    uint32_t ha = 0, hb = 0, hc = 0, hd = 0;
    uint32_t h1a = 0, h1b = 0, h1c = 0, h1d = 0;
    if (hypervisor_present) {
        cpuid_leaf(0x40000000, 0, &ha, &hb, &hc, &hd);
        memcpy(hv_vendor + 0, &hb, 4);
        memcpy(hv_vendor + 4, &hc, 4);
        memcpy(hv_vendor + 8, &hd, 4);
        cpuid_leaf(0x40000001, 0, &h1a, &h1b, &h1c, &h1d);
    }

    char brand[49] = {0};
    cpuid_leaf(0x80000000, 0, &a, &b, &c, &d);
    uint32_t max_ext = a;
    if (max_ext >= 0x80000004) {
        cpuid_leaf(0x80000002, 0, (uint32_t *)(brand + 0), (uint32_t *)(brand + 4), (uint32_t *)(brand + 8), (uint32_t *)(brand + 12));
        cpuid_leaf(0x80000003, 0, (uint32_t *)(brand + 16), (uint32_t *)(brand + 20), (uint32_t *)(brand + 24), (uint32_t *)(brand + 28));
        cpuid_leaf(0x80000004, 0, (uint32_t *)(brand + 32), (uint32_t *)(brand + 36), (uint32_t *)(brand + 40), (uint32_t *)(brand + 44));
    }

    /* Trim leading spaces in brand */
    char *bp = brand;
    while (*bp == ' ') bp++;

    /* Check leaf 0x0b / 0x1f x2APIC topology if available */
    uint32_t t0_a=0, t0_b=0, t0_c=0, t0_d=0, t1_a=0, t1_b=0, t1_c=0, t1_d=0;
    if (max_basic >= 0x0b) {
        cpuid_leaf(0x0b, 0, &t0_a, &t0_b, &t0_c, &t0_d);
        cpuid_leaf(0x0b, 1, &t1_a, &t1_b, &t1_c, &t1_d);
    }

    printf("  \"cpuid\": {\n");
    printf("    \"vendor\": \"%s\",\n", vendor);
    printf("    \"brand\": \"%s\",\n", bp);
    printf("    \"max_basic_leaf\": \"0x%x\",\n", max_basic);
    printf("    \"max_ext_leaf\": \"0x%x\",\n", max_ext);
    printf("    \"family\": %u, \"model\": %u, \"stepping\": %u,\n", disp_family, disp_model, stepping);
    printf("    \"hypervisor_bit\": %d,\n", hypervisor_present);
    printf("    \"hv_leaf_40000000\": {\"eax\": \"0x%x\", \"ebx\": \"0x%x\", \"ecx\": \"0x%x\", \"edx\": \"0x%x\", \"signature\": \"%s\"},\n",
           ha, hb, hc, hd, hv_vendor);
    printf("    \"hv_leaf_40000001\": {\"eax\": \"0x%x\", \"ebx\": \"0x%x\", \"ecx\": \"0x%x\", \"edx\": \"0x%x\"},\n",
           h1a, h1b, h1c, h1d);
    printf("    \"leaf_0b_smt\": {\"shift\": %u, \"logical\": %u},\n", t0_a & 0x1f, t0_b & 0xffff);
    printf("    \"leaf_0b_core\": {\"shift\": %u, \"logical\": %u}\n", t1_a & 0x1f, t1_b & 0xffff);
    printf("  },\n");
}

struct pipe_arg {
    int rfd;
    int wfd;
    size_t iters;
};

static void *pipe_echo_thread(void *arg) {
    struct pipe_arg *p = (struct pipe_arg *)arg;
    char ch;
    for (size_t i = 0; i < p->iters; i++) {
        if (read(p->rfd, &ch, 1) != 1) break;
        if (write(p->wfd, &ch, 1) != 1) break;
    }
    return NULL;
}

static void emit_syscalls(void) {
    const size_t N_FAST = 100000;
    const size_t N_MMAP = 20000;
    const size_t N_PIPE = 20000;
    const size_t WARM = 2000;
    uint64_t *samples = malloc(N_FAST * sizeof(uint64_t));
    if (!samples) exit(1);

    printf("  \"syscalls\": {\n");

    /* 1. raw syscall(SYS_getpid) */
    for (size_t i = 0; i < WARM; i++) (void)syscall(SYS_getpid);
    for (size_t i = 0; i < N_FAST; i++) {
        uint64_t t0 = now_ns();
        (void)syscall(SYS_getpid);
        uint64_t t1 = now_ns();
        samples[i] = t1 - t0;
    }
    print_stats("getpid_raw_syscall", samples, N_FAST, "ns");
    printf(",\n");

    /* 2. glibc clock_gettime (vDSO) */
    struct timespec ts;
    for (size_t i = 0; i < WARM; i++) clock_gettime(CLOCK_MONOTONIC, &ts);
    for (size_t i = 0; i < N_FAST; i++) {
        uint64_t t0 = now_ns();
        clock_gettime(CLOCK_MONOTONIC, &ts);
        uint64_t t1 = now_ns();
        samples[i] = t1 - t0;
    }
    print_stats("clock_gettime_vdso", samples, N_FAST, "ns");
    printf(",\n");

    /* 3. raw syscall(SYS_clock_gettime) */
    for (size_t i = 0; i < WARM; i++) syscall(SYS_clock_gettime, CLOCK_MONOTONIC, &ts);
    for (size_t i = 0; i < N_FAST; i++) {
        uint64_t t0 = now_ns();
        syscall(SYS_clock_gettime, CLOCK_MONOTONIC, &ts);
        uint64_t t1 = now_ns();
        samples[i] = t1 - t0;
    }
    print_stats("clock_gettime_raw_syscall", samples, N_FAST, "ns");
    printf(",\n");

    /* 4. mmap + 1st-page touch + munmap (4 KiB) */
    for (size_t i = 0; i < 500; i++) {
        char *m = mmap(NULL, 4096, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
        if (m != MAP_FAILED) { m[0] = (char)i; munmap(m, 4096); }
    }
    for (size_t i = 0; i < N_MMAP; i++) {
        uint64_t t0 = now_ns();
        char *m = mmap(NULL, 4096, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
        if (m == MAP_FAILED) exit(2);
        m[0] = (char)i;
        munmap(m, 4096);
        uint64_t t1 = now_ns();
        samples[i] = t1 - t0;
    }
    print_stats("mmap_touch_munmap_4k", samples, N_MMAP, "ns");
    printf(",\n");

    /* 5. pipe ping-pong RTT */
    int p1[2], p2[2];
    if (pipe(p1) != 0 || pipe(p2) != 0) exit(3);
    struct pipe_arg parg = { .rfd = p1[0], .wfd = p2[1], .iters = N_PIPE + 500 };
    pthread_t th;
    pthread_create(&th, NULL, pipe_echo_thread, &parg);
    char ch = 'a';
    for (size_t i = 0; i < 500; i++) {
        if (write(p1[1], &ch, 1) != 1 || read(p2[0], &ch, 1) != 1) exit(4);
    }
    for (size_t i = 0; i < N_PIPE; i++) {
        uint64_t t0 = now_ns();
        if (write(p1[1], &ch, 1) != 1 || read(p2[0], &ch, 1) != 1) exit(5);
        uint64_t t1 = now_ns();
        samples[i] = t1 - t0;
    }
    pthread_join(th, NULL);
    close(p1[0]); close(p1[1]); close(p2[0]); close(p2[1]);
    print_stats("pipe_ping_pong_rtt", samples, N_PIPE, "ns");
    printf("\n  },\n");
    free(samples);
}

/* Pointer-chase cache latency ladder */
static void emit_cache_ladder(void) {
    const size_t sizes_kib[] = { 16, 32, 48, 64, 128, 256, 512, 1024, 2048, 4096, 8192, 16384, 32768, 65536 };
    const size_t n_sizes = sizeof(sizes_kib) / sizeof(sizes_kib[0]);
    const size_t stride = 64; /* 64-byte cache line */
    const uint64_t steps = 20000000ULL;

    printf("  \"cache_pointer_chase\": [\n");
    for (size_t s = 0; s < n_sizes; s++) {
        size_t bytes = sizes_kib[s] * 1024ULL;
        size_t n_lines = bytes / stride;
        size_t *next = aligned_alloc(64, bytes);
        if (!next) exit(6);
        /* Build deterministic single-cycle permutation over cache lines (Fisher-Yates) */
        size_t *perm = malloc(n_lines * sizeof(size_t));
        if (!perm) exit(7);
        for (size_t i = 0; i < n_lines; i++) perm[i] = i;
        uint64_t rng = 0x9e3779b97f4a7c15ULL ^ bytes;
        for (size_t i = n_lines - 1; i > 0; i--) {
            rng ^= rng >> 12; rng ^= rng << 25; rng ^= rng >> 27;
            uint64_t r = rng * 2685821657736338717ULL;
            size_t j = (size_t)(r % (i + 1));
            size_t tmp = perm[i]; perm[i] = perm[j]; perm[j] = tmp;
        }
        size_t ptr_stride = stride / sizeof(size_t);
        for (size_t i = 0; i < n_lines; i++) {
            next[perm[i] * ptr_stride] = perm[(i + 1) % n_lines] * ptr_stride;
        }
        free(perm);

        /* Adjust steps so large DRAM sets don't take too long */
        uint64_t iters = (sizes_kib[s] >= 16384) ? (steps / 4) : steps;
        size_t idx = 0;
        for (uint64_t i = 0; i < 100000; i++) idx = next[idx];
        uint64_t t0 = now_ns();
        for (uint64_t i = 0; i < iters; i++) idx = next[idx];
        uint64_t t1 = now_ns();
        volatile size_t sink = idx;
        (void)sink;
        double ns_per_access = (double)(t1 - t0) / (double)iters;
        printf("    {\"size_kib\": %zu, \"iters\": %llu, \"ns_per_access\": %.2f}%s\n",
               sizes_kib[s], (unsigned long long)iters, ns_per_access,
               (s + 1 < n_sizes) ? "," : "");
        free(next);
    }
    printf("  ],\n");
}

struct cpu_arg {
    int cpu;
    uint64_t iters;
    double result;
    double elapsed_s;
};

static void *cpu_worker(void *arg) {
    struct cpu_arg *a = (struct cpu_arg *)arg;
    cpu_set_t set;
    CPU_ZERO(&set);
    CPU_SET(a->cpu, &set);
    pthread_setaffinity_np(pthread_self(), sizeof(set), &set);

    uint64_t t0 = now_ns();
    double x0 = 1.000001, x1 = 1.000002, x2 = 1.000003, x3 = 1.000004;
    for (uint64_t i = 0; i < a->iters; i++) {
        x0 = x0 * 1.0000001 + 0.0000003;
        x1 = x1 * 1.0000002 + 0.0000005;
        x2 = x2 * 1.0000003 + 0.0000007;
        x3 = x3 * 1.0000004 + 0.0000009;
    }
    uint64_t t1 = now_ns();
    a->result = x0 + x1 + x2 + x3;
    a->elapsed_s = (double)(t1 - t0) / 1e9;
    return NULL;
}

static void emit_cpu_scaling(void) {
    const int configs[] = { 1, 2, 4 };
    const uint64_t iters = 150000000ULL;
    printf("  \"cpu_fp_scaling\": [\n");
    for (size_t c = 0; c < 3; c++) {
        int nthr = configs[c];
        pthread_t th[4];
        struct cpu_arg args[4];
        uint64_t t0 = now_ns();
        for (int i = 0; i < nthr; i++) {
            args[i].cpu = i;
            args[i].iters = iters;
            args[i].result = 0.0;
            args[i].elapsed_s = 0.0;
            pthread_create(&th[i], NULL, cpu_worker, &args[i]);
        }
        double sink = 0.0;
        for (int i = 0; i < nthr; i++) {
            pthread_join(th[i], NULL);
            sink += args[i].result;
        }
        uint64_t t1 = now_ns();
        double wall_s = (double)(t1 - t0) / 1e9;
        double total_ops = (double)nthr * (double)iters * 8.0; /* 4 mul + 4 add per iter */
        double gflops = (total_ops / wall_s) / 1e9;
        printf("    {\"threads\": %d, \"wall_s\": %.4f, \"agg_gflops\": %.2f, \"per_thread_gflops\": %.2f, \"sink\": %.4f}%s\n",
               nthr, wall_s, gflops, gflops / (double)nthr, sink, (c + 1 < 3) ? "," : "");
    }
    printf("  ],\n");
}

struct bw_arg {
    int cpu;
    double *src;
    double *dst;
    size_t count;
    int reps;
    double elapsed_s;
};

static void *bw_copy_worker(void *arg) {
    struct bw_arg *a = (struct bw_arg *)arg;
    cpu_set_t set;
    CPU_ZERO(&set);
    CPU_SET(a->cpu, &set);
    pthread_setaffinity_np(pthread_self(), sizeof(set), &set);
    double *dst = a->dst;
    double *src = a->src;
    size_t n = a->count;
    /* Warm-up touch */
    for (size_t i = 0; i < n; i++) dst[i] = src[i];
    uint64_t t0 = now_ns();
    for (int r = 0; r < a->reps; r++) {
        memcpy(dst, src, n * sizeof(double));
    }
    uint64_t t1 = now_ns();
    a->elapsed_s = (double)(t1 - t0) / 1e9;
    return NULL;
}

static void emit_mem_bandwidth(void) {
    const int configs[] = { 1, 2, 4 };
    const size_t total_bytes = 256ULL * 1024ULL * 1024ULL; /* 256 MiB per array -> 512 MiB pair */
    const size_t total_elems = total_bytes / sizeof(double);
    const int reps = 8;

    double *src = aligned_alloc(64, total_bytes);
    double *dst = aligned_alloc(64, total_bytes);
    if (!src || !dst) exit(8);
    memset(src, 0x33, total_bytes);
    memset(dst, 0x00, total_bytes);

    printf("  \"memory_copy_bandwidth\": [\n");
    for (size_t c = 0; c < 3; c++) {
        int nthr = configs[c];
        size_t slice = total_elems / (size_t)nthr;
        pthread_t th[4];
        struct bw_arg args[4];
        uint64_t t0 = now_ns();
        for (int i = 0; i < nthr; i++) {
            args[i].cpu = i;
            args[i].src = src + (size_t)i * slice;
            args[i].dst = dst + (size_t)i * slice;
            args[i].count = slice;
            args[i].reps = reps;
            args[i].elapsed_s = 0.0;
            pthread_create(&th[i], NULL, bw_copy_worker, &args[i]);
        }
        for (int i = 0; i < nthr; i++) pthread_join(th[i], NULL);
        uint64_t t1 = now_ns();
        double wall_s = (double)(t1 - t0) / 1e9;
        /* STREAM copy counts read + write = 2 * array bytes */
        double bytes_rw = 2.0 * (double)(slice * (size_t)nthr * sizeof(double)) * (double)reps;
        double gib_s = (bytes_rw / (double)(1024ULL * 1024ULL * 1024ULL)) / wall_s;
        printf("    {\"threads\": %d, \"array_mib\": 256, \"reps\": %d, \"wall_s\": %.4f, \"copy_rw_gib_s\": %.2f}%s\n",
               nthr, reps, wall_s, gib_s, (c + 1 < 3) ? "," : "");
    }
    printf("  ]\n");
    free(src);
    free(dst);
}

int main(void) {
    printf("{\n");
    emit_cpuid();
    emit_syscalls();
    emit_cache_ladder();
    emit_cpu_scaling();
    emit_mem_bandwidth();
    printf("}\n");
    return 0;
}
