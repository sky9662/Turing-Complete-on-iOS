#pragma once
#include <cstdlib>
#include <cstring>
#include <initializer_list>
#include <limits.h>
#include <sys/stat.h>
#include <unistd.h>

// Called before application threads start. Resources in the local iOS package
// are siblings of the executable, and the original caller uses relative paths.
inline const char *prepare_resource_directory(const char *executable) {
    char path[PATH_MAX];
    if (!realpath(executable, path)) return "resource_executable_unavailable";
    char *separator = std::strrchr(path, '/');
    if (!separator) return "resource_parent_unavailable";
    separator[1] = '\0';
    const size_t length = std::strlen(path);
    for (const char *name : {"campaign", "asset", "translations"}) {
        if (length + std::strlen(name) >= sizeof(path)) return "resource_path_too_long";
        std::strcpy(path + length, name);
        struct stat status {};
        if (stat(path, &status) != 0 || !S_ISDIR(status.st_mode)) return "resource_tree_missing";
    }
    path[length] = '\0';
    if (chdir(path) != 0) return "resource_chdir_failed";
    return "resource_directory_ready";
}
