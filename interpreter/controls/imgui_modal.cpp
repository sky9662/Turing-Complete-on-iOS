// SPDX-License-Identifier: GPL-3.0-only
// Copyright 2026 sky9662. Independently authored signed API forwarding adapter.
// Types come from the pinned MIT Dear ImGui public header. No ImGui
// implementation, game bytes, arbitrary code input or instruction patching.
#include "imgui.h"
#include "imgui_modal_status.h"
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <dlfcn.h>
#include <pthread.h>
#include <type_traits>

#define TC_UI_EXPORT extern "C" __attribute__((visibility("default")))
extern "C" void *TCOpenImGuiEngine(void);
TC_UI_EXPORT bool igBegin(const char *, bool *, ImGuiWindowFlags);
TC_UI_EXPORT bool igBeginPopupModal(const char *, bool *, ImGuiWindowFlags);
TC_UI_EXPORT void igSetNextWindowPos(ImVec2, ImGuiCond, ImVec2);

namespace {
using Begin = bool (*)(const char *, bool *, ImGuiWindowFlags);
using SetNext = void (*)(ImVec2, ImGuiCond, ImVec2);
struct API {
    Begin begin = nullptr, popup = nullptr;
    SetNext setNext = nullptr;
    decltype(&ImGui::GetVersion) version = nullptr;
    decltype(&ImGui::GetCurrentContext) context = nullptr;
    decltype(&ImGui::GetFrameCount) frame = nullptr;
    decltype(&ImGui::GetMainViewport) viewport = nullptr;
    decltype(&ImGui::GetWindowPos) position = nullptr;
    decltype(&ImGui::GetWindowSize) size = nullptr;
    decltype(&ImGui::SetNextWindowPos) positionNext = nullptr;
    bool enabled = false;
};
API api;
pthread_once_t once = PTHREAD_ONCE_INIT;
template<class T> T symbol(void *handle, const char *name) {
    return reinterpret_cast<T>(dlsym(handle, name));
}
template<class T> void *image(T function) {
    Dl_info info = {};
    return function && dladdr(reinterpret_cast<void *>(function),&info) ? info.dli_fbase : nullptr;
}
template<class T> T providerSymbol(void *handle, const char *name, void *provider) {
    T value = symbol<T>(handle,name);
    return image(value) == provider ? value : nullptr;
}
void resolve() {
    void *handle = TCOpenImGuiEngine();
    if (handle) {
        api.begin = symbol<Begin>(handle,"igBegin");
        api.popup = symbol<Begin>(handle,"igBeginPopupModal");
        api.setNext = symbol<SetNext>(handle,"igSetNextWindowPos");
    }
    void *provider = image(api.begin);
    if (!provider || !api.popup || !api.setNext || provider == image(&resolve) ||
        image(api.popup) != provider || image(api.setNext) != provider) {
        std::fputs("[TCUI] Original signed UI provider unavailable\n",stderr);
        std::abort();
    }
    // Darwin dlsym supplies the C underscore; the Itanium names below are
    // therefore also the ordinary ELF names used by the independent fixture.
    // Query public C++ functions with exact header types. Do not guess whether
    // a cimgui generator returns vectors by value or through an output pointer.
    api.version = providerSymbol<decltype(api.version)>(handle,"_ZN5ImGui10GetVersionEv",provider);
    api.context = providerSymbol<decltype(api.context)>(handle,"_ZN5ImGui17GetCurrentContextEv",provider);
    api.frame = providerSymbol<decltype(api.frame)>(handle,"_ZN5ImGui13GetFrameCountEv",provider);
    api.viewport = providerSymbol<decltype(api.viewport)>(handle,"_ZN5ImGui15GetMainViewportEv",provider);
    api.position = providerSymbol<decltype(api.position)>(handle,"_ZN5ImGui12GetWindowPosEv",provider);
    api.size = providerSymbol<decltype(api.size)>(handle,"_ZN5ImGui13GetWindowSizeEv",provider);
    api.positionNext = providerSymbol<decltype(api.positionNext)>(handle,"_ZN5ImGui16SetNextWindowPosERK6ImVec2iS2_",provider);
    const char *version = api.version ? api.version() : nullptr;
    api.enabled = version && api.context && api.frame && api.viewport && api.position && api.size &&
        api.positionNext && std::strcmp(version,"1.92.6") == 0;
}
struct Area { ImVec2 origin, size; };
struct Window {
    bool used = false, initialFit = false;
    unsigned fitRemaining = 0;
    char key[TC_IMGUI_NAME_LIMIT] = {}, name[TC_IMGUI_NAME_LIMIT] = {};
    Area rect, work;
    int frame = 0, flags = 0;
    bool popup = false;
    uint64_t relocations = 0;
};
struct Intent {
    bool present = false;
    ImVec2 position, pivot;
    ImGuiCond condition = 0;
};
struct Cache {
    ImGuiContext *context = nullptr;
    int frame = 0;
    Intent intent;
    Window windows[TC_IMGUI_WINDOW_LIMIT];
    uint64_t relocations = 0;
};
thread_local Cache cache;
static_assert(sizeof(ImVec2) == 8 && std::is_trivially_copyable<Cache>::value,"pinned public API layout");
bool point(ImVec2 value) {
    return std::isfinite(value.x) && std::isfinite(value.y) &&
        std::fabs(value.x) <= 1000000 && std::fabs(value.y) <= 1000000;
}
bool valid(Area value) {
    return point(value.origin) && point(value.size) && value.size.x > 0 && value.size.y > 0 &&
        value.size.x <= 65536 && value.size.y <= 65536;
}
bool same(ImVec2 a, ImVec2 b) { return a.x == b.x && a.y == b.y; }
bool inside(Area rect, Area work) {
    return rect.origin.x >= work.origin.x && rect.origin.y >= work.origin.y &&
        rect.origin.x + rect.size.x <= work.origin.x + work.size.x &&
        rect.origin.y + rect.size.y <= work.origin.y + work.size.y;
}
Cache *state() {
    if (!api.enabled) return nullptr;
    ImGuiContext *context = api.context();
    if (!context) return nullptr;
    const int frame = api.frame();
    if (frame < 0) return nullptr;
    if (cache.context != context || frame < cache.frame) {
        std::memset(&cache,0,sizeof(cache));
        cache.context = context;
    }
    cache.frame = frame;
    return &cache;
}
const char *key(const char *name, size_t *length) {
    if (!name) return nullptr;
    const size_t count = strnlen(name,TC_IMGUI_NAME_LIMIT);
    if (count >= TC_IMGUI_NAME_LIMIT) return nullptr;
    // ImGui's ### suffix keeps a window identity when its displayed title changes.
    const char *chosen = name;
    for (size_t i = 0; i + 2 < count; ++i)
        if (name[i] == '#' && name[i+1] == '#' && name[i+2] == '#') chosen = name+i;
    *length = count;
    return chosen;
}
Window *find(Cache &value, const char *name) {
    for (auto &window : value.windows)
        if (window.used && std::strcmp(window.key,name) == 0) return &window;
    return nullptr;
}
Window *slot(Cache &value, const char *name) {
    if (Window *existing = find(value,name)) return existing;
    Window *oldest = &value.windows[0];
    for (auto &window : value.windows) {
        if (!window.used) return &window;
        if (window.frame < oldest->frame) oldest = &window;
    }
    return oldest;
}
bool prepare(Window *window, Area work, Intent intent, ImVec2 *target) {
    if (!window || !valid(window->rect) || !valid(work)) return false;
    const bool resized = !same(work.origin,window->work.origin) || !same(work.size,window->work.size);
    const bool initial = window->initialFit;
    window->initialFit = false;
    // The client can change window size inside Begin after a viewport change
    // (e.g. scale width/height by the new screen width). Fit the resulting
    // actual rectangle on subsequent frames, with a finite settling budget.
    // Once it fits, ordinary same-viewport user movement remains untouched.
    if (resized || initial) window->fitRemaining = 8;
    if (!window->fitRemaining) return false;
    --window->fitRemaining;
    Area wanted = window->rect;
    if (intent.present && (intent.condition == 0 || intent.condition == ImGuiCond_Always) &&
        point(intent.position) && point(intent.pivot)) {
        wanted.origin = ImVec2(intent.position.x-wanted.size.x*intent.pivot.x,
                               intent.position.y-wanted.size.y*intent.pivot.y);
        // Auto-layout that already supplied a valid new position wins.
        if (!valid(wanted) || inside(wanted,work)) return false;
    }
    if (inside(wanted,work)) return false;
    target->x = std::clamp(wanted.origin.x,work.origin.x,
                           work.origin.x+std::max(0.0f,work.size.x-wanted.size.x));
    target->y = std::clamp(wanted.origin.y,work.origin.y,
                           work.origin.y+std::max(0.0f,work.size.y-wanted.size.y));
    return !same(*target,wanted.origin);
}
void remember(Cache &value, const char *identity, const char *name, size_t length,
              Area rect, Area work, ImGuiWindowFlags flags, bool popup, bool moved) {
    if (!valid(rect) || !valid(work)) return;
    Window *window = slot(value,identity);
    const bool fresh = !window->used || std::strcmp(window->key,identity) != 0;
    const bool reopened = !fresh && value.frame-window->frame > 1;
    if (fresh) {
        *window = Window{};
        std::memcpy(window->key,identity,std::strlen(identity)+1);
        window->used = true;
    }
    if ((fresh || reopened) && !inside(rect,work)) window->initialFit = true;
    std::memset(window->name,0,sizeof(window->name));
    std::memcpy(window->name,name,length+1);
    window->rect = rect; window->work = work; window->frame = value.frame;
    window->flags = flags; window->popup = popup;
    if (inside(rect,work)) window->fitRemaining = 0;
    if (moved && window->relocations < UINT64_MAX) ++window->relocations;
}
bool begin(const char *name, bool *open, ImGuiWindowFlags flags, bool popup) {
    pthread_once(&once,resolve);
    Begin original = popup ? api.popup : api.begin;
    Cache *value = state();
    Intent intent;
    if (value) { intent = value->intent; value->intent.present = false; }
    const bool floating = popup || (flags & (ImGuiWindowFlags_NoMove|ImGuiWindowFlags_ChildWindow|
                                            ImGuiWindowFlags_Tooltip|ImGuiWindowFlags_ChildMenu)) == 0;
    size_t length = 0;
    // Fixed windows are observed for opt-in diagnostics but never repositioned.
    const char *identity = key(name,&length);
    ImGuiViewport *viewport = value && identity ? api.viewport() : nullptr;
    Area work;
    bool changed = false;
    ImVec2 target;
    if (viewport) {
        work = {viewport->WorkPos,viewport->WorkSize};
        if (floating && prepare(find(*value,identity),work,intent,&target)) {
            // Apply before Begin, preserving its clip/layout/input calculations.
            api.positionNext(target,ImGuiCond_Always,ImVec2(0,0));
            changed = true;
        }
    }
    const bool result = original(name,open,flags);
    // Ordinary Begin still creates a current window when collapsed/SkipItems;
    // BeginPopupModal(false) creates none. End/EndPopup remain the caller's job.
    if (value && identity && viewport && (!popup || result)) {
        const Area actual = {api.position(),api.size()};
        const bool moved = changed && same(actual.origin,target);
        if (moved && value->relocations < UINT64_MAX) ++value->relocations;
        remember(*value,identity,name,length,actual,work,flags,popup,moved);
    }
    return result;
}
} // namespace

