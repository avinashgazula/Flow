// Keeps a test server to this Mac: a program that asks to listen on every address gets the loopback address instead.
// Loaded into it by scripts/source-check.py with DYLD_INSERT_LIBRARIES.
#include <netinet/in.h>
#include <string.h>
#include <sys/socket.h>

static int loopback_bind(int fd, const struct sockaddr *address, socklen_t length) {
    struct sockaddr_storage copy;
    if (address != NULL && length <= sizeof copy) {
        memcpy(&copy, address, length);
        if (copy.ss_family == AF_INET && length >= sizeof(struct sockaddr_in)) {
            ((struct sockaddr_in *)&copy)->sin_addr.s_addr = htonl(INADDR_LOOPBACK);
            return bind(fd, (struct sockaddr *)&copy, length);
        }
        if (copy.ss_family == AF_INET6 && length >= sizeof(struct sockaddr_in6)) {
            struct sockaddr_in6 *six = (struct sockaddr_in6 *)&copy;
            int only6 = 1;
            socklen_t size = sizeof only6;
            getsockopt(fd, IPPROTO_IPV6, IPV6_V6ONLY, &only6, &size);
            six->sin6_addr = in6addr_loopback;
            if (!only6) {  // One socket for both kinds of address: 127.0.0.1, written the IPv6 way.
                memset(&six->sin6_addr, 0, sizeof six->sin6_addr);
                six->sin6_addr.s6_addr[10] = six->sin6_addr.s6_addr[11] = 0xff;
                six->sin6_addr.s6_addr[12] = 127;
                six->sin6_addr.s6_addr[15] = 1;
            }
            return bind(fd, (struct sockaddr *)&copy, length);
        }
    }
    return bind(fd, address, length);
}

__attribute__((used, section("__DATA,__interpose"))) static struct {
    const void *replacement, *original;
} interpose = {(const void *)loopback_bind, (const void *)bind};
