#pragma once
#include <commctrl.h>
#include <algorithm>
#include <cwchar>
#include <windowsx.h>

// The popup belongs to the TSF apartment. Never activate it or take keyboard focus.
class Panel {
    HWND window{};
    HFONT font{};
    wchar_t caption[384]{};
    struct Hit {int edge; ULONG action;};
    Hit hits[8]{};
    unsigned count{};
    int pad=10;
    UINT fontDpi{};
    SIZE content{};
    ULONG selected=0;
    using Action=void(*)(void*,ULONG);
    Action action{};
    void* target{};
    static LRESULT CALLBACK onMessage(HWND w,UINT msg,WPARAM wp,LPARAM lp,UINT_PTR,DWORD_PTR data) {
        auto& p=*reinterpret_cast<Panel*>(data);
        if(msg==WM_MOUSEACTIVATE)return MA_NOACTIVATE;
        if(msg==WM_PAINT){
            PAINTSTRUCT ps{};
            auto dc=BeginPaint(w,&ps);
            RECT r{};GetClientRect(w,&r);
            auto brush=CreateSolidBrush(RGB(49,37,31));FillRect(dc,&r,brush);DeleteObject(brush);
            SetBkMode(dc,TRANSPARENT);
            auto old=SelectObject(dc,p.font);
            for(unsigned i=0;i<p.count;++i){
                int left=i?p.hits[i-1].edge:p.pad;
                RECT part{left,0,p.hits[i].edge,r.bottom};
                bool highlight=p.hits[i].action && i==p.selected && p.hits[i].action!=VK_RETURN;
                if(highlight){
                    auto gold=CreateSolidBrush(RGB(250,198,99));
                    RECT bg{left-p.pad/2,4,part.right-p.pad/2,r.bottom-4};
                    FillRect(dc,&bg,gold); DeleteObject(gold);
                }
                int saved=SaveDC(dc);IntersectClipRect(dc,part.left,0,part.right,r.bottom);
                SetTextColor(dc,highlight?RGB(46,31,19):RGB(255,235,205));
                RECT text{p.pad,0,r.right-p.pad,r.bottom};
                DrawTextW(dc,p.caption,-1,&text,DT_SINGLELINE|DT_VCENTER|DT_END_ELLIPSIS|DT_NOPREFIX);
                RestoreDC(dc,saved);
            }
            SelectObject(dc,old);EndPaint(w,&ps);return 0;
        }
        if(msg==WM_TIMER && wp==2 && p.action){
            KillTimer(w,2);
            p.action(p.target,refreshLayout);return 0;
        }
        if(msg==WM_TIMER && wp==1 && p.action){
            p.action(p.target,260);return 0;
        }
        if(msg==WM_LBUTTONUP){
            for(unsigned i=0;i<p.count;++i) if(GET_X_LPARAM(lp)<p.hits[i].edge){
                if(p.action && p.hits[i].action) p.action(p.target,p.hits[i].action);
                break;
            }
            return 0;
        }
        return DefSubclassProc(w,msg,wp,lp);
    }
public:
    static constexpr ULONG refreshLayout=0xffffu;
    void close(){
        if(window){
            KillTimer(window,1);
            KillTimer(window,2);
            RemovePropW(window,L"Retongue.Candidates");
            RemoveWindowSubclass(window,onMessage,1);
            DestroyWindow(window);window=nullptr;
        }
        if(font){DeleteObject(font);font=nullptr;}
        SecureZeroMemory(caption,sizeof(caption));
    }
    ~Panel(){close();}
    void show(HWND host,RECT anchor,const wchar_t* line,ULONG flags,Action fn,void* source) {
        action=fn;target=source;selected=flags>>4;
        if(!window) {
            window=CreateWindowExW(WS_EX_TOOLWINDOW|WS_EX_NOACTIVATE|WS_EX_TOPMOST,L"STATIC",L"",
                WS_POPUP|WS_BORDER|SS_NOTIFY,0,0,1,1,nullptr,nullptr,GetModuleHandleW(nullptr),nullptr);
            if(!window || !SetWindowSubclass(window,onMessage,1,reinterpret_cast<DWORD_PTR>(this))){close();return;}
            SetPropW(window,L"Retongue.Candidates",reinterpret_cast<HANDLE>(static_cast<ULONG_PTR>(1)));
        }
        UINT dpi=host?GetDpiForWindow(host):96;
        if(!dpi)dpi=96;
        if(!font || dpi!=fontDpi) {
            if(font)DeleteObject(font);
            fontDpi=dpi;
            pad=MulDiv(10,static_cast<int>(dpi),96);
            font=CreateFontW(-MulDiv(16,static_cast<int>(dpi),96),0,0,0,FW_SEMIBOLD,FALSE,FALSE,FALSE,
                DEFAULT_CHARSET,0,0,CLEARTYPE_QUALITY,0,L"Microsoft YaHei UI");
        }
        wcsncpy_s(caption,line,_TRUNCATE);
        auto dc=GetDC(window);auto old=SelectObject(dc,font);
        SIZE size{};
        count=0;
        const wchar_t* start=caption;
        do {
            const wchar_t* next=(flags&4)?wcsstr(start,L"    "):nullptr;
            if(next)next+=4;
            int n=static_cast<int>(next?next-caption:wcslen(caption));
            GetTextExtentPoint32W(dc,caption,n,&size);
            ULONG key=0;
            if(flags&4) key=(*start=='T')?9u:static_cast<ULONG>(*start);
            else if(flags&8) key=VK_RETURN;
            hits[count++]={pad+size.cx,key};
            start=next;
        } while(start && *start && count<8);
        SelectObject(dc,old);ReleaseDC(window,dc);
        content=size;
        moveTo(anchor);
        InvalidateRect(window,nullptr,FALSE);
        if(flags&1) SetTimer(window,1,100,nullptr); else KillTimer(window,1);
        SetTimer(window,2,55,nullptr);
    }
    void moveTo(RECT anchor) {
        if(!window)return;
        if(anchor.bottom<=anchor.top){ShowWindow(window,SW_HIDE);return;}
        MONITORINFO mi{};mi.cbSize=sizeof(mi);
        GetMonitorInfoW(MonitorFromRect(&anchor,MONITOR_DEFAULTTONEAREST),&mi);
        auto bounds=mi.rcWork;
        int width=std::min<int>(content.cx+pad*2+2,static_cast<int>(bounds.right-bounds.left));
        int height=content.cy+2*pad;
        int x=std::max<int>(bounds.left,std::min<int>(anchor.left,bounds.right-width));
        int y=anchor.bottom+4;
        if(y+height>bounds.bottom)y=anchor.top-height-4;
        y=std::max<int>(bounds.top,std::min<int>(y,bounds.bottom-height));
        SetWindowPos(window,HWND_TOPMOST,x,y,width,height,SWP_NOACTIVATE|SWP_SHOWWINDOW);
    }
};