TC_UI_EXPORT bool igBegin(const char *name, bool *open, ImGuiWindowFlags flags) {
    return begin(name,open,flags,false);
}
TC_UI_EXPORT bool igBeginPopupModal(const char *name, bool *open, ImGuiWindowFlags flags) {
    return begin(name,open,flags,true);
}
TC_UI_EXPORT void igSetNextWindowPos(ImVec2 position, ImGuiCond condition, ImVec2 pivot) {
    pthread_once(&once,resolve);
    api.setNext(position,condition,pivot);
    if (Cache *value = state()) value->intent = {true,position,pivot,condition};
}
TC_UI_EXPORT size_t TCImGuiCopyWindowSnapshot(TCImGuiWindowRecord *records, size_t capacity,
                                            int32_t *frame, uint64_t *relocations) {
    if (frame) *frame = cache.frame;
    if (relocations) *relocations = cache.relocations;
    if (!records || capacity > TC_IMGUI_WINDOW_LIMIT) return 0;
    size_t count = 0;
    for (const auto &window : cache.windows) {
        if (!window.used || count == capacity) continue;
        auto &record = records[count++];
        std::memset(&record,0,sizeof(record));
        std::memcpy(record.name,window.name,sizeof(record.name));
        record.x = window.rect.origin.x; record.y = window.rect.origin.y;
        record.width = window.rect.size.x; record.height = window.rect.size.y;
        record.work_x = window.work.origin.x; record.work_y = window.work.origin.y;
        record.work_width = window.work.size.x; record.work_height = window.work.size.y;
        record.frame = window.frame; record.flags = window.flags; record.popup = window.popup;
        record.relocations = window.relocations;
    }
    return count;
}
