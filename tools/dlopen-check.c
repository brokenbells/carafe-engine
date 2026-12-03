// Loads each path given on the command line with dlopen and reports failures. Built x86_64 and run
// under Rosetta, like Wine's own unix side.
#include <dlfcn.h>
#include <stdio.h>

int main(int argc, char **argv) {
    int failed = 0;
    for (int i = 1; i < argc; i++) {
        if (!dlopen(argv[i], RTLD_NOW | RTLD_LOCAL)) {
            fprintf(stderr, "cannot load %s: %s\n", argv[i], dlerror());
            failed = 1;
        }
    }
    return failed;
}
