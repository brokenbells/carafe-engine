/* Prints each bundled FFmpeg library's own license string (<name>_license()) and fails unless it
 * is LGPL: a build with --enable-gpl or --enable-nonfree reports GPL or "nonfree and unredistributable". */
#include <dlfcn.h>
#include <stdio.h>
#include <string.h>

int main(int argc, char **argv)
{
    int bad = 0;
    for (int i = 1; i + 1 < argc; i += 2) {
        void *lib = dlopen(argv[i], RTLD_NOW | RTLD_LOCAL);
        const char *(*license)(void) = lib ? (const char *(*)(void))dlsym(lib, argv[i + 1]) : NULL;
        if (!license) { fprintf(stderr, "%s: no %s\n", argv[i], argv[i + 1]); bad = 1; continue; }
        const char *text = license();
        printf("%s: %s\n", argv[i + 1], text);
        if (strncmp(text, "LGPL", 4) != 0) bad = 1;
    }
    return bad;
}
