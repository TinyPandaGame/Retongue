#pragma once
#define IDI_RETONGUE 101
#ifndef RC_INVOKED
#include <initializer_list>
namespace brand {
inline HICON icon(int size) {
    return static_cast<HICON>(LoadImageW(GetModuleHandleW(nullptr),MAKEINTRESOURCEW(IDI_RETONGUE),
                                          IMAGE_ICON,size,size,LR_DEFAULTCOLOR));
}
inline void windowIcons(HWND w,UINT dpi) {
    for(int kind:{ICON_SMALL,ICON_BIG}) {
        auto next=icon(GetSystemMetricsForDpi(kind==ICON_SMALL?SM_CXSMICON:SM_CXICON,dpi));
        auto old=reinterpret_cast<HICON>(SendMessageW(w,WM_SETICON,kind,reinterpret_cast<LPARAM>(next)));
        if(old)DestroyIcon(old);
    }
}
inline void release(HWND w) {
    for(int kind:{ICON_SMALL,ICON_BIG}) {
        auto old=reinterpret_cast<HICON>(SendMessageW(w,WM_SETICON,kind,0));
        if(old)DestroyIcon(old);
    }
}
}
#endif
