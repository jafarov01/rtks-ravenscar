/*
 * irq_source: stands in for the external device of the Ravenscar Guide
 * example. Sends SIGUSR1 to a process every PERIOD_MS milliseconds, at
 * absolute release times (clock_nanosleep, TIMER_ABSTIME) so the period
 * does not drift. Runs at SCHED_FIFO 90 when allowed, above every task of
 * the application, so the emission instants are as regular as the
 * platform allows.
 *
 * usage: irq_source PID [PERIOD_MS=5000] [OFFSET_MS=100] [COUNT=0 (forever)]
 *
 * At the end (or on SIGTERM/SIGINT) it prints the send instants, in ms
 * from its own start, on stderr. Nothing is printed while running.
 *
 * 2026-11-08, M. Jafarov.
 */
#define _GNU_SOURCE
#include <errno.h>
#include <sched.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#define MAX_LOG 4096

static volatile sig_atomic_t stop = 0;
static void on_stop(int s) { (void)s; stop = 1; }

static void add_ms(struct timespec *t, long ms) {
    t->tv_sec += ms / 1000;
    t->tv_nsec += (ms % 1000) * 1000000L;
    if (t->tv_nsec >= 1000000000L) { t->tv_sec++; t->tv_nsec -= 1000000000L; }
}
static double diff_ms(const struct timespec *a, const struct timespec *b) {
    return (a->tv_sec - b->tv_sec) * 1e3 + (a->tv_nsec - b->tv_nsec) / 1e6;
}

int main(int argc, char **argv) {
    if (argc < 2) {
        fprintf(stderr, "usage: %s PID [PERIOD_MS] [OFFSET_MS] [COUNT]\n", argv[0]);
        return 2;
    }
    pid_t pid = (pid_t)atoi(argv[1]);
    long period = argc > 2 ? atol(argv[2]) : 5000;
    long offset = argc > 3 ? atol(argv[3]) : 100;
    long count  = argc > 4 ? atol(argv[4]) : 0;

    struct sched_param sp = { .sched_priority = 90 };
    if (sched_setscheduler(0, SCHED_FIFO, &sp) != 0)
        fprintf(stderr, "irq_source: no SCHED_FIFO (%s), running at normal priority\n",
                strerror(errno));

    signal(SIGTERM, on_stop);
    signal(SIGINT, on_stop);

    static double sent_at[MAX_LOG];
    static double late_by[MAX_LOG];
    static long long abs_ns[MAX_LOG];   /* CLOCK_MONOTONIC, for trace analysis */
    long n = 0;
    struct timespec start, next, now;
    clock_gettime(CLOCK_MONOTONIC, &start);
    next = start;
    add_ms(&next, offset);

    while (!stop && (count == 0 || n < count)) {
        int r = clock_nanosleep(CLOCK_MONOTONIC, TIMER_ABSTIME, &next, NULL);
        if (r == EINTR) continue;
        if (stop) break;
        clock_gettime(CLOCK_MONOTONIC, &now);
        if (kill(pid, SIGUSR1) != 0) {
            fprintf(stderr, "irq_source: kill(%d): %s\n", (int)pid, strerror(errno));
            break;
        }
        if (n < MAX_LOG) {
            sent_at[n] = diff_ms(&now, &start);
            late_by[n] = diff_ms(&now, &next);
            abs_ns[n] = (long long)now.tv_sec * 1000000000LL + now.tv_nsec;
        }
        n++;
        add_ms(&next, period);
    }

    fprintf(stderr, "irq_source: %ld interrupts sent, period %ld ms, offset %ld ms\n",
            n, period, offset);
    for (long i = 0; i < n && i < MAX_LOG; i++)
        fprintf(stderr, "irq %ld at %.3f ms (%.3f ms after its release)\n",
                i + 1, sent_at[i], late_by[i]);
    /* machine-readable: absolute CLOCK_MONOTONIC instant read just before kill() */
    for (long i = 0; i < n && i < MAX_LOG; i++)
        fprintf(stderr, "IRQ,%ld,%lld\n", i + 1, abs_ns[i]);
    return 0;
}
