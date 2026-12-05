// SPDX-License-Identifier: GPL-3.0-only
#ifndef TC_CONTROLS_BRIDGE_H
#define TC_CONTROLS_BRIDGE_H
#include "steam/SteamChunkBridge.h"
#include "converter/TCConverter.h"
void TCControlMouse(int button, int down);
void TCControlKey(int virtualKey, int down);
void TCControlMove(double x, double y);
void TCControlScroll(double x, double y);
void TCControlReset(void);
void TCControlMouseStatus(void);
void TCControlText(const char *utf8);
void TCPerformanceBegin(void);
void TCPerformanceEnd(void);
void TCReadLocalControlWhileStarting(void);
void TCWindowGeometryWriteStatus(void);
void TCImGuiWriteStatus(void);
void TCRenderWriteStatus(void);
int TCAudioProbeStart(void);
int TCAudioProbeStartCase(int selected);
int TCMemoryProbeWrite(void);
#endif
