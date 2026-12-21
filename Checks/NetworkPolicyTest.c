// Standalone verification only. This source is outside all SwiftPM targets.
// The only addresses used are IPv4 and IPv6 loopback. No DNS or internet.
#include "GLNetworkPolicy.h"
#include <errno.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <stdbool.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

static bool blocked(int family, int type, bool outbound) {
    const char *ip = family == AF_INET ? "IPv4" : "IPv6";
    const char *protocol = type == SOCK_DGRAM ? "UDP" : "TCP";
    int fd = socket(family, type, 0);
    int result = -1;
    int error = errno;
    if (fd >= 0) {
        struct sockaddr_in v4 = {
            .sin_len = sizeof(v4), .sin_family = AF_INET,
            .sin_addr.s_addr = htonl(INADDR_LOOPBACK),
            .sin_port = htons(outbound ? 9 : 0)
        };
        struct sockaddr_in6 v6 = {
            .sin6_len = sizeof(v6), .sin6_family = AF_INET6,
            .sin6_addr = in6addr_loopback, .sin6_port = htons(outbound ? 9 : 0)
        };
        const struct sockaddr *address = family == AF_INET
            ? (const struct sockaddr *)&v4 : (const struct sockaddr *)&v6;
        if (fcntl(fd, F_SETFL, O_NONBLOCK) < 0) {
            perror("fcntl");
            close(fd);
            return false;
        }
        if (!outbound) {
            result = bind(fd, address, address->sa_len);
        } else if (type == SOCK_DGRAM) {
            result = (int)sendto(fd, "", 0, 0, address, address->sa_len);
        } else {
            result = connect(fd, address, address->sa_len);
        }
        error = errno;
        close(fd);
    }
    // A refused connection or a missing listener is not evidence of a block.
    bool denied = result < 0 && (error == EPERM || error == EACCES);
    printf("%s %s %s %-8s %s\n", denied ? "PASS" : "FAIL", ip, protocol,
           outbound ? "outgoing" : "bind", result < 0 ? strerror(error) : "allowed");
    return denied;
}

int main(void) {
    GLRequireLocalExecution();
    int passed = 0;
    const int families[] = { AF_INET, AF_INET6 };
    const int types[] = { SOCK_STREAM, SOCK_DGRAM };
    for (int i = 0; i < 2; i++) {
        for (int j = 0; j < 2; j++) {
            passed += blocked(families[i], types[j], false);
            passed += blocked(families[i], types[j], true);
        }
    }
    printf("%d/8 local checks passed.\n", passed);
    return passed == 8 ? 0 : 1;
}
