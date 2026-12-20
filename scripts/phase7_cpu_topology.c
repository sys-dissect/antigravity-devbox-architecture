#define _GNU_SOURCE
#include <errno.h>
#include <pthread.h>
#include <sched.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/eventfd.h>
#include <sys/mman.h>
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
    if (pthread_setaffinity_np(pthread_self(), sizeof(set), &set) != 0) {
        perror("pthread_setaffinity_np");
        exit(10);
    }
}

static int cmp_u64(const void *a, const void *b) {
    uint64_t x = *(const uint64_t *)a;
    uint64_t y = *(const uint64_t *)b;
    return (x > y) - (x < y);
}

static void print_stats_ns(uint64_t *samples, size_t n) {
    qsort(samples, n, sizeof(uint64_t), cmp_u64);
    double sum = 0.0;
    for (size_t i = 0; i < n; i++) sum += (double)samples[i];
    size_t i50 = n / 2;
    size_t i95 = (size_t)(n * 0.95);
    size_t i99 = (size_t)(n * 0.99);
    if (i95 >= n) i95 = n - 1;
    if (i99 >= n) i99 = n - 1;
    printf("{\"n\": %zu, \"min\": %llu, \"p50\": %llu, \"p95\": %llu, \"p99\": %llu, \"max\": %llu, \"mean\": %.2f}",
           n,
           (unsigned long long)samples[0],
           (unsigned long long)samples[i50],
           (unsigned long long)samples[i95],
           (unsigned long long)samples[i99],
           (unsigned long long)samples[n - 1],
           sum / (double)n);
}

/* ---------------- 1. Cross-vCPU cache-line ping-pong ---------------- */
struct bounce_shared {
    _Alignas(64) atomic_int turn;
    _Alignas(64) uint64_t iters;
    int cpu_a;
    int cpu_b;
    _Alignas(64) double rtt_ns;
};

static void *bounce_peer(void *arg) {
    struct bounce_shared *s = (struct bounce_shared *)arg;
    pin_cpu(s->cpu_b);
    uint64_t n = s->iters;
    for (uint64_t i = 0; i < n; i++) {
        while (atomic_load_explicit(&s->turn, memory_order_acquire) != 1) {
            __asm__ volatile("pause");
        }
        atomic_store_explicit(&s->turn, 0, memory_order_release);
    }
    return NULL;
}

static double run_bounce_pair(int cpu_a, int cpu_b, uint64_t iters) {
    struct bounce_shared s;
    atomic_init(&s.turn, 0);
    s.iters = iters;
    s.cpu_a = cpu_a;
    s.cpu_b = cpu_b;
    s.rtt_ns = 0.0;

    pthread_t th;
    pthread_create(&th, NULL, bounce_peer, &s);
    pin_cpu(cpu_a);

    /* Warm-up */
    for (uint64_t i = 0; i < 10000; i++) {
        /* Peer runs exactly `iters`, so do warm-up separately? Skip separate count and measure inside. */
        break;
    }
    (void)0;

    uint64_t t0 = now_ns();
    for (uint64_t i = 0; i < iters; i++) {
        atomic_store_explicit(&s.turn, 1, memory_order_release);
        while (atomic_load_explicit(&s.turn, memory_order_acquire) != 0) {
            __asm__ volatile("pause");
        }
    }
    uint64_t t1 = now_ns();
    pthread_join(th, NULL);
    return (double)(t1 - t0) / (double)iters;
}

static void emit_bounce_matrix(void) {
    const int pairs[6][2] = {{0,1},{0,2},{0,3},{1,2},{1,3},{2,3}};
    const uint64_t iters = 200000;
    printf("  \"cache_line_bounce_rtt_ns\": [\n");
    for (int i = 0; i < 6; i++) {
        int a = pairs[i][0], b = pairs[i][1];
        /* 1 unmeasured warm-up run + 3 measured runs */
        (void)run_bounce_pair(a, b, 20000);
        double r1 = run_bounce_pair(a, b, iters);
        double r2 = run_bounce_pair(a, b, iters);
        double r3 = run_bounce_pair(a, b, iters);
        double avg = (r1 + r2 + r3) / 3.0;
        printf("    {\"pair\": [%d, %d], \"runs_ns\": [%.2f, %.2f, %.2f], \"mean_ns\": %.2f}%s\n",
               a, b, r1, r2, r3, avg, (i < 5) ? "," : "");
    }
    printf("  ],\n");
}

/* ---------------- 2. L1d/ALU contention test ---------------- */
struct contend_arg {
    int cpu;
    int mode; /* 0 = ALU, 1 = L1d 16KiB load/store */
    uint64_t iters;
    pthread_barrier_t *bar;
    double elapsed_s;
    uint64_t sink;
};

