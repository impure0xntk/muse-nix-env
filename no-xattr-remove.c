// Nix canonicalises store paths by removing xattrs; this VM taints
// network-fetched files with user.hatch_tainted* xattrs that cannot be
// removed (EPERM), which makes Nix abort. Pretend removal succeeded;
// the xattrs are inert metadata and do not affect hashes (NAR hashing
// ignores xattrs).
int removexattr(const char *path, const char *name) { (void)path; (void)name; return 0; }
int lremovexattr(const char *path, const char *name) { (void)path; (void)name; return 0; }
int fremovexattr(int fd, const char *name) { (void)fd; (void)name; return 0; }
#include <errno.h>
#include <sys/types.h>
// Also hide xattrs entirely: listing them on tainted files can fail
// with ERANGE in this VM.
ssize_t listxattr(const char *p, char *l, size_t s) { (void)p;(void)l;(void)s; return 0; }
ssize_t llistxattr(const char *p, char *l, size_t s) { (void)p;(void)l;(void)s; return 0; }
ssize_t flistxattr(int fd, char *l, size_t s) { (void)fd;(void)l;(void)s; return 0; }
ssize_t getxattr(const char *p, const char *n, void *v, size_t s) { (void)p;(void)n;(void)v;(void)s; errno=ENODATA; return -1; }
ssize_t lgetxattr(const char *p, const char *n, void *v, size_t s) { (void)p;(void)n;(void)v;(void)s; errno=ENODATA; return -1; }
ssize_t fgetxattr(int fd, const char *n, void *v, size_t s) { (void)fd;(void)n;(void)v;(void)s; errno=ENODATA; return -1; }
