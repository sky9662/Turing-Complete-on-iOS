// Independent provider built from pinned MIT upstream; no commercial input.
#include "imgui.h"
static int legacyQueries;
extern "C" bool igBegin(const char *name,bool *open,ImGuiWindowFlags flags) {
    return ImGui::Begin(name,open,flags);
}
extern "C" bool igBeginPopupModal(const char *name,bool *open,ImGuiWindowFlags flags) {
    return ImGui::BeginPopupModal(name,open,flags);
}
extern "C" void igSetNextWindowPos(ImVec2 position,ImGuiCond condition,ImVec2 pivot) {
    ImGui::SetNextWindowPos(position,condition,pivot);
}
// Deliberately expose an old output-pointer C binding. The adapter must query
// the exact public C++ API instead of assuming the current cimgui header ABI.
extern "C" void igGetWindowPos(ImVec2 *output) { ++legacyQueries; *output=ImGui::GetWindowPos(); }
extern "C" void igGetWindowSize(ImVec2 *output) { ++legacyQueries; *output=ImGui::GetWindowSize(); }
extern "C" int TCFixtureLegacyQueries() { return legacyQueries; }
