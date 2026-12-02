#include <cassert>
#include <cstdio>
#include <filesystem>
#include <initializer_list>
#include "resource_directory.h"

int main() {
    namespace fs = std::filesystem;
    const auto previous = fs::current_path();
    char temporary[] = "/tmp/tci-resources-XXXXXX";
    assert(mkdtemp(temporary));
    const auto root = fs::path(temporary);
    const auto bundle = root / "Fixture With Spaces.app";
    fs::create_directory(bundle);
    const auto executable = bundle / "Fixture";
    FILE *file = std::fopen(executable.c_str(), "w");
    assert(file);
    std::fclose(file);
    assert(std::strcmp(prepare_resource_directory(executable.c_str()), "resource_tree_missing") == 0);
    assert(fs::current_path() == previous);
    for (const auto *name : {"campaign", "asset", "translations"}) fs::create_directory(bundle / name);
    assert(std::strcmp(prepare_resource_directory(executable.c_str()), "resource_directory_ready") == 0);
    assert(fs::equivalent(fs::current_path(), bundle));
    // Compare with a relative lookup just like the application's resource access.
    assert(fs::is_directory("campaign"));
    fs::current_path(previous);
    fs::remove_all(root);
    std::puts("PASS: resource bootstrap, missing resources and relative campaign lookup");
}
