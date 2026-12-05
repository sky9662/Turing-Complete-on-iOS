// Independent unsupported-version provider: only checks exact forwarding.
#include "imgui.h"
static int getters,begins,popups,nexts;
static bool *beginOpen,*popupOpen;
static int beginFlags,popupFlags,condition;
static ImVec2 position,pivot;
namespace ImGui {
const char *GetVersion() { return "unsupported fixture"; }
ImGuiContext *GetCurrentContext() { ++getters;return nullptr; }
int GetFrameCount() { ++getters;return 0; }
ImGuiViewport *GetMainViewport() { ++getters;return nullptr; }
ImVec2 GetWindowPos() { ++getters;return ImVec2(0,0); }
ImVec2 GetWindowSize() { ++getters;return ImVec2(0,0); }
void SetNextWindowPos(const ImVec2 &,ImGuiCond,const ImVec2 &) { ++getters; }
}
extern "C" bool igBegin(const char *,bool *open,ImGuiWindowFlags flags) {
    ++begins;beginOpen=open;beginFlags=flags;return false;
}
extern "C" bool igBeginPopupModal(const char *,bool *open,ImGuiWindowFlags flags) {
    ++popups;popupOpen=open;popupFlags=flags;return false;
}
extern "C" void igSetNextWindowPos(ImVec2 value,ImGuiCond cond,ImVec2 anchor) {
    ++nexts;position=value;condition=cond;pivot=anchor;
}
extern "C" int TCFixturePassThrough(bool *open) {
    return getters==0&&begins==1&&popups==1&&nexts==1&&beginOpen==open&&popupOpen==open&&
        beginFlags==37&&popupFlags==43&&position.x==123.25f&&position.y==456.5f&&
        condition==ImGuiCond_Once&&pivot.x==0.25f&&pivot.y==0.75f;
}
