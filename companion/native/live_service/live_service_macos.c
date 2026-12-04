#ifndef __APPLE__
#error "This supervisor requires macOS kqueue process notifications."
#endif

#include <sys/event.h>
#include <sys/types.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <poll.h>
#include <signal.h>
#include <stdint.h>
#include <stdlib.h>
#include <unistd.h>

/* The watchdog stays in the service group, keeping its ID reserved even after
 * the runtime exits. Group termination also terminates the watchdog itself. */
static void terminate_group(pid_t group) {
    if (group > 1 && getpgrp() == group) kill(-group, SIGKILL);
    _exit(125);
}

static int watch_exit(int queue, pid_t process) {
    struct kevent change, receipt;
    EV_SET(&change, (uintptr_t)process, EVFILT_PROC,
           EV_ADD | EV_ENABLE | EV_ONESHOT | EV_RECEIPT, NOTE_EXIT, 0, NULL);
    int count;
    do {
        count = kevent(queue, &change, 1, &receipt, 1, NULL);
    } while (count < 0 && errno == EINTR);
    return count == 1 && (receipt.flags & EV_ERROR) && receipt.data == 0;
}

static void watchdog(pid_t host, pid_t runtime, int ready) {
    signal(SIGPIPE, SIG_IGN);
    signal(SIGHUP, SIG_IGN);
    signal(SIGTERM, SIG_IGN);
    signal(SIGINT, SIG_IGN);
    /* In particular, don't keep Dart's stdin/stdout/stderr pipes open. */
    int limit = getdtablesize();
    for (int fd = 0; fd < limit; ++fd) {
        if (fd != ready) close(fd);
    }
    int queue = kqueue();
    if (queue < 0 || !watch_exit(queue, host) || !watch_exit(queue, runtime)) {
        terminate_group(runtime);
    }
    char token = 'R';
    ssize_t sent;
    do {
        sent = write(ready, &token, 1);
    } while (sent < 0 && errno == EINTR);
    close(ready);
    if (sent != 1) terminate_group(runtime);

    /* A failure of observation is also a failure of supervision: fail closed. */
    struct kevent event;
    int count;
    do {
        count = kevent(queue, NULL, 0, &event, 1, NULL);
    } while (count < 0 && errno == EINTR);
    terminate_group(runtime);
}

int main(int argc, char **argv) {
    if (argc < 3 || argv[2][0] != '/') return 125;
    char *end;
    errno = 0;
    long value = strtol(argv[1], &end, 10);
    if (errno || *end || value <= 1 || value > INT_MAX) return 125;
    pid_t host = (pid_t)value;
    /* Reject a dead/reparented host before establishing any runtime process. */
    if (getppid() != host || setsid() < 0) return 125;
    pid_t runtime = getpid();
    int ready[2];
    if (pipe(ready) < 0) return 125;
    if (fcntl(ready[0], F_SETFD, FD_CLOEXEC) < 0 ||
        fcntl(ready[1], F_SETFD, FD_CLOEXEC) < 0) {
        terminate_group(runtime);
    }
    pid_t observer = fork();
    if (observer < 0) terminate_group(runtime);
    if (observer == 0) watchdog(host, runtime, ready[1]);
    close(ready[1]);

    /* No user script can execute until both NOTE_EXIT registrations succeed. */
    struct pollfd descriptor = {.fd = ready[0], .events = POLLIN};
    int count;
    do {
        count = poll(&descriptor, 1, 2500);
    } while (count < 0 && errno == EINTR);
    char token = 0;
    if (count != 1 || !(descriptor.revents & POLLIN) ||
        read(ready[0], &token, 1) != 1 || token != 'R' || getppid() != host) {
        terminate_group(runtime);
    }
    close(ready[0]);
    /* exec preserves the PID used by Dart for adoption and socket ownership. */
    execv(argv[2], &argv[2]);
    terminate_group(runtime);
}