static void *contend_worker(void *arg) {
    struct contend_arg *a = (struct contend_arg *)arg;
    pin_cpu(a->cpu);
    uint64_t *buf = NULL;
    if (a->mode == 1) {
        buf = aligned_alloc(64, 16384);
        if (!buf) exit(11);
        for (size_t i = 0; i < 16384 / sizeof(uint64_t); i++) buf[i] = i;
    }
    pthread_barrier_wait(a->bar);
    uint64_t t0 = now_ns();
    uint64_t acc = 1;
    if (a->mode == 0) {
        uint64_t x0 = 1, x1 = 3, x2 = 5, x3 = 7;
        for (uint64_t i = 0; i < a->iters; i++) {
            x0 = x0 * 6364136223846793005ULL + 1442695040888963407ULL;
            x1 = x1 * 2862933555777941757ULL + 3037000493ULL;
            x2 = x2 ^ (x0 >> 17);
            x3 = x3 + (x1 ^ x2);
        }
        acc = x0 ^ x1 ^ x2 ^ x3;
    } else {
        const size_t mask = (16384 / sizeof(uint64_t)) - 1;
        for (uint64_t i = 0; i < a->iters; i++) {
            size_t idx = (i * 8) & mask;
            buf[idx] += acc;
            acc ^= buf[(idx + 64) & mask];
        }
        free(buf);
    }
    uint64_t t1 = now_ns();
    a->elapsed_s = (double)(t1 - t0) / 1e9;
    a->sink = acc;
    return NULL;
}

static void run_contend_pair(int cpu_a, int cpu_b, int mode, uint64_t iters, double *out_a, double *out_b) {
    pthread_barrier_t bar;
    pthread_barrier_init(&bar, NULL, cpu_b >= 0 ? 2 : 1);
    pthread_t th[2];
    struct contend_arg args[2];
    args[0] = (struct contend_arg){ .cpu = cpu_a, .mode = mode, .iters = iters, .bar = &bar };
    pthread_create(&th[0], NULL, contend_worker, &args[0]);
    if (cpu_b >= 0) {
        args[1] = (struct contend_arg){ .cpu = cpu_b, .mode = mode, .iters = iters, .bar = &bar };
        pthread_create(&th[1], NULL, contend_worker, &args[1]);
        pthread_join(th[1], NULL);
        *out_b = args[1].elapsed_s;
    } else {
        *out_b = 0.0;
    }
    pthread_join(th[0], NULL);
    *out_a = args[0].elapsed_s;
    pthread_barrier_destroy(&bar);
}

static void emit_contention(void) {
    const int tests[5][2] = {{0,-1},{0,1},{0,2},{0,3},{2,3}};
    const char *labels[5] = {"solo_0", "pair_0_1", "pair_0_2", "pair_0_3", "pair_2_3"};
    const uint64_t alu_iters = 150000000ULL;
    const uint64_t l1_iters = 100000000ULL;
    printf("  \"core_contention\": {\n");
    printf("    \"alu_pair_s\": {\n");
    for (int i = 0; i < 5; i++) {
        double a, b;
        run_contend_pair(tests[i][0], tests[i][1], 0, alu_iters, &a, &b);
        printf("      \"%s\": {\"a_s\": %.4f, \"b_s\": %.4f}%s\n", labels[i], a, b, (i < 4) ? "," : "");
    }
    printf("    },\n");
    printf("    \"l1d_pair_s\": {\n");
    for (int i = 0; i < 5; i++) {
        double a, b;
        run_contend_pair(tests[i][0], tests[i][1], 1, l1_iters, &a, &b);
        printf("      \"%s\": {\"a_s\": %.4f, \"b_s\": %.4f}%s\n", labels[i], a, b, (i < 4) ? "," : "");
    }
    printf("    }\n");
    printf("  },\n");
}

