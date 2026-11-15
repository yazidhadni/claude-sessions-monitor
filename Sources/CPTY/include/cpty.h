#ifndef CPTY_H
#define CPTY_H

#include <sys/types.h>
#include <termios.h>
#include <sys/ioctl.h>

/// Spawn `path` with `argv`/`envp` attached to a new pseudo-terminal.
/// The child becomes a session leader with the PTY slave as controlling terminal.
/// Returns the child pid (and stores the master fd in `*master_fd`), or -1 on error.
pid_t cpty_spawn(const char *path, char *const argv[], char *const envp[],
                 const struct termios *term, const struct winsize *size, int *master_fd);

/// ioctl is variadic and not callable from Swift: thin wrappers.
int cpty_get_winsize(int fd, struct winsize *size);
int cpty_set_winsize(int fd, const struct winsize *size);

#endif
