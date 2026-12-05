// Real upstream frames and mouse input across a shared-library API boundary.
// No AppKit/UIKit, renderer, accounts, game data or fabricated completion state.
#include "imgui.h"
#include "imgui_modal_status.h"
#include <cassert>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <dlfcn.h>
#include <initializer_list>
extern "C" int TCFixtureLegacyQueries();
using Begin=bool (*)(const char *,bool *,ImGuiWindowFlags);
using SetNext=void (*)(ImVec2,ImGuiCond,ImVec2);
using Snapshot=size_t (*)(TCImGuiWindowRecord *,size_t,int32_t *,uint64_t *);
struct Functions { Begin begin,popup;SetNext next;Snapshot snapshot; };
static unsigned checks;
static void check(bool value) { assert(value);++checks; }
static bool inside(ImVec2 p,ImVec2 s) { return p.x>=0&&p.y>=0&&p.x+s.x<=2778&&p.y+s.y<=1284; }
static void context() {
    ImGui::CreateContext();
    auto &io=ImGui::GetIO();io.IniFilename=nullptr;io.DeltaTime=1.0f/60;
    unsigned char *pixels=nullptr;int w=0,h=0;io.Fonts->GetTexDataAsRGBA32(&pixels,&w,&h);
    check(pixels&&w>0&&h>0);
}
struct Result { ImVec2 position,size;bool clicked,open; };
static Result simulate(const Functions &fn,bool popup,bool adaptive,bool noMove=false) {
    context();
    bool open=true,clicked=false;ImVec2 last(400,1700),center;
    const char *name=popup?"Popup###fixture":"Movable###fixture";
    Result result={};
    for(int frame=0;frame<7;++frame) {
        auto &io=ImGui::GetIO();io.DisplaySize=frame<3?ImVec2(1284,2778):ImVec2(2778,1284);
        if(frame==4){io.AddMousePosEvent(center.x,center.y);io.AddMouseButtonEvent(0,true);}
        if(frame==5)io.AddMouseButtonEvent(0,false);
        ImGui::NewFrame();
        if(popup&&frame==0)ImGui::OpenPopup(name);
        // Like a client remembering its own rectangle, submit the previous
        // actual position each frame. The repaired position must remain stable.
        if(adaptive)fn.next(last,ImGuiCond_Always,ImVec2(0,0));
        else ImGui::SetNextWindowPos(last,ImGuiCond_Always,ImVec2(0,0));
        ImGui::SetNextWindowSize(ImVec2(500,300),ImGuiCond_Always);
        const auto flags=ImGuiWindowFlags_NoSavedSettings|(noMove?ImGuiWindowFlags_NoMove:0);
        bool visible;
        if(adaptive)visible=(popup?fn.popup:fn.begin)(name,popup?&open:nullptr,flags);
        else visible=popup?ImGui::BeginPopupModal(name,&open,flags):ImGui::Begin(name,nullptr,flags);
        if(visible) {
            ImGui::Dummy(ImVec2(420,180));
            clicked=ImGui::Button("Unchanged control")||clicked;
            if(frame==3){auto lo=ImGui::GetItemRectMin(),hi=ImGui::GetItemRectMax();center=ImVec2((lo.x+hi.x)/2,(lo.y+hi.y)/2);}
        }
        if(!popup||visible) {
            last=ImGui::GetWindowPos();result={last,ImGui::GetWindowSize(),clicked,open};
            if(popup)ImGui::EndPopup();else ImGui::End();
        }
        ImGui::Render();
    }
    ImGui::DestroyContext();return result;
}
static void autoLayout(const Functions &fn) {
    context();
    for(int frame=0;frame<5;++frame) {
        ImGui::GetIO().DisplaySize=frame<3?ImVec2(1284,2778):ImVec2(2778,1284);
        ImGui::NewFrame();
        ImVec2 wanted=frame<3?ImVec2(1000,2200):ImVec2(2400,50);
        fn.next(wanted,ImGuiCond_Always,ImVec2(0,0));
        ImGui::SetNextWindowSize(ImVec2(200,300),ImGuiCond_Always);
        fn.begin("Auto layout",nullptr,ImGuiWindowFlags_NoSavedSettings);
        auto actual=ImGui::GetWindowPos();check(actual.x==wanted.x&&actual.y==wanted.y);
        ImGui::End();ImGui::Render();
    }
    TCImGuiWindowRecord records[TC_IMGUI_WINDOW_LIMIT];int32_t frame;uint64_t moved;
    check(fn.snapshot(records,TC_IMGUI_WINDOW_LIMIT,&frame,&moved)==1&&moved==0);
    ImGui::DestroyContext();
}
static void capacity(const Functions &fn) {
    context();ImGui::GetIO().DisplaySize=ImVec2(2778,1284);ImGui::NewFrame();
    for(int i=0;i<40;++i) {
        char name[32];std::snprintf(name,sizeof(name),"Independent %d",i);
        fn.next(ImVec2(100,100),ImGuiCond_Always,ImVec2(0,0));
        ImGui::SetNextWindowSize(ImVec2(200,200),ImGuiCond_Always);
        fn.begin(name,nullptr,ImGuiWindowFlags_NoSavedSettings);ImGui::End();
    }
    ImGui::Render();
    TCImGuiWindowRecord records[TC_IMGUI_WINDOW_LIMIT];
    check(fn.snapshot(records,TC_IMGUI_WINDOW_LIMIT,nullptr,nullptr)==TC_IMGUI_WINDOW_LIMIT);
    check(fn.snapshot(records,TC_IMGUI_WINDOW_LIMIT+1,nullptr,nullptr)==0);
    check(fn.snapshot(records,1,nullptr,nullptr)==1);
    ImGui::DestroyContext();
}
static void stableIdentityAndUserPosition(const Functions &fn) {
    context();
    for(int frame=0;frame<6;++frame) {
        ImGui::GetIO().DisplaySize=frame<3?ImVec2(1284,2778):ImVec2(2778,1284);
        ImGui::NewFrame();
        const ImVec2 wanted=frame<3?ImVec2(400,1700):ImVec2(200,50);
        fn.next(wanted,ImGuiCond_Always,ImVec2(0,0));
        ImGui::SetNextWindowSize(ImVec2(500,300),ImGuiCond_Always);
        // The title changes while ImGui's ### identity stays the same.
        fn.begin(frame<3?"Before###stable":"After###stable",nullptr,ImGuiWindowFlags_NoSavedSettings);
        auto actual=ImGui::GetWindowPos();check(actual.x==wanted.x&&actual.y==wanted.y);
        ImGui::End();ImGui::Render();
    }
    TCImGuiWindowRecord records[TC_IMGUI_WINDOW_LIMIT];uint64_t moved=1;
    check(fn.snapshot(records,TC_IMGUI_WINDOW_LIMIT,nullptr,&moved)==1&&moved==0);
    check(std::strcmp(records[0].name,"After###stable")==0);
    // An intentional position on an unchanged viewport remains under caller
    // control, including a partially offscreen position after a user drag.
    ImGui::GetIO().DisplaySize=ImVec2(2778,1284);ImGui::NewFrame();
    fn.next(ImVec2(-100,80),ImGuiCond_Always,ImVec2(0,0));
    fn.begin("After###stable",nullptr,ImGuiWindowFlags_NoSavedSettings);
    check(ImGui::GetWindowPos().x==-100);ImGui::End();ImGui::Render();
    ImGui::DestroyContext();
}
static void viewportScaledClient(const Functions &fn) {
    context();ImVec2 last(107,409),center;bool clicked=false;
    for(int frame=0;frame<9;++frame) {
        auto &io=ImGui::GetIO();io.DisplaySize=frame<3?ImVec2(428,926):ImVec2(926,428);
        if(frame==6){io.AddMousePosEvent(center.x,center.y);io.AddMouseButtonEvent(0,true);}
        if(frame==7)io.AddMouseButtonEvent(0,false);
        ImGui::NewFrame();
        if(frame==3)last.x=190;
        fn.next(last,ImGuiCond_Always,ImVec2(0,0));
        const ImVec2 size=frame<3?ImVec2(214,107):ImVec2(463,231);
        ImGui::SetNextWindowSize(size,ImGuiCond_Always);
        fn.begin("Client-scaled dialogue",nullptr,ImGuiWindowFlags_NoSavedSettings);
        last=ImGui::GetWindowPos();auto actual=ImGui::GetWindowSize();
        check(actual.x==size.x&&actual.y==size.y);
        if(frame>=4)check(last.x>=0&&last.y>=0&&last.x+actual.x<=926&&last.y+actual.y<=428);
        clicked=ImGui::Button("Continue")||clicked;
        if(frame==5){auto lo=ImGui::GetItemRectMin(),hi=ImGui::GetItemRectMax();center=ImVec2((lo.x+hi.x)/2,(lo.y+hi.y)/2);}
        ImGui::End();ImGui::Render();
    }
    check(clicked);
    TCImGuiWindowRecord records[TC_IMGUI_WINDOW_LIMIT];uint64_t moves=0;
    check(fn.snapshot(records,TC_IMGUI_WINDOW_LIMIT,nullptr,&moves)==1&&moves>0);
    ImGui::DestroyContext();
}
int main(int argc,char **argv) {
    check(argc==3||argc==4);
    check(setenv("TCI_IMGUI_TEST_LIBRARY",argv[1],1)==0);
    void *provider=dlopen(argv[1],RTLD_NOW|RTLD_LOCAL);check(provider!=nullptr);
    void *adapter=dlopen(argv[2],RTLD_NOW|RTLD_LOCAL);if(!adapter){std::fputs(dlerror(),stderr);return 2;}
    Functions fn={reinterpret_cast<Begin>(dlsym(adapter,"igBegin")),
        reinterpret_cast<Begin>(dlsym(adapter,"igBeginPopupModal")),
        reinterpret_cast<SetNext>(dlsym(adapter,"igSetNextWindowPos")),
        reinterpret_cast<Snapshot>(dlsym(adapter,"TCImGuiCopyWindowSnapshot"))};
    check(fn.begin&&fn.popup&&fn.next&&fn.snapshot);
    if(argc==4) {
        check(std::strcmp(argv[3],"passthrough")==0);
        bool open=true;
        check(!fn.begin("Unknown",&open,37));
        check(!fn.popup("Unknown popup",&open,43));
        fn.next(ImVec2(123.25f,456.5f),ImGuiCond_Once,ImVec2(0.25f,0.75f));
        auto probe=reinterpret_cast<int (*)(bool *)>(dlsym(provider,"TCFixturePassThrough"));
        check(probe&&probe(&open)&&open);
        TCImGuiWindowRecord records[TC_IMGUI_WINDOW_LIMIT];
        check(fn.snapshot(records,TC_IMGUI_WINDOW_LIMIT,nullptr,nullptr)==0);
        std::printf("ImGui unsupported version: exact return/open/flags/vector forwarding; no layout getter or position override PASS\n");
        return 0;
    }
    check(TCFixtureLegacyQueries()==0);
    for(bool popup:{false,true}) {
        auto baseline=simulate(fn,popup,false),fixed=simulate(fn,popup,true);
        check(!inside(baseline.position,baseline.size));
        check(inside(fixed.position,fixed.size)&&fixed.clicked&&fixed.open);
        check(fixed.size.x==baseline.size.x&&fixed.size.y==baseline.size.y);
        TCImGuiWindowRecord records[TC_IMGUI_WINDOW_LIMIT];uint64_t moved=0;
        check(fn.snapshot(records,TC_IMGUI_WINDOW_LIMIT,nullptr,&moved)==1&&moved>=1);
        check(records[0].popup==int(popup));
    }
    auto unchanged=simulate(fn,false,true,true);
    check(!inside(unchanged.position,unchanged.size));
    TCImGuiWindowRecord records[TC_IMGUI_WINDOW_LIMIT];
    uint64_t fixedMoves=1;
    check(fn.snapshot(records,TC_IMGUI_WINDOW_LIMIT,nullptr,&fixedMoves)==1&&fixedMoves==0);
    check((records[0].flags&ImGuiWindowFlags_NoMove)!=0);
    autoLayout(fn);stableIdentityAndUserPosition(fn);viewportScaledClient(fn);capacity(fn);
    check(TCFixtureLegacyQueries()==0);
    std::printf("ImGui API adapter: %u actual shared-ABI, regular/NULL-open and popup viewport, mouse, intent, fixed-window and bounded-cache checks PASS\n",checks);
}
