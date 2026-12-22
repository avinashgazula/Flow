#include "FlowCrash.h"

#if defined(__APPLE__) && (defined(__arm64__) || defined(__x86_64__))
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <string.h>
#include <sys/ucontext.h>
#include <unistd.h>

// Everything a handler touches is made beforehand: in a crashing app there may be no heap, and any lock may be held.
#define MAX_FRAMES 128
static const int fatal[] = {SIGABRT, SIGSEGV, SIGBUS, SIGILL, SIGTRAP, SIGFPE};
#define FATAL_COUNT ((int)(sizeof(fatal) / sizeof(fatal[0])))
static struct sigaction previous[FATAL_COUNT];
static int crash_fd = -1;
static atomic_flag crashed = ATOMIC_FLAG_INIT;

/// The return addresses from a signal's register state: the frame pointers form a list up the stack.
static int walk(const ucontext_t *context, uintptr_t *out, int max) {
    if (!context || !context->uc_mcontext || max < 2) return 0;
#if defined(__arm64__)
    uintptr_t pc = (uintptr_t)__darwin_arm_thread_state64_get_pc(context->uc_mcontext->__ss);
    uintptr_t link = (uintptr_t)__darwin_arm_thread_state64_get_lr(context->uc_mcontext->__ss);
    uintptr_t frame = (uintptr_t)__darwin_arm_thread_state64_get_fp(context->uc_mcontext->__ss);
#else
    uintptr_t pc = context->uc_mcontext->__ss.__rip, link = 0, frame = context->uc_mcontext->__ss.__rbp;
#endif
    // Pointers can carry a signature in their top bits.
    const uintptr_t mask = 0x00007fffffffffffULL;
    int count = 0;
    out[count++] = pc & mask;
    if ((link & mask) && (link & mask) != out[0]) out[count++] = link & mask;
    int registers = count;
    // Only within this thread's own stack, always upwards, so a damaged list ends the walk instead of faulting.
    uintptr_t top = (uintptr_t)pthread_get_stackaddr_np(pthread_self());
    uintptr_t low = top - pthread_get_stacksize_np(pthread_self());
    while (count < max && frame >= low && frame + 2 * sizeof(uintptr_t) <= top && (frame & 7) == 0) {
        uintptr_t next = ((uintptr_t *)frame)[0], back = ((uintptr_t *)frame)[1] & mask;
        if (!back) break;
        // The registers repeat the first return address when the function has a frame of its own.
        if (!(count == registers && back == out[count - 1])) out[count++] = back;
        if (next <= frame) break;
        frame = next;
    }
    return count;
}

static void put_hex(uintptr_t value, char end) {
    char text[2 + sizeof(uintptr_t) * 2];
    int at = (int)sizeof(text);
    text[--at] = end;
    do { text[--at] = "0123456789abcdef"[value & 15]; value >>= 4; } while (value && at > 0);
    (void)!write(crash_fd, text + at, sizeof(text) - (size_t)at);
}

static void on_crash(int number, siginfo_t *info, void *context) {
    if (!atomic_flag_test_and_set(&crashed) && crash_fd >= 0) {
        put_hex((uintptr_t)number, ' ');
        put_hex((uintptr_t)(info ? info->si_code : 0), ' ');
        put_hex((uintptr_t)(info ? info->si_addr : 0), '\n');
        static uintptr_t frames[MAX_FRAMES];
        int count = walk(context, frames, MAX_FRAMES);
        for (int i = 0; i < count; i++) put_hex(frames[i], '\n');
        fsync(crash_fd);
    }
    // Then exactly what would have happened: the handler that was here before, or the system's own crash report.
    for (int i = 0; i < FATAL_COUNT; i++) sigaction(fatal[i], &previous[i], NULL);
    // A fault happens again as this returns to it; abort() and raise() don't, so they are sent on.
    if (!info || info->si_code <= 0 || number == SIGABRT) raise(number);
}

int flow_crash_install(const char *path) {
    if (crash_fd >= 0) return 0;
    crash_fd = open(path, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0600);
    if (crash_fd < 0) return errno;
    struct sigaction action;
    memset(&action, 0, sizeof(action));
    action.sa_sigaction = on_crash;
    action.sa_flags = SA_SIGINFO;
    sigemptyset(&action.sa_mask);
    for (int i = 0; i < FATAL_COUNT; i++) sigaction(fatal[i], &action, &previous[i]);
    return 0;
}

// MARK: Looking at a hung thread

static pthread_t watched;
static atomic_bool watching = false;
static uintptr_t sample[MAX_FRAMES];
static atomic_int sampled = -1;

static void on_sample(int number, siginfo_t *info, void *context) {
    (void)number; (void)info;
    int before = errno;
    if (atomic_load(&sampled) == -2) atomic_store(&sampled, walk(context, sample, MAX_FRAMES));
    errno = before;
}

void flow_watch_this_thread(void) {
    struct sigaction action;
    memset(&action, 0, sizeof(action));
    action.sa_sigaction = on_sample;
    action.sa_flags = SA_SIGINFO | SA_RESTART;
    sigemptyset(&action.sa_mask);
    sigaction(SIGUSR2, &action, NULL);
    // A thread starts with its maker's blocked signals, and the system's worker threads block nearly all of them.
    sigset_t ours;
    sigemptyset(&ours);
    sigaddset(&ours, SIGUSR2);
    pthread_sigmask(SIG_UNBLOCK, &ours, NULL);
    watched = pthread_self();
    atomic_store(&watching, true);
}

int flow_sample_watched_thread(uintptr_t *out, int max) {
    if (!atomic_load(&watching) || pthread_equal(pthread_self(), watched)) return 0;
    atomic_store(&sampled, -2);
    if (pthread_kill(watched, SIGUSR2) != 0) return 0;
    for (int i = 0; i < 100; i++) {
        int count = atomic_load(&sampled);
        if (count >= 0) {
            if (count > max) count = max;
            memcpy(out, sample, (size_t)count * sizeof(uintptr_t));
            return count;
        }
        usleep(1000);
    }
    // An answer that comes later has nobody to read it.
    atomic_store(&sampled, -1);
    return 0;
}

#else
int flow_crash_install(const char *path) { (void)path; return -1; }
void flow_watch_this_thread(void) {}
int flow_sample_watched_thread(uintptr_t *out, int max) { (void)out; (void)max; return 0; }
#endif
