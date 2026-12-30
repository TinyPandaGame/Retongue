#pragma once
#include "Task.h"

namespace launcher {
constexpr auto windowClass=L"Retongue.Tray.004";
constexpr UINT openSettings=WM_APP+19;
constexpr auto arguments=L"/settings";

inline bool notify(const wchar_t* server) {
    HWND target=FindWindowW(windowClass,L"Retongue");
    DWORD pid{};
    if (!target || !GetWindowThreadProcessId(target,&pid)) return false;
    HANDLE process=OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION,FALSE,pid);
    if (!process) return false;
    wchar_t image[MAX_PATH]{};
    DWORD length=MAX_PATH;
    bool ours=QueryFullProcessImageNameW(process,0,image,&length) && !_wcsicmp(image,server);
    CloseHandle(process);
    if(!ours)return false;
    AllowSetForegroundWindow(pid);
    return PostMessageW(target,openSettings,0,0)!=FALSE;
}

// Keep the interactive desktop task as the only owner of the input server.
inline bool show(const wchar_t* server) {
    if (notify(server)) return true;
    if (startup::startExisting()) {
        for(int i=0;i<60;++i) {
            Sleep(100);
            if(notify(server)) return true;
        }
    }
    MessageBoxW(nullptr,L"未能打开 Retongue 设置。请稍后在开始菜单重试。若仍无法打开，请重新运行安装包修复。",
                L"Retongue",MB_ICONWARNING);
    return false;
}
}
