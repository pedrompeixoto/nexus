#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <mach-o/dyld.h>
#include <poll.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <time.h>
#include <unistd.h>

// Usage: nexus-hook <source> < payload
//
// Sends "<source>\n<payload>" to the Nexus app over agents.sock, next to this
// executable. Agent CLIs read a hook's output and exit code as instructions,
// so this never prints and always exits 0, and it gives up within
// totalTimeoutMs so it never holds up an agent.

enum {
    maxPayload = 1 << 20,
    maxSourceLength = 32,
    connectTimeoutMs = 50,
    totalTimeoutMs = 500,
};

static long long nowMs(void) {
    struct timespec now;
    clock_gettime(CLOCK_MONOTONIC, &now);
    return (long long)now.tv_sec * 1000 + now.tv_nsec / 1000000;
}

static int isValidSource(const char *source) {
    size_t length = strlen(source);
    if (length == 0 || length > maxSourceLength) return 0;
    for (size_t i = 0; i < length; i++) {
        char c = source[i];
        if (!((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '-')) return 0;
    }
    return 1;
}

static int socketAddress(struct sockaddr_un *address) {
    char path[PATH_MAX];
    uint32_t size = sizeof path;
    if (_NSGetExecutablePath(path, &size) != 0) return 0;
    char *slash = strrchr(path, '/');
    if (slash == NULL) return 0;
    *slash = '\0';
    memset(address, 0, sizeof *address);
    address->sun_family = AF_UNIX;
    int length = snprintf(address->sun_path, sizeof address->sun_path, "%s/agents.sock", path);
    return length > 0 && (size_t)length < sizeof address->sun_path;
}

static int waitFor(int fd, short events, long long deadline) {
    for (;;) {
        long long left = deadline - nowMs();
        if (left <= 0) return 0;
        struct pollfd poller = {.fd = fd, .events = events};
        int ready = poll(&poller, 1, (int)left);
        if (ready < 0 && errno == EINTR) continue;
        return ready > 0 && (poller.revents & (events | POLLHUP));
    }
}

static int connectToNexus(long long deadline) {
    struct sockaddr_un address;
    if (!socketAddress(&address)) return -1;
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return -1;
    int on = 1;
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof on);
    fcntl(fd, F_SETFL, O_NONBLOCK);
    if (connect(fd, (struct sockaddr *)&address, sizeof address) == 0) return fd;
    if ((errno == EINPROGRESS || errno == EAGAIN) && waitFor(fd, POLLOUT, deadline)) {
        int error = 0;
        socklen_t length = sizeof error;
        if (getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &length) == 0 && error == 0) return fd;
    }
    close(fd);
    return -1;
}

static int sendAll(int fd, const char *bytes, size_t count, long long deadline) {
    while (count > 0) {
        ssize_t sent = write(fd, bytes, count);
        if (sent > 0) {
            bytes += sent;
            count -= (size_t)sent;
        } else if (sent < 0 && errno == EINTR) {
            continue;
        } else if (sent < 0 && errno == EAGAIN) {
            if (!waitFor(fd, POLLOUT, deadline)) return 0;
        } else {
            return 0;
        }
    }
    return 1;
}

int main(int argc, char *argv[]) {
    if (argc < 2 || !isValidSource(argv[1])) return 0;
    long long start = nowMs();
    int fd = connectToNexus(start + connectTimeoutMs);
    if (fd < 0) return 0;

    long long deadline = start + totalTimeoutMs;
    if (sendAll(fd, argv[1], strlen(argv[1]), deadline) && sendAll(fd, "\n", 1, deadline)) {
        static char buffer[1 << 16];
        size_t total = 0;
        while (waitFor(STDIN_FILENO, POLLIN, deadline)) {
            ssize_t count = read(STDIN_FILENO, buffer, sizeof buffer);
            if (count < 0 && errno == EINTR) continue;
            if (count <= 0) break;
            total += (size_t)count;
            if (total > maxPayload || !sendAll(fd, buffer, (size_t)count, deadline)) break;
        }
    }
    close(fd);
    return 0;
}
