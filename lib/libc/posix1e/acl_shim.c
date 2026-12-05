/*
 * MINIX3 shim: posix1e ACL kod (acl_delete.c, acl_get.c, acl_set.c,
 * acl_valid.c) vola kernelove interni rozhrani __acl_* deklarovane
 * v sys/sys/acl.h (sekce _ACL_PRIVATE). MINIX nema ACL syscally;
 * stuby vraci -1 a nastavuji errno = ENOSYS, aby se libc s linkovala.
 */

#include <errno.h>
#include <sys/cdefs.h>
#include "namespace.h"
#include <sys/types.h>
#include <sys/acl.h>

__BEGIN_DECLS
int __acl_aclcheck_fd(int, acl_type_t, struct acl *);
int __acl_aclcheck_file(const char *, acl_type_t, struct acl *);
int __acl_aclcheck_link(const char *, acl_type_t, struct acl *);
int __acl_delete_fd(int, acl_type_t);
int __acl_delete_file(const char *, acl_type_t);
int __acl_delete_link(const char *, acl_type_t);
int __acl_get_fd(int, acl_type_t, struct acl *);
int __acl_get_file(const char *, acl_type_t, struct acl *);
int __acl_get_link(const char *, acl_type_t, struct acl *);
int __acl_set_fd(int, acl_type_t, struct acl *);
int __acl_set_file(const char *, acl_type_t, struct acl *);
int __acl_set_link(const char *, acl_type_t, struct acl *);
__END_DECLS

int
__acl_aclcheck_fd(int filedes, acl_type_t type, struct acl *aclp)
{
    errno = ENOSYS;
    return -1;
}

int
__acl_aclcheck_file(const char *path_p, acl_type_t type, struct acl *aclp)
{
    errno = ENOSYS;
    return -1;
}

int
__acl_aclcheck_link(const char *path_p, acl_type_t type, struct acl *aclp)
{
    errno = ENOSYS;
    return -1;
}

int
__acl_delete_fd(int filedes, acl_type_t type)
{
    errno = ENOSYS;
    return -1;
}

int
__acl_delete_file(const char *path_p, acl_type_t type)
{
    errno = ENOSYS;
    return -1;
}

int
__acl_delete_link(const char *path_p, acl_type_t type)
{
    errno = ENOSYS;
    return -1;
}

int
__acl_get_fd(int filedes, acl_type_t type, struct acl *aclp)
{
    errno = ENOSYS;
    return -1;
}

int
__acl_get_file(const char *path_p, acl_type_t type, struct acl *aclp)
{
    errno = ENOSYS;
    return -1;
}

int
__acl_get_link(const char *path_p, acl_type_t type, struct acl *aclp)
{
    errno = ENOSYS;
    return -1;
}

int
__acl_set_fd(int filedes, acl_type_t type, struct acl *aclp)
{
    errno = ENOSYS;
    return -1;
}

int
__acl_set_file(const char *path_p, acl_type_t type, struct acl *aclp)
{
    errno = ENOSYS;
    return -1;
}

int
__acl_set_link(const char *path_p, acl_type_t type, struct acl *aclp)
{
    errno = ENOSYS;
    return -1;
}
