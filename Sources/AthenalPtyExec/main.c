#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>

// A tiny exec trampoline for the Session Host. The Host has already opened the
// slave side of a pseudo-terminal and wired it to this process's stdio. This
// program makes that terminal the controlling terminal of a new session, then
// becomes the requested shell.
//
// Usage: athenal-pty-exec <cwd> <command> [args...]
int main(int argc, char **argv) {
    if (argc < 3) {
        fprintf(stderr, "athenal-pty-exec: usage: athenal-pty-exec <cwd> <command> [args...]\n");
        return 2;
    }

    if (setsid() < 0) {
        fprintf(stderr, "athenal-pty-exec: setsid: %s\n", strerror(errno));
        return 126;
    }

    if (ioctl(STDIN_FILENO, TIOCSCTTY, 0) < 0) {
        fprintf(stderr, "athenal-pty-exec: TIOCSCTTY: %s\n", strerror(errno));
        return 126;
    }

    if (chdir(argv[1]) < 0) {
        fprintf(stderr, "athenal-pty-exec: chdir(%s): %s\n", argv[1], strerror(errno));
        return 126;
    }

    execvp(argv[2], argv + 2);
    fprintf(stderr, "athenal-pty-exec: exec(%s): %s\n", argv[2], strerror(errno));
    return errno == ENOENT ? 127 : 126;
}
