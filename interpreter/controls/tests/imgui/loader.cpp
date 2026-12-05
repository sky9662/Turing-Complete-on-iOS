// Test-only POSIX loader. Production uses the installed signed app bundle.
#include <cstdlib>
#include <dlfcn.h>
extern "C" void *TCOpenImGuiEngine() {
    const char *path=std::getenv("TCI_IMGUI_TEST_LIBRARY");
    return path?dlopen(path,RTLD_LAZY|RTLD_LOCAL|RTLD_NOLOAD):nullptr;
}
