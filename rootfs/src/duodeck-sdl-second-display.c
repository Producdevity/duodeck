// SPDX-License-Identifier: GPL-3.0-or-later
/* LD_PRELOAD that duodeck-emu sets for GBA DS only. GBA DS opens its second-screen window only when SDL reports two
 * displays, and Xwayland under gamescope reports one. This reports two; a window GBA DS puts on the second one is
 * created on the first with "[w2] " before its title, which gamescope's --secondary-title rule (duodeck-session)
 * shows on the bottom screen. */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <stdio.h>
#include <string.h>

typedef struct SDL_Window SDL_Window;

static int real_displays(void)
{
	static int (*real)(void);
	if (!real)
		real = (int (*)(void)) dlsym(RTLD_NEXT, "SDL_GetNumVideoDisplays");
	return real();
}

int SDL_GetNumVideoDisplays(void)
{
	int n = real_displays();
	return n == 1 ? 2 : n;
}

/* SDL_WINDOWPOS_UNDEFINED_DISPLAY(n) or SDL_WINDOWPOS_CENTERED_DISPLAY(n) with n >= 1 */
static int on_second(int pos)
{
	unsigned mask = (unsigned) pos & 0xFFFF0000u;
	return (mask == 0x1FFF0000u || mask == 0x2FFF0000u) && (pos & 0xFFFF) >= 1;
}

SDL_Window *SDL_CreateWindow(const char *title, int x, int y, int w, int h, unsigned flags)
{
	static SDL_Window *(*real)(const char *, int, int, int, int, unsigned);
	if (!real)
		real = (SDL_Window *(*)(const char *, int, int, int, int, unsigned)) dlsym(RTLD_NEXT, "SDL_CreateWindow");
	if ((!on_second(x) && !on_second(y)) || real_displays() != 1)
		return real(title, x, y, w, h, flags);
	char t[256];
	snprintf(t, sizeof(t), "[w2] %s", title ? title : "");
	return real(t, on_second(x) ? (int) ((unsigned) x & 0xFFFF0000u) : x,
		    on_second(y) ? (int) ((unsigned) y & 0xFFFF0000u) : y, w, h, flags);
}
