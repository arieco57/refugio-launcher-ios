#include "diag.h"
#include <execinfo.h>
#include <fcntl.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

static pthread_t s_main;

void diag_log_to(const char* path)
{
    int fd = open(path, O_WRONLY | O_CREAT | O_TRUNC | O_APPEND, 0644);
    if (fd < 0) return;
    dup2(fd, STDOUT_FILENO);
    dup2(fd, STDERR_FILENO);
    close(fd);
    // nothing may stay in a buffer: the app may be closed while it is stuck
    setvbuf(stdout, NULL, _IONBF, 0);
    setvbuf(stderr, NULL, _IONBF, 0);
}

void diag_init(void) { s_main = pthread_self(); }

// runs on the main thread, wherever it is stuck
static void dump(int signal_number)
{
    (void)signal_number;
    void* frames[96];
    int count = backtrace(frames, 96);
    static const char title[] = "--- main thread ---\n";
    write(STDERR_FILENO, title, sizeof(title) - 1);
    backtrace_symbols_fd(frames, count, STDERR_FILENO);
}

void diag_dump_main(void)
{
    if (!s_main) return;
    struct sigaction action;
    memset(&action, 0, sizeof(action));
    action.sa_handler = dump;
    action.sa_flags = SA_RESTART;
    sigaction(SIGUSR2, &action, NULL);
    pthread_kill(s_main, SIGUSR2);
}