/* ---------------- 3. Pointer-chase: 4K vs MADV_HUGEPAGE ---------------- */
static double chase_with_advice(size_t bytes, int use_thp, uint64_t iters) {
    pin_cpu(0);
    const size_t stride = 64;
    size_t n_lines = bytes / stride;
    void *raw = NULL;
    if (posix_memalign(&raw, 2 * 1024 * 1024, bytes) != 0) exit(12);
    if (use_thp) {
        (void)madvise(raw, bytes, MADV_HUGEPAGE);
    } else {
        (void)madvise(raw, bytes, MADV_NOHUGEPAGE);
    }
    size_t *next = (size_t *)raw;
    /* Touch all pages first */
    memset(next, 0, bytes);

    size_t *perm = malloc(n_lines * sizeof(size_t));
    if (!perm) exit(13);
    for (size_t i = 0; i < n_lines; i++) perm[i] = i;
    uint64_t rng = 0x9e3779b97f4a7c15ULL ^ bytes;
    for (size_t i = n_lines - 1; i > 0; i--) {
        rng ^= rng >> 12; rng ^= rng << 25; rng ^= rng >> 27;
        uint64_t r = rng * 2685821657736338717ULL;
        size_t j = (size_t)(r % (i + 1));
        size_t tmp = perm[i]; perm[i] = perm[j]; perm[j] = tmp;
    }
    size_t ps = stride / sizeof(size_t);
    for (size_t i = 0; i < n_lines; i++) {
        next[perm[i] * ps] = perm[(i + 1) % n_lines] * ps;
    }
    free(perm);

    size_t idx = 0;
    for (uint64_t i = 0; i < 100000; i++) idx = next[idx];
    uint64_t t0 = now_ns();
    for (uint64_t i = 0; i < iters; i++) idx = next[idx];
    uint64_t t1 = now_ns();
    volatile size_t sink = idx;
    (void)sink;
    free(raw);
    return (double)(t1 - t0) / (double)iters;
}

static void emit_thp_ladder(void) {
    const size_t mibs[] = {2, 4, 6, 8, 12, 16, 24, 32, 48, 64};
    const size_t n = sizeof(mibs) / sizeof(mibs[0]);
    printf("  \"cache_l3_vs_tlb\": [\n");
    for (size_t i = 0; i < n; i++) {
        size_t bytes = mibs[i] * 1024ULL * 1024ULL;
        uint64_t iters = (mibs[i] >= 16) ? 4000000ULL : 8000000ULL;
        double ns_4k = chase_with_advice(bytes, 0, iters);
        double ns_thp = chase_with_advice(bytes, 1, iters);
        printf("    {\"size_mib\": %zu, \"iters\": %llu, \"ns_nohugepage\": %.2f, \"ns_madv_hugepage\": %.2f}%s\n",
               mibs[i], (unsigned long long)iters, ns_4k, ns_thp, (i + 1 < n) ? "," : "");
    }
    printf("  ],\n");
}

/* ---------------- 4. Warmed-up per-vCPU & multi-trial FP scaling ---------------- */
struct fp_arg {
    int cpu;
    uint64_t iters;
    pthread_barrier_t *bar;
    double elapsed_s;
    double sink;
};

static void *fp_worker(void *arg) {
    struct fp_arg *a = (struct fp_arg *)arg;
    pin_cpu(a->cpu);
    double x0 = 1.000001, x1 = 1.000002, x2 = 1.000003, x3 = 1.000004;
    for (uint64_t i = 0; i < 20000000ULL; i++) {
        x0 = x0 * 1.0000001 + 0.0000003;
    }
    pthread_barrier_wait(a->bar);
    uint64_t t0 = now_ns();
    for (uint64_t i = 0; i < a->iters; i++) {
        x0 = x0 * 1.0000001 + 0.0000003;
        x1 = x1 * 1.0000002 + 0.0000005;
        x2 = x2 * 1.0000003 + 0.0000007;
        x3 = x3 * 1.0000004 + 0.0000009;
    }
    uint64_t t1 = now_ns();
    a->elapsed_s = (double)(t1 - t0) / 1e9;
    a->sink = x0 + x1 + x2 + x3;
    return NULL;
}

static double fp_run_cpus(const int *cpus, int nthr, uint64_t iters) {
    pthread_barrier_t bar;
    pthread_barrier_init(&bar, NULL, (unsigned)nthr);
    pthread_t th[4];
    struct fp_arg args[4];
    for (int i = 0; i < nthr; i++) {
        args[i] = (struct fp_arg){ .cpu = cpus[i], .iters = iters, .bar = &bar };
        pthread_create(&th[i], NULL, fp_worker, &args[i]);
    }
    double max_s = 0.0;
    for (int i = 0; i < nthr; i++) {
        pthread_join(th[i], NULL);
        if (args[i].elapsed_s > max_s) max_s = args[i].elapsed_s;
    }
    pthread_barrier_destroy(&bar);
    return ((double)nthr * (double)iters * 8.0 / max_s) / 1e9;
}

