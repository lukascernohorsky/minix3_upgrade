/* Ordinary HTTPS over a private inherited AF_UNIX socketpair. No listener,
 * no external network, no daemon mode, no trust in unrelated certificates. */
#define _POSIX_C_SOURCE 200809L
#include <errno.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/socket.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>
#include <openssl/err.h>
#include <openssl/ssl.h>

#define CHECK(x) do { if (!(x)) { fprintf(stderr, "TLS fixture failed: %s\n", #x); goto out; } } while (0)

/* Require exactly one complete header line, not a matching substring. */
static int header_once(const char *response, const char *name, const char *value)
{
    const char *p = strstr(response, "\r\n"), *end;
    size_t namesz = strlen(name), valuesz = strlen(value);
    unsigned seen = 0;
    if (!p) return 0;
    for (p += 2; *p; p = end + 2) {
        end = strstr(p, "\r\n");
        if (!end) return 0;
        if ((size_t)(end-p) > namesz && !strncasecmp(p, name, namesz) && p[namesz] == ':') {
            if (++seen != 1 || (size_t)(end-p) != namesz+2+valuesz ||
                p[namesz+1] != ' ' || memcmp(p+namesz+2, value, valuesz)) return 0;
        }
    }
    return seen == 1;
}

int main(int argc, char **argv)
{
    static const char request[] = "GET /fixture.txt HTTP/1.0\r\nHost: localhost\r\n\r\n";
    static const char body[] = "MINIX HTTPS static fixture\n";
    char response[8192], length[64], *split;
    int pair[2] = {-1,-1}, status, n, result = 1;
    pid_t pid = -1, reaped;
    SSL_CTX *ctx = NULL;
    SSL *ssl = NULL;
    size_t used = 0;

    if (argc != 5) { fprintf(stderr, "usage: %s server docroot cert key\n", argv[0]); return 2; }
    /* The CI shell also applies a bounded timeout to this subprocess. */
    alarm(30);
    CHECK(signal(SIGPIPE, SIG_IGN) != SIG_ERR);
    CHECK(socketpair(AF_UNIX, SOCK_STREAM, 0, pair) == 0);
    CHECK((pid = fork()) >= 0);
    if (pid == 0) {
        close(pair[0]);
        if (dup2(pair[1], STDIN_FILENO) < 0 || dup2(pair[1], STDOUT_FILENO) < 0) _exit(126);
        if (pair[1] > STDOUT_FILENO) close(pair[1]);
        execl(argv[1], argv[1], "-n", "-q", "-m", "TLSv1.2", "-Z", argv[3], argv[4], argv[2], "localhost", (char *)NULL);
        _exit(127);
    }
    close(pair[1]); pair[1] = -1;
    CHECK((ctx = SSL_CTX_new(TLS_client_method())) != NULL);
    SSL_CTX_set_verify(ctx, SSL_VERIFY_PEER, NULL);
    CHECK(SSL_CTX_load_verify_locations(ctx, argv[3], NULL) == 1);
    CHECK(SSL_CTX_set_min_proto_version(ctx, TLS1_2_VERSION) == 1);
    CHECK((ssl = SSL_new(ctx)) != NULL);
    CHECK(SSL_set1_host(ssl, "localhost") == 1);
    CHECK(SSL_set_tlsext_host_name(ssl, "localhost") == 1);
    CHECK(SSL_set_fd(ssl, pair[0]) == 1 && SSL_connect(ssl) == 1);
    CHECK(SSL_get_verify_result(ssl) == X509_V_OK && SSL_version(ssl) >= TLS1_2_VERSION);
    CHECK(SSL_write(ssl, request, (int)sizeof(request)-1) == (int)sizeof(request)-1);
    for (;;) {
        CHECK(used < sizeof(response)-1);
        n = SSL_read(ssl, response+used, (int)(sizeof(response)-1-used));
        if (n <= 0) {
            CHECK(SSL_get_error(ssl, n) == SSL_ERROR_ZERO_RETURN);
            break;
        }
        used += (size_t)n;
    }
    response[used] = '\0';
    CHECK(used == strlen(response));
    CHECK(strncmp(response, "HTTP/1.0 200 OK\r\n", sizeof("HTTP/1.0 200 OK\r\n")-1)==0);
    CHECK((split = strstr(response, "\r\n\r\n")) != NULL);
    CHECK(strcmp(split+4, body)==0);
    split[2] = '\0'; /* Retain final header CRLF, remove blank line/body. */
    snprintf(length, sizeof(length), "%zu", sizeof(body)-1);
    CHECK(header_once(response, "Content-Length", length));
    CHECK(header_once(response, "Content-Type", "text/plain"));
    /* The one-request inetd server already sent close_notify and closed
     * its descriptor. No reverse TLS shutdown handshake is required. */
    result=0;
out:
    if (result) ERR_print_errors_fp(stderr);
    SSL_free(ssl); SSL_CTX_free(ctx);
    if (pair[0] >= 0) close(pair[0]);
    if (pair[1] >= 0) close(pair[1]);
    if (pid > 0) {
        if (result) (void)kill(pid, SIGTERM);
        do { reaped=waitpid(pid, &status, 0); } while (reaped < 0 && errno == EINTR);
        if (reaped != pid || !WIFEXITED(status) || WEXITSTATUS(status)) result=1;
    }
    if (!result) puts("HTTPS GET: peer and hostname verified, TLS>=1.2, exact static response");
    return result;
}
