#pragma once
#include "Settings.h"
#include "TrayRegistration.h"
#include "SettingsLauncher.h"
namespace tray {
inline NOTIFYICONDATAW icon{};
inline UINT taskbar{};
inline TrayRegistration registration;
inline HICON makeIcon() {
    HDC dc=CreateCompatibleDC(nullptr);
    BITMAPINFO info{};
    info.bmiHeader.biSize=sizeof(BITMAPINFOHEADER);
    info.bmiHeader.biWidth=32;info.bmiHeader.biHeight=-32;info.bmiHeader.biPlanes=1;info.bmiHeader.biBitCount=32;
    void* pixels{};
    auto image=CreateDIBSection(dc,&info,DIB_RGB_COLORS,&pixels,nullptr,0);
    if(!image || !dc || !pixels){if(image)DeleteObject(image);if(dc)DeleteDC(dc);return nullptr;}
    auto old=SelectObject(dc,image);
    RECT rect{0,0,32,32};
    auto bg=CreateSolidBrush(RGB(251,196,93));FillRect(dc,&rect,bg);DeleteObject(bg);
    auto font=CreateFontW(-30,0,0,0,FW_HEAVY,TRUE,FALSE,FALSE,DEFAULT_CHARSET,0,0,ANTIALIASED_QUALITY,0,L"Segoe UI");
    auto saved=SelectObject(dc,font);
    SetTextColor(dc,RGB(57,37,23));SetBkMode(dc,TRANSPARENT);
    DrawTextW(dc,L"R",1,&rect,DT_CENTER|DT_VCENTER|DT_SINGLELINE);
    GdiFlush();
    for(int i=0;i<1024;i++) static_cast<DWORD*>(pixels)[i]|=0xff000000;
    SelectObject(dc,saved);SelectObject(dc,old);DeleteObject(font);DeleteDC(dc);
    BYTE bits[128]{};
    auto mask=CreateBitmap(32,32,1,1,bits);
    ICONINFO ii{TRUE,0,0,mask,image};
    auto result=CreateIconIndirect(&ii);
    DeleteObject(mask);DeleteObject(image);
    return result;
}
inline void ensureIcon() {
    if(!icon.hIcon)icon.hIcon=makeIcon();
    if(icon.hIcon)registration.ensure([]{return Shell_NotifyIconW(NIM_ADD,&icon);},
                                      []{return Shell_NotifyIconW(NIM_MODIFY,&icon);});
}
inline LRESULT CALLBACK proc(HWND w,UINT msg,WPARAM wp,LPARAM lp) try {
    if(msg==taskbar && taskbar){registration.reset();ensureIcon();return 0;}
    if(msg==WM_TIMER && wp==1) { ensureIcon();expire();return 0; }
    if(msg==launcher::openSettings || (msg==WM_APP+1 && (lp==WM_LBUTTONUP || lp==WM_RBUTTONUP))) {
        static bool shown=false;
        if(shown){
            if(settings::window) {
                auto popup=GetLastActivePopup(settings::window);
                if(IsIconic(popup))ShowWindow(popup,SW_RESTORE);
                SetForegroundWindow(popup);
            }
            return 0;
        }
        shown=true;
        struct Reset { ~Reset(){shown=false;} } reset;
        SetForegroundWindow(w);
        UINT id=1;
        if(lp==WM_RBUTTONUP) {
            POINT pt{};GetCursorPos(&pt);
            auto menu=CreatePopupMenu();
            AppendMenuW(menu,MF_STRING,1,L"Retongue 设置…");
            AppendMenuW(menu,MF_STRING,2,L"交换输入和输出");
            AppendMenuW(menu,MF_SEPARATOR,0,nullptr);
            for(unsigned i=0;i<4;++i) AppendMenuW(menu,MF_STRING|(settings::current.scene==i?MF_CHECKED:0),10+i,settings::scenes[i]);
            id=TrackPopupMenu(menu,TPM_RETURNCMD|TPM_RIGHTBUTTON,pt.x,pt.y,0,w,nullptr);
            DestroyMenu(menu);
        }
        if(id==1) {
            auto draft=settings::current.styles;
            if(DialogBoxParamW(GetModuleHandleW(nullptr),MAKEINTRESOURCEW(200),nullptr,settings::dialog,
                            reinterpret_cast<LPARAM>(&draft))==-1)
                MessageBoxW(nullptr,L"无法打开设置，请重新安装 Retongue。",L"Retongue",MB_ICONERROR);
        }
        else if(id) {
            auto o=settings::current;
            if(id==2) {
                std::swap(o.from,o.to);
                settings::put(L"from",std::to_wstring(o.from));settings::put(L"to",std::to_wstring(o.to));
            } else if(id>=10 && id<14){o.scene=id-10;settings::put(L"scene",std::to_wstring(o.scene));}
            settings::apply(o);
        }
        return 0;
    }
    return DefWindowProcW(w,msg,wp,lp);
} catch(...){return 0;}
inline int run(HINSTANCE h){
    WNDCLASSW wc{};wc.lpfnWndProc=proc;wc.hInstance=h;wc.lpszClassName=launcher::windowClass;
    if(!RegisterClassW(&wc))return 7;
    HWND w=CreateWindowW(wc.lpszClassName,L"Retongue",WS_POPUP,0,0,0,0,nullptr,nullptr,h,nullptr);
    if(!w)return 8;
    taskbar=RegisterWindowMessageW(L"TaskbarCreated");
    icon.cbSize=sizeof(icon);icon.hWnd=w;icon.uID=1;icon.uFlags=NIF_ICON|NIF_TIP|NIF_MESSAGE;
    icon.uCallbackMessage=WM_APP+1;
    wcscpy_s(icon.szTip,L"Retongue · 点击打开设置");
    ensureIcon();
    SetTimer(w,1,5000,nullptr);
    MSG m{};
    while(GetMessageW(&m,nullptr,0,0)>0){TranslateMessage(&m);DispatchMessageW(&m);}
    Shell_NotifyIconW(NIM_DELETE,&icon);DestroyIcon(icon.hIcon);return 0;
}
}
