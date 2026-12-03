// SPDX-License-Identifier: GPL-3.0-or-later
/* LD_PRELOAD for x86 programs under FEX, which adds it to each program it starts (FEX_ENV, set by duodeck-steam and
 * fex-binfmt) as <dir>/${PLATFORM}/libduodeck-evdev32.so, so every x86 architecture finds a build of its own.
 *
 * To the kernel FEX is a 64-bit process, so evdev nodes hand it 24-byte input events, while a 32-bit program reads and
 * writes 16-byte ones: its gamepads read garbage (FEX issue 4114). FEX asks the kernel for the 32-bit layout with
 * PR_SET_COMPAT_INPUT, which only kernels carrying that out-of-tree patch have. The i386 build converts the events on
 * evdev nodes in read and write, and the force-feedback upload, and does nothing on a kernel with the prctl.
 *
 * Both builds drop the LD_PRELOAD entry from their environment: FEX adds it again to each x86 program, and a program
 * that is not x86 (FEX itself, started again inside Steam's container) would only report that it cannot load it.
 * Built freestanding (raw syscalls, no libc headers), so it loads into any runtime. */
#include <stdint.h>

static int ours(const char *s)
{
	static const char key[] = "LD_PRELOAD=", name[] = "/libduodeck-evdev32.so";
	unsigned n = 0, i;
	for (i = 0; key[i]; i++)
		if (s[i] != key[i])
			return 0;
	while (s[n])
		n++;
	if (n < sizeof(key) - 1 + sizeof(name) - 1)
		return 0;
	for (i = 0; name[i]; i++)
		if (s[n - (sizeof(name) - 1) + i] != name[i])
			return 0;
	return 1;
}

/* glibc calls constructors with main's arguments; envp is the array environ points to */
__attribute__((constructor)) static void drop_preload(int argc, char **argv, char **envp)
{
	char **r, **w;
	(void) argc;
	(void) argv;
	if (!envp)
		return;
	for (r = w = envp; *r; r++)
		if (!ours(*r))
			*w++ = *r;
	*w = 0;
}

#ifdef __i386__
typedef unsigned int size_t;
typedef int ssize_t;

struct event64 {
	uint64_t sec, usec;
	uint16_t type, code;
	int32_t value;
};
struct event32 {
	uint32_t sec, usec;
	uint16_t type, code;
	int32_t value;
};
_Static_assert(sizeof(struct event64) == 24 && sizeof(struct event32) == 16, "input_event layouts");

/* struct ff_effect: the same up to the periodic effect's custom_data pointer, which ends it */
enum { FF_HEAD = 40, FF_SIZE32 = 44, FF_SIZE64 = 48 };
#define EVIOCSFF32 0x402c4580u
#define EVIOCSFF64 0x40304580u
#define EVIOCGVERSION 0x80044501u

enum { BATCH = 64 };

extern int *__errno_location(void);

static long sys(long n, long a, long b, long c, long d, long e)
{
	long r;
	__asm__ volatile("int $0x80" : "=a"(r) : "0"(n), "b"(a), "c"(b), "d"(c), "S"(d), "D"(e) : "memory");
	return r;
}

static long ret(long r)
{
	if (r < 0 && r > -4096) {
		*__errno_location() = (int) -r;
		return -1;
	}
	return r;
}

/* 1: convert, 0: the kernel already gives 32-bit events. FEX passes this prctl (PR_GET_COMPAT_INPUT) to the kernel. */
static int convert(void)
{
	static int state = -1;
	if (state < 0)
		state = sys(172, 0x63494e50, 0, 0, 0, 0) == 1 ? 0 : 1;
	return state;
}

static int is_evdev(int fd)
{
	unsigned char stx[256];
	int version;
	if (sys(383, fd, (long) "", 0x1000, 0x1, (long) stx) < 0) /* statx, AT_EMPTY_PATH, STATX_TYPE */
		return 0;
	uint16_t mode = *(uint16_t *) (stx + 28);
	uint32_t major = *(uint32_t *) (stx + 128);
	if ((mode & 0170000) != 0020000 || major != 13)
		return 0;
	return sys(54, fd, EVIOCGVERSION, (long) &version, 0, 0) == 0; /* answers on evdev nodes only */
}

static int events(int fd, size_t count)
{
	return count >= sizeof(struct event32) && count % sizeof(struct event32) == 0 && convert() && is_evdev(fd);
}

ssize_t read(int fd, void *buf, size_t count)
{
	if (!events(fd, count))
		return ret(sys(3, fd, (long) buf, (long) count, 0, 0));
	struct event32 *out = buf;
	struct event64 in[BATCH];
	size_t n = count / sizeof(*out);
	if (n > BATCH)
		n = BATCH;
	long r = sys(3, fd, (long) in, (long) (n * sizeof(*in)), 0, 0);
	if (r <= 0)
		return ret(r);
	n = (size_t) r / sizeof(*in);
	for (size_t i = 0; i < n; i++)
		out[i] = (struct event32) {(uint32_t) in[i].sec, (uint32_t) in[i].usec, in[i].type, in[i].code, in[i].value};
	return (ssize_t) (n * sizeof(*out));
}

ssize_t __read_chk(int fd, void *buf, size_t count, size_t buflen)
{
	(void) buflen;
	return read(fd, buf, count);
}

ssize_t write(int fd, const void *buf, size_t count)
{
	if (!events(fd, count))
		return ret(sys(4, fd, (long) buf, (long) count, 0, 0));
	const struct event32 *in = buf;
	struct event64 out[BATCH];
	size_t n = count / sizeof(*in);
	if (n > BATCH)
		n = BATCH;
	for (size_t i = 0; i < n; i++)
		out[i] = (struct event64) {in[i].sec, in[i].usec, in[i].type, in[i].code, in[i].value};
	long r = sys(4, fd, (long) out, (long) (n * sizeof(*out)), 0, 0);
	return r < 0 ? ret(r) : (ssize_t) ((size_t) r / sizeof(*out) * sizeof(*in));
}

int ioctl(int fd, unsigned long request, ...)
{
	__builtin_va_list ap;
	__builtin_va_start(ap, request);
	void *arg = __builtin_va_arg(ap, void *);
	__builtin_va_end(ap);
	if (request != EVIOCSFF32 || !convert() || !is_evdev(fd))
		return (int) ret(sys(54, fd, (long) request, (long) arg, 0, 0));
	unsigned char effect[FF_SIZE64] = {0};
	__builtin_memcpy(effect, arg, FF_HEAD);
	*(uint64_t *) (effect + FF_HEAD) = *(uint32_t *) ((unsigned char *) arg + FF_HEAD);
	long r = sys(54, fd, EVIOCSFF64, (long) effect, 0, 0);
	if (r >= 0)
		__builtin_memcpy((unsigned char *) arg + 2, effect + 2, 2); /* the id the kernel gave a new effect */
	return (int) ret(r);
}
#endif
