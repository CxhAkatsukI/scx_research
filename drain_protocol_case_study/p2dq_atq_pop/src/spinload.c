#define _GNU_SOURCE
#include <errno.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define MAX_WORKERS 4096

static pid_t children[MAX_WORKERS];
static int nr_children;
static volatile sig_atomic_t stopping;

static void stop_children(int sig)
{
    (void)sig;
    stopping = 1;
    for (int i = 0; i < nr_children; i++)
        if (children[i] > 0)
            kill(children[i], SIGTERM);
}

int main(int argc, char **argv)
{
    if (argc != 3) {
        fprintf(stderr, "usage: %s WORKERS SECONDS\n", argv[0]);
        return 2;
    }

    int workers = atoi(argv[1]);
    int seconds = atoi(argv[2]);
    if (workers < 1 || workers > MAX_WORKERS || seconds < 1) {
        fprintf(stderr, "invalid workers or seconds\n");
        return 2;
    }

    struct sigaction sa = {0};
    sa.sa_handler = stop_children;
    sigemptyset(&sa.sa_mask);
    if (sigaction(SIGTERM, &sa, NULL) || sigaction(SIGINT, &sa, NULL)) {
        perror("sigaction");
        return 1;
    }

    setvbuf(stdout, NULL, _IOLBF, 0);
    printf("spinload: parent=%d workers=%d seconds=%d\n", getpid(), workers, seconds);

    for (int i = 0; i < workers; i++) {
        pid_t pid = fork();
        if (pid < 0) {
            perror("fork");
            stop_children(0);
            break;
        }
        if (pid == 0) {
            signal(SIGTERM, SIG_DFL);
            signal(SIGINT, SIG_DFL);
            for (;;)
                __asm__ volatile("" ::: "memory");
        }
        children[nr_children++] = pid;
    }

    printf("spinload: created=%d\n", nr_children);
    time_t deadline = time(NULL) + seconds;
    while (!stopping) {
        time_t now = time(NULL);
        if (now >= deadline)
            break;
        struct timespec delay = {.tv_sec = 1, .tv_nsec = 0};
        while (nanosleep(&delay, &delay) && errno == EINTR && !stopping)
            ;
    }

    stop_children(0);
    int failed = 0;
    for (int i = 0; i < nr_children; i++) {
        int status;
        if (waitpid(children[i], &status, 0) < 0)
            failed++;
    }
    printf("spinload: reaped=%d failed=%d interrupted=%d\n",
           nr_children, failed, stopping ? 1 : 0);
    return failed ? 1 : 0;
}
