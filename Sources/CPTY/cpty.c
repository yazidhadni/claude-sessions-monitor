#include "cpty.h"

#include <stdlib.h>
#include <unistd.h>
#include <util.h>

pid_t cpty_spawn(const char *path, char *const argv[], char *const envp[],
                 const struct termios *term, const struct winsize *size, int *master_fd) {
    int master = -1;
    // forkpty: openpty + fork + setsid + TIOCSCTTY + dup2 slave onto 0/1/2 in the child.
    pid_t pid = forkpty(&master, NULL, (struct termios *)term, (struct winsize *)size);
    if (pid < 0) {
        return -1;
    }
    if (pid == 0) {
        // Child: only async-signal-safe calls from here on.
        execve(path, argv, envp);
        _exit(127);
    }
    *master_fd = master;
    return pid;
}

int cpty_get_winsize(int fd, struct winsize *size) {
    return ioctl(fd, TIOCGWINSZ, size);
}

int cpty_set_winsize(int fd, const struct winsize *size) {
    return ioctl(fd, TIOCSWINSZ, size);
}
