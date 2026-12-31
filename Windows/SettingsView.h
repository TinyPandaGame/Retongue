#pragma once
#include <commctrl.h>
#include <new>
#include "Brand.h"

namespace settings::view {
constexpr auto property=L"Retongue.View";
struct Palette {
    COLORREF canvas=RGB(246,244,242),paper=RGB(255,255,255),line=RGB(221,215,210),edge=RGB(207,199,193);
    COLORREF ink=RGB(43,33,28),muted=RGB(107,95,88),primary=RGB(70,40,25),onPrimary=RGB(255,255,255);
    COLORREF chosen=RGB(255,241,214),accent=RGB(217,138,20),link=RGB(138,75,18),green=RGB(46,139,87);
    COLORREF onChosen=ink;
    explicit Palette(bool contrast=false) {
        if(!contrast)return;
        canvas=GetSysColor(COLOR_BTNFACE);
        paper=GetSysColor(COLOR_WINDOW);
        ink=muted=edge=line=GetSysColor(COLOR_WINDOWTEXT);
        primary=chosen=accent=green=GetSysColor(COLOR_HIGHLIGHT);
        onPrimary=onChosen=GetSysColor(COLOR_HIGHLIGHTTEXT);
        link=GetSysColor(COLOR_HOTLIGHT);
    }
};
inline bool contrastEnabled() {
    HIGHCONTRASTW hc{sizeof(hc),0,nullptr};
    return SystemParametersInfoW(SPI_GETHIGHCONTRAST,sizeof(hc),&hc,0) && (hc.dwFlags&HCF_HIGHCONTRASTON);
}
struct View {
    bool editor=false,custom=false,contrast=false;
    int dpi=0,statusLeft=0;
    Palette colors;
    HFONT body{},title{},logo{},captionFont{},symbols{};
    HICON mark{};
    int px(int n) const {return MulDiv(n,dpi,96);}
    RECT rect(int x,int y,int width,int height) const {
        return {px(x),px(y),px(x+width),px(y+height)};
    }
    HFONT font(int size,int weight=FW_NORMAL,LPCWSTR family=L"Microsoft YaHei UI")const {
        return CreateFontW(-px(size),0,0,0,weight,FALSE,FALSE,FALSE,DEFAULT_CHARSET,
                           OUT_DEFAULT_PRECIS,CLIP_DEFAULT_PRECIS,CLEARTYPE_QUALITY,DEFAULT_PITCH,family);
    }
    void release() {
        for(auto f:{body,title,logo,captionFont,symbols})if(f)DeleteObject(f);
        if(mark)DestroyIcon(mark);
    }
    ~View(){release();}
};
inline View* state(HWND w){return static_cast<View*>(GetPropW(w,property));}
inline bool sameLanguage(HWND w) {
    return SendDlgItemMessageW(w,201,CB_GETCURSEL,0,0)==SendDlgItemMessageW(w,202,CB_GETCURSEL,0,0);
}
inline void status(HWND w) {
    const bool filled=GetWindowTextLengthW(GetDlgItem(w,210))>0;
    SetDlgItemTextW(w,220,IsDlgButtonChecked(w,216)!=BST_CHECKED?L"翻译已关闭，仅打字":
        sameLanguage(w)?L"输入和输出语言相同，仅打字":filled?L"已填写 API key":L"未填 API key，只能离线打字");
    if(auto v=state(w)) {
        wchar_t text[80]{};
        int len=GetDlgItemTextW(w,220,text,80);
        SIZE extent{};
        HDC dc=GetDC(w);
        auto old=SelectObject(dc,v->captionFont);
        GetTextExtentPoint32W(dc,text,len,&extent);
        SelectObject(dc,old);
        ReleaseDC(w,dc);
        v->statusLeft=v->px(580)-extent.cx-v->px(2);
        SetWindowPos(GetDlgItem(w,220),nullptr,v->statusLeft,v->px(22),extent.cx+v->px(2),v->px(22),
                     SWP_NOZORDER|SWP_NOACTIVATE);
        RECT header=v->rect(220,10,360,46);
        InvalidateRect(w,&header,TRUE);
    }
}

// Size the outer frame for the destination monitor. Keep the top edge stable
// on provider changes and move up only if the extra row needs more space.
inline void layout(HWND w,int dpi,bool contrast,const RECT* suggested=nullptr) {
    auto& v=*state(w);
    bool initial=!v.dpi;
    v.contrast=contrast;
    v.colors=Palette(contrast);
    if(dpi!=v.dpi) {
        v.dpi=dpi;
        v.release();
        v.body=v.font(14);v.title=v.font(15,FW_SEMIBOLD);v.logo=v.font(20,FW_SEMIBOLD);
        v.captionFont=v.font(12);v.symbols=v.font(17,FW_NORMAL,L"Segoe MDL2 Assets");
        v.mark=brand::icon(v.px(36));
        brand::windowIcons(w,dpi);
    }
    int extra=v.custom?20:0;
    RECT outer=v.editor?v.rect(0,0,480,358):v.rect(0,0,600,578+extra);
    AdjustWindowRectExForDpi(&outer,static_cast<DWORD>(GetWindowLongPtrW(w,GWL_STYLE)),FALSE,
                             static_cast<DWORD>(GetWindowLongPtrW(w,GWL_EXSTYLE)),dpi);
    RECT pos{};
    GetWindowRect(w,&pos);
    if(suggested)pos=*suggested;
    MONITORINFO info{};
    info.cbSize=sizeof(info);
    GetMonitorInfoW(MonitorFromRect(&pos,MONITOR_DEFAULTTONEAREST),&info);
    auto area=info.rcWork;
    LONG width=outer.right-outer.left,height=outer.bottom-outer.top;
    if(initial){
        pos.left=(area.left+area.right-width)/2;
        pos.top=(area.top+area.bottom-height)/2;
    }
    SetWindowPos(w,nullptr,std::max(area.left,std::min(pos.left,area.right-width)),
        std::max(area.top,std::min(pos.top,area.bottom-height)),width,height,SWP_NOZORDER|SWP_NOACTIVATE);
    auto place=[&](int id,int x,int y,int cx,int cy,HFONT font=nullptr) {
        auto child=GetDlgItem(w,id);
        SendMessageW(child,WM_SETFONT,reinterpret_cast<WPARAM>(font?font:v.body),FALSE);
        auto r=v.rect(x,y,cx,cy);
        SetWindowPos(child,nullptr,r.left,r.top,r.right-r.left,r.bottom-r.top,SWP_NOZORDER|SWP_NOACTIVATE);
    };
    auto combo=[&](int id,int x,int y,int cx) {
        place(id,x,y,cx,240);
        auto child=GetDlgItem(w,id);
        RECT r{};
        GetWindowRect(child,&r);
        auto item=SendMessageW(child,CB_GETITEMHEIGHT,static_cast<WPARAM>(-1),0);
        SendMessageW(child,CB_SETITEMHEIGHT,static_cast<WPARAM>(-1),item+v.px(34)-(r.bottom-r.top));
    };
    if(v.editor) {
        place(304,36,28,276,24,v.title);place(303,322,31,122,20,v.captionFont);
        place(305,36,58,408,20,v.captionFont);place(301,46,96,390,132);
        place(306,36,246,408,20,v.captionFont);place(307,36,268,408,20,v.captionFont);
        place(302,20,306,110,34);place(IDCANCEL,266,306,86,34);place(IDOK,362,306,98,34);
    } else {
        place(219,68,16,124,32,v.logo);place(216,196,15,124,34);
        place(220,330,22,250,22,v.captionFont);status(w);
        place(221,36,82,76,24,v.title);
        combo(201,112,76,200);place(203,319,76,38,34);combo(202,364,76,200);
        place(222,36,150,220,24,v.title);place(212,456,144,108,34);
        int x=36;
        for(int id:{204,213,214,215}) {place(id,x,180,126,36);x+=134;}
        place(224,36,226,528,20,v.captionFont);
        place(225,36,284,300,24,v.title);place(226,36,319,76,22);
        combo(206,112,312,v.custom?302:452);combo(207,424,312,140);
        ShowWindow(GetDlgItem(w,207),v.custom?SW_SHOWNA:SW_HIDE);
        auto address=GetDlgItem(w,208);
        SetWindowLongPtrW(address,GWL_STYLE,(GetWindowLongPtrW(address,GWL_STYLE)&~WS_TABSTOP)|(v.custom?WS_TABSTOP:0));
        if(v.custom)place(208,122,363,432,21);
        else place(208,112,351,452,19,v.captionFont);
        place(227,36,385+extra,76,22);combo(209,112,378+extra,302);
        place(205,424,378+extra,140,34);
        place(228,36,429+extra,76,22);place(210,122,429+extra,388,21);
        place(211,530,422+extra,34,34);
        place(229,62,474+extra,502,19,v.captionFont);place(230,62,493+extra,502,19,v.captionFont);
        place(231,20,541+extra,316,22,v.captionFont);
        place(IDCANCEL,368,534+extra,86,34);place(IDOK,464,534+extra,116,34);
    }
    RedrawWindow(w,nullptr,nullptr,RDW_ERASE|RDW_INVALIDATE|RDW_ALLCHILDREN);
}
inline void addressLayout(HWND w,bool custom) {
    auto v=state(w);
    if(v && v->custom!=custom) {
        v->custom=custom;
        layout(w,v->dpi,v->contrast);
    }
}

inline void rounded(HDC dc,RECT r,COLORREF fill,COLORREF edge,int radius,int stroke=1) {
    auto pen=CreatePen(PS_SOLID,stroke,edge);
    auto oldPen=SelectObject(dc,pen);
    auto oldBrush=SelectObject(dc,GetStockObject(DC_BRUSH));
    SetDCBrushColor(dc,fill);
    if(stroke>1)InflateRect(&r,-stroke/2,-stroke/2);
    RoundRect(dc,r.left,r.top,r.right,r.bottom,2*radius,2*radius);
    SelectObject(dc,oldBrush);SelectObject(dc,oldPen);DeleteObject(pen);
}
inline void label(HDC dc,HFONT font,LPCWSTR text,RECT r,COLORREF color,UINT align=DT_CENTER) {
    auto old=SelectObject(dc,font);
    SetTextColor(dc,color);SetBkMode(dc,TRANSPARENT);
    DrawTextW(dc,text,-1,&r,align|DT_SINGLELINE|DT_VCENTER|DT_NOPREFIX);
    SelectObject(dc,old);
}
inline void background(HWND w,HDC dc,const View& v) {
    int saved=SaveDC(dc);
    const auto& c=v.colors;
    RECT client{};
    GetClientRect(w,&client);
    SetDCBrushColor(dc,c.canvas);
    FillRect(dc,&client,static_cast<HBRUSH>(GetStockObject(DC_BRUSH)));
    auto card=[&](RECT r){rounded(dc,r,c.paper,c.line,v.px(8),v.px(1));};
    auto input=[&](RECT r,int id) {
        bool focus=GetFocus()==GetDlgItem(w,id);
        rounded(dc,r,c.paper,focus?c.primary:c.edge,v.px(6),v.px(focus?2:1));
    };
    if(v.editor) {
        card(v.rect(20,16,440,280));
        input(v.rect(36,86,408,152),301);
    } else {
        int extra=v.custom?20:0;
        card(v.rect(20,64,560,62));card(v.rect(20,138,560,122));card(v.rect(20,272,560,252+extra));
        DrawIconEx(dc,v.px(20),v.px(14),v.mark,v.px(36),v.px(36),0,nullptr,DI_NORMAL);
        int left=v.statusLeft-v.px(14);
        RECT dot{left,v.px(27),left+v.px(8),v.px(35)};
        auto color=IsDlgButtonChecked(w,216)!=BST_CHECKED || sameLanguage(w)?c.muted:
            GetWindowTextLengthW(GetDlgItem(w,210))?c.green:c.accent;
        rounded(dc,dot,color,color,v.px(4));
        if(v.custom)input(v.rect(112,356,452,34),208);
        input(v.rect(112,422+extra,408,34),210);
        auto rule=v.rect(36,466+extra,528,1);
        SetDCBrushColor(dc,c.line);
        FillRect(dc,&rule,static_cast<HBRUSH>(GetStockObject(DC_BRUSH)));
        label(dc,v.symbols,L"\xE72E",v.rect(36,473+extra,20,22),c.muted);
    }
    RestoreDC(dc,saved);
}
inline void button(HWND w,NMCUSTOMDRAW& draw,const View& v) {
    auto dc=draw.hdc;
    auto r=draw.rc;
    int saved=SaveDC(dc);
    auto child=draw.hdr.hwndFrom;
    auto id=GetDlgCtrlID(child);
    auto& c=v.colors;
    bool scene=id==204 || (id>=213 && id<=215);
    bool checked=SendMessageW(child,BM_GETCHECK,0,0)==BST_CHECKED;
    bool active=(draw.uItemState&(CDIS_HOT|CDIS_SELECTED))!=0;
    bool focused=GetFocus()==child;
    bool enabled=IsWindowEnabled(child)!=FALSE;
    auto surface=(id==IDOK || id==IDCANCEL || id==302 || id==216)?c.canvas:c.paper;
    SetDCBrushColor(dc,surface);
    FillRect(dc,&r,static_cast<HBRUSH>(GetStockObject(DC_BRUSH)));
    wchar_t text[64]{};
    GetWindowTextW(child,text,64);
    auto fg=c.ink;
    if(id==205 || id==216) {
        auto track=v.rect(4,7,36,20);
        auto color=checked?c.primary:(active?c.ink:c.muted);
        rounded(dc,track,checked?color:c.paper,color,v.px(10));
        auto knob=v.rect(checked?23:9,11,12,12);
        auto thumb=checked?c.onPrimary:color;
        rounded(dc,knob,thumb,thumb,v.px(6));
        RECT caption=r;caption.left=v.px(48);
        label(dc,v.body,text,caption,fg,DT_LEFT);
    } else {
        bool primary=id==IDOK;
        bool selected=scene && checked;
        bool flat=id==212 || id==203;
        auto fill=primary?c.primary:selected?c.chosen:flat?surface:c.paper;
        auto edge=selected?c.accent:primary?c.primary:flat?surface:c.edge;
        fg=primary?c.onPrimary:selected?c.onChosen:id==212?c.link:c.ink;
        if(active && enabled)edge=primary?c.accent:c.primary;
        if(!enabled)fg=GetSysColor(COLOR_GRAYTEXT);
        rounded(dc,r,fill,edge,v.px(6),v.px(selected || (primary && active)?2:1));
        if(id==203 || id==211) {
            auto glyph=id==203?L"\xE8AB":SendDlgItemMessageW(w,210,EM_GETPASSWORDCHAR,0,0)?L"\xE890":L"\xE7B3";
            label(dc,v.symbols,glyph,r,fg);
        } else {
            if(id==212)r.right-=v.px(4);
            label(dc,primary?v.title:v.body,text,r,fg,id==212?DT_RIGHT:DT_CENTER);
        }
    }
    if(focused) {
        InflateRect(&r,-v.px(3),-v.px(3));
        DrawFocusRect(dc,&r);
    }
    RestoreDC(dc,saved);
}
inline INT_PTR style(HWND w,UINT msg,WPARAM wp,LPARAM lp,bool editor) {
    if(msg==WM_INITDIALOG) {
        auto fresh=new(std::nothrow) View;
        if(!fresh || !SetPropW(w,property,fresh)){delete fresh;EndDialog(w,-1);return TRUE;}
        fresh->editor=editor;
        SetDialogDpiChangeBehavior(w,DDC_DISABLE_ALL,DDC_DISABLE_ALL);
        layout(w,static_cast<int>(GetDpiForWindow(w)),contrastEnabled());
        return FALSE;
    }
    auto v=state(w);
    if(!v)return FALSE;
    switch(msg) {
    case WM_DESTROY:
        brand::release(w);
        break;
    case WM_NCDESTROY:
        RemovePropW(w,property);
        delete v;
        break;
    case WM_DPICHANGED:
        layout(w,HIWORD(wp),contrastEnabled(),reinterpret_cast<const RECT*>(lp));
        return TRUE;
    case WM_SETTINGCHANGE:case WM_SYSCOLORCHANGE:case WM_THEMECHANGED:
        layout(w,v->dpi,contrastEnabled());
        break;
    case WM_COMMAND:
        if((LOWORD(wp)==210 || LOWORD(wp)==208 || LOWORD(wp)==301) &&
           (HIWORD(wp)==EN_SETFOCUS || HIWORD(wp)==EN_KILLFOCUS))InvalidateRect(w,nullptr,TRUE);
        break;
    case WM_ERASEBKGND:
        background(w,reinterpret_cast<HDC>(wp),*v);
        SetWindowLongPtrW(w,DWLP_MSGRESULT,TRUE);
        return TRUE;
    case WM_CTLCOLORSTATIC:case WM_CTLCOLOREDIT:case WM_CTLCOLORBTN: {
        auto dc=reinterpret_cast<HDC>(wp);
        auto id=GetDlgCtrlID(reinterpret_cast<HWND>(lp));
        auto& c=v->colors;
        bool secondary=id==224 || id==229 || id==230 || id==231 || id==220 ||
                   (id==208 && !v->custom) || (id>=303 && id!=304);
        auto bg=(id==219 || id==220 || id==231)?c.canvas:c.paper;
        SetTextColor(dc,secondary?c.muted:c.ink);
        SetBkColor(dc,bg);SetDCBrushColor(dc,bg);
        return reinterpret_cast<INT_PTR>(GetStockObject(DC_BRUSH));
    }
    case WM_NOTIFY: {
        auto header=reinterpret_cast<NMHDR*>(lp);
        if(header->code!=NM_CUSTOMDRAW)break;
        auto& draw=*reinterpret_cast<NMCUSTOMDRAW*>(lp);
        if(draw.dwDrawStage!=CDDS_PREPAINT)break;
        button(w,draw,*v);
        SetWindowLongPtrW(w,DWLP_MSGRESULT,CDRF_SKIPDEFAULT);
        return TRUE;
    }
    }
    return FALSE;
}
}