static void emit_fp_trials(void) {
    const uint64_t iters = 150000000ULL;
    printf("  \"fp_per_cpu_gflops\": {\n");
    for (int c = 0; c < 4; c++) {
        int cpu[1] = {c};
        double t1 = fp_run_cpus(cpu, 1, iters);
        double t2 = fp_run_cpus(cpu, 1, iters);
        double t3 = fp_run_cpus(cpu, 1, iters);
        printf("    \"cpu%d\": [%.2f, %.2f, %.2f]%s\n", c, t1, t2, t3, (c < 3) ? "," : "");
    }
    printf("  },\n");

    const int sets[4][4] = {{0},{0,1},{0,2},{0,1,2,3}};
    const int counts[4] = {1,2,2,4};
    const char *names[4] = {"1t_cpu0", "2t_cpu0_1", "2t_cpu0_2", "4t_all"};
    printf("  \"fp_scaling_warmed_gflops\": {\n");
    for (int i = 0; i < 4; i++) {
        double t1 = fp_run_cpus(sets[i], counts[i], iters);
        double t2 = fp_run_cpus(sets[i], counts[i], iters);
        double t3 = fp_run_cpus(sets[i], counts[i], iters);
        printf("    \"%s\": [%.2f, %.2f, %.2f]%s\n", names[i], t1, t2, t3, (i < 3) ? "," : "");
    }
    printf("  },\n");
}

/* ---------------- 5. Pinned pipe & eventfd RTT ---------------- */
struct ipc_arg {
    int cpu;
    int rfd;
    int wfd;
    size_t iters;
    int is_eventfd;
};

static void *ipc_echo(void *arg) {
    struct ipc_arg *a = (struct ipc_arg *)arg;
    pin_cpu(a->cpu);
    for (size_t i = 0; i < a->iters; i++) {
        if (a->is_eventfd) {
            uint64_t v = 0;
            if (read(a->rfd, &v, 8) != 8) break;
            if (write(a->wfd, &v, 8) != 8) break;
        } else {
            char ch;
            if (read(a->rfd, &ch, 1) != 1) break;
            if (write(a->wfd, &ch, 1) != 1) break;
        }
    }
    return NULL;
}

static void bench_ipc_pair(const char *label, int cpu_a, int cpu_b, int is_eventfd, int trailing_comma) {
    const size_t N = 10000;
    const size_t WARM = 500;
    int r1, w1, r2, w2;
    if (is_eventfd) {
        int e1 = eventfd(0, 0), e2 = eventfd(0, 0);
        if (e1 < 0 || e2 < 0) exit(14);
        r1 = e1; w1 = e1; r2 = e2; w2 = e2;
    } else {
        int p1[2], p2[2];
        if (pipe(p1) != 0 || pipe(p2) != 0) exit(15);
        r1 = p1[0]; w1 = p1[1]; r2 = p2[0]; w2 = p2[1];
    }
    struct ipc_arg arg = { .cpu = cpu_b, .rfd = r1, .wfd = w2, .iters = N + WARM, .is_eventfd = is_eventfd };
    pthread_t th;
    pthread_create(&th, NULL, ipc_echo, &arg);
    pin_cpu(cpu_a);

    uint64_t *samples = malloc(N * sizeof(uint64_t));
    if (!samples) exit(16);
    uint64_t v = 1;
    char ch = 'x';
    for (size_t i = 0; i < WARM; i++) {
        if (is_eventfd) {
            if (write(w1, &v, 8) != 8 || read(r2, &v, 8) != 8) exit(17);
        } else {
            if (write(w1, &ch, 1) != 1 || read(r2, &ch, 1) != 1) exit(17);
        }
    }
    for (size_t i = 0; i < N; i++) {
        uint64_t t0 = now_ns();
        if (is_eventfd) {
            if (write(w1, &v, 8) != 8 || read(r2, &v, 8) != 8) exit(18);
        } else {
            if (write(w1, &ch, 1) != 1 || read(r2, &ch, 1) != 1) exit(18);
        }
        uint64_t t1 = now_ns();
        samples[i] = t1 - t0;
    }
    pthread_join(th, NULL);
    if (is_eventfd) { close(r1); close(r2); }
    else { close(r1); close(w1); close(r2); close(w2); }

    printf("    \"%s\": ", label);
    print_stats_ns(samples, N);
    printf("%s\n", trailing_comma ? "," : "");
    free(samples);
}

static void emit_ipc_pinned(void) {
    printf("  \"ipc_pinned_rtt_ns\": {\n");
    bench_ipc_pair("pipe_0_0", 0, 0, 0, 1);
    bench_ipc_pair("pipe_0_1", 0, 1, 0, 1);
    bench_ipc_pair("pipe_0_2", 0, 2, 0, 1);
    bench_ipc_pair("eventfd_0_0", 0, 0, 1, 1);
    bench_ipc_pair("eventfd_0_1", 0, 1, 1, 1);
    bench_ipc_pair("eventfd_0_2", 0, 2, 1, 0);
    printf("  }\n");
}

int main(void) {
    printf("{\n");
    emit_bounce_matrix();
    emit_contention();
    emit_thp_ladder();
    emit_fp_trials();
    emit_ipc_pinned();
    printf("}\n");
    return 0;
}
