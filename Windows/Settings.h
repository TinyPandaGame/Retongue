#pragma once
#include <shellapi.h>
#include "Profiles.h"
#include <array>
#include <algorithm>
#include "Runtime.h"
#include "SettingsView.h"

namespace settings {
using std::wstring;
constexpr const char* formats[]={"chat","responses","messages","gemini"};
constexpr const wchar_t* languages[]={L"简体中文",L"繁體中文",L"粤语（香港）",L"English"};
constexpr const wchar_t* scenes[]={L"日常沟通",L"游戏用语",L"正式场合",L"轻松调侃"};
constexpr int sceneIds[]={204,213,214,215};
constexpr const wchar_t* descriptions[]={
    L"通用自然意译，保留原来的语气",L"界面简洁地道，对白贴合角色和情绪",
    L"措辞严谨，适合邮件和商务沟通",L"用俚语和反讽，保留原文的粗口和玩笑尺度"
};
inline unsigned selectedScene(HWND w) {
    for(unsigned i=0;i<std::size(sceneIds);++i)
        if(IsDlgButtonChecked(w,sceneIds[i])==BST_CHECKED)return i;
    return 0;
}
using Styles=std::array<wstring,std::size(scenes)>;
inline void describe(HWND w,const Styles& styles) {
    auto scene=selectedScene(w);
    SetDlgItemTextW(w,224,styles[scene].empty()?descriptions[scene]:L"使用自己的风格说明");
}
struct Options {
    Styles styles;
    unsigned from=0,to=3,scene=0,provider=0,format=0;
    bool cloud=false,think=false;
    bool translationEnabled=true;
    unsigned effectiveTo() const {return translationEnabled?to:from;}
    wstring url,model;
};
inline Options current;
inline void apply(const Options& options);
inline wstring get(const wstring& field,const wchar_t* fallback) {
    wchar_t value[1024]{};
    DWORD n=sizeof(value);
    return RegGetValueW(HKEY_CURRENT_USER,path,field.c_str(),RRF_RT_REG_SZ,nullptr,value,&n)==ERROR_SUCCESS?value:fallback;
}
inline unsigned number(const wstring& field,unsigned fallback,unsigned limit) {
    wchar_t* end{};
    auto s=get(field,L"");
    auto value=wcstoul(s.c_str(),&end,10);
    return !s.empty() && !*end && value<limit ? value:fallback;
}
inline bool put(const wstring& field,const wstring& value) {
    return RegSetKeyValueW(HKEY_CURRENT_USER,path,field.c_str(),REG_SZ,value.c_str(),static_cast<DWORD>((value.size()+1)*2))==ERROR_SUCCESS;
}
inline wstring account(const Options& o){return std::to_wstring(o.format)+L"@"+o.url;}
inline wstring readKey(const Options& o) {
    PCREDENTIALW c{};
    wstring key;
    if(CredReadW(target(o.provider).c_str(),CRED_TYPE_GENERIC,0,&c)) {
        if(c->UserName && account(o)==c->UserName && c->CredentialBlob && c->CredentialBlobSize%2==0)
            key.assign(reinterpret_cast<wchar_t*>(c->CredentialBlob),c->CredentialBlobSize/2);
        if(c->CredentialBlob) SecureZeroMemory(c->CredentialBlob,c->CredentialBlobSize);
        CredFree(c);
    }
    return key;
}
inline bool saveKey(const Options& o,wstring& key) {
    auto id=target(o.provider),user=account(o);
    if(key.empty()) return CredDeleteW(id.c_str(),CRED_TYPE_GENERIC,0) || GetLastError()==ERROR_NOT_FOUND;
    CREDENTIALW c{};
    c.Type=CRED_TYPE_GENERIC;
    c.TargetName=id.data();
    c.UserName=user.data();
    c.Persist=CRED_PERSIST_LOCAL_MACHINE;
    c.CredentialBlobSize=static_cast<DWORD>(key.size()*2);
    c.CredentialBlob=reinterpret_cast<BYTE*>(key.data());
    return CredWriteW(&c,0)!=FALSE;
}
inline void beforeConfigure();
inline bool configure(Options& o,const wstring& key) {
    if(o.format>=4 || o.url.size()>450 || o.model.empty()) return false;
    beforeConfigure();
    auto bytes=utf8(key);
    bool ok=rt_config(utf8(o.url).c_str(),utf8(o.model).c_str(),formats[o.format],o.think,bytes.c_str());
    o.cloud=ok && !bytes.empty();
    SecureZeroMemory(bytes.data(),bytes.size());
    return ok;
}
inline Options profile(unsigned p) {
    Options o;
    o.provider=p;
    const auto& preset=providers[p];
    const auto suffix=std::to_wstring(p);
    o.format=p==10?number(L"format",0,4):static_cast<unsigned>(preset.format);
    o.url=p==10?get(L"url",L""):preset.url;
    o.model=get(L"model"+suffix,preset.models[0]);
    o.think=number(L"think"+suffix,0,2)!=0;
    return o;
}
inline Options load() {
    Options o=profile(number(L"provider",0,static_cast<unsigned>(std::size(providers))));
    o.from=number(L"from",0,4); o.to=number(L"to",3,4); o.scene=number(L"scene",0,4);
    o.translationEnabled=translationEnabled();
    for(size_t i=0;i<o.styles.size();++i) {
        auto style=get(L"sceneStyle"+std::to_wstring(i),L"");
        if (style.size()<=500) o.styles[i]=std::move(style);
    }
    auto key=readKey(o);
    configure(o,key);
    SecureZeroMemory(key.data(),key.size()*2);
    return o;
}
inline void mask(HWND w,bool hide) {
    SendDlgItemMessageW(w,210,EM_SETPASSWORDCHAR,hide?0x25cf:0,0);
    SetDlgItemTextW(w,211,hide?L"显示 API key":L"隐藏 API key");
    InvalidateRect(GetDlgItem(w,210),nullptr,TRUE);
}
inline void select(HWND w,int id,unsigned value){SendDlgItemMessageW(w,id,CB_SETCURSEL,value,0);}
inline unsigned choice(HWND w,int id){return static_cast<unsigned>(SendDlgItemMessageW(w,id,CB_GETCURSEL,0,0));}
inline void add(HWND w,int id,LPCWSTR s){SendDlgItemMessageW(w,id,CB_ADDSTRING,0,reinterpret_cast<LPARAM>(s));}
inline void fill(HWND w,const Options& o) {
    mask(w,true);
    view::addressLayout(w,o.provider==10);
    SendDlgItemMessageW(w,208,EM_SETREADONLY,o.provider!=10,0);
    SetDlgItemTextW(w,208,o.url.c_str());
    select(w,207,o.format);
    SendDlgItemMessageW(w,209,CB_RESETCONTENT,0,0);
    for(auto m:providers[o.provider].models) if(m && *m) add(w,209,m);
    SetDlgItemTextW(w,209,o.model.c_str());
    CheckDlgButton(w,205,o.think?BST_CHECKED:BST_UNCHECKED);
    auto key=readKey(o);
    SetDlgItemTextW(w,210,key.c_str());
    SecureZeroMemory(key.data(),key.size()*2);
}
inline wstring field(HWND w,int id){
    wchar_t value[1300]{};
    GetDlgItemTextW(w,id,value,1300);
    wstring result(value);
    SecureZeroMemory(value,sizeof(value));
    return result;
}
struct SceneDraft {
    unsigned scene;
    wstring original,edited;
};
inline wstring preference(HWND w) {
    auto text=field(w,301);
    text.erase(std::remove(text.begin(),text.end(),L'\r'),text.end());
    auto first=text.find_first_not_of(L" \n\t");
    if(first==wstring::npos) return {};
    return text.substr(first,text.find_last_not_of(L" \n\t")-first+1);
}
inline void updateSceneControls(HWND w,const wstring& original) {
    auto text=preference(w);
    SetDlgItemTextW(w,303,(std::to_wstring(text.size())+L" / 500").c_str());
    EnableWindow(GetDlgItem(w,IDOK),!text.empty() && text.size()<=500);
    EnableWindow(GetDlgItem(w,302),text!=original);
}
inline INT_PTR CALLBACK editScene(HWND w,UINT msg,WPARAM wp,LPARAM lp) try {
    if(auto handled=view::style(w,msg,wp,lp,true)) return handled;
    if(msg==WM_INITDIALOG) {
        SetWindowLongPtrW(w,DWLP_USER,lp);
        auto& d=*reinterpret_cast<SceneDraft*>(lp);
        SetWindowTextW(w,(wstring(L"编辑场景 · ")+scenes[d.scene]).c_str());
        SetPropW(GetDlgItem(w,301),L"Retongue.Secret",reinterpret_cast<HANDLE>(static_cast<ULONG_PTR>(1)));
        SendDlgItemMessageW(w,301,EM_SETLIMITTEXT,1001,0);
        wstring display;
        for(auto ch:d.edited.empty()?d.original:d.edited) {
            if(ch==L'\n') display+=L'\r';
            display+=ch;
        }
        SetDlgItemTextW(w,301,display.c_str());
        updateSceneControls(w,d.original);
        return TRUE;
    }
    if(msg==WM_CLOSE){EndDialog(w,IDCANCEL);return TRUE;}
    if(msg!=WM_COMMAND) return FALSE;
    auto d=reinterpret_cast<SceneDraft*>(GetWindowLongPtrW(w,DWLP_USER));
    if(!d) return FALSE;
    auto id=LOWORD(wp);
    if(id==IDCANCEL){EndDialog(w,IDCANCEL);return TRUE;}
    if(id==302 || (id==301 && HIWORD(wp)==EN_CHANGE)) {
        if(id==302) SetDlgItemTextW(w,301,d->original.c_str());
        updateSceneControls(w,d->original);
        return TRUE;
    }
    if(id!=IDOK) return FALSE;
    auto text=preference(w);
    if(text.empty() || text.size()>500) return TRUE;
    d->edited=text==d->original ? L"" : text;
    EndDialog(w,IDOK);
    return TRUE;
} catch(...) {return FALSE;}

struct DialogDraft {
    Styles styles;
};
inline HWND window{};
inline INT_PTR CALLBACK dialog(HWND w,UINT msg,WPARAM wp,LPARAM lp) try {
    if(msg==WM_NCDESTROY) window=nullptr;
    if(auto handled=view::style(w,msg,wp,lp,false)) return handled;
    if(msg==WM_INITDIALOG) {window=w;SetWindowLongPtrW(w,DWLP_USER,lp);}
    auto draft=reinterpret_cast<DialogDraft*>(GetWindowLongPtrW(w,DWLP_USER));
    if(!draft) return FALSE;
    if(msg==WM_INITDIALOG) {
        for(auto l:languages){add(w,201,l);add(w,202,l);}
        for(auto& p:providers) add(w,206,p.name);
        for(auto f:{L"Chat",L"Responses",L"Messages",L"Gemini"}) add(w,207,f);
        select(w,201,current.from); select(w,202,current.to);
        CheckDlgButton(w,216,current.translationEnabled?BST_CHECKED:BST_UNCHECKED);
        CheckDlgButton(w,sceneIds[current.scene],BST_CHECKED);
        describe(w,draft->styles);
        select(w,206,current.provider);
        SendDlgItemMessageW(w,210,EM_SETCUEBANNER,TRUE,reinterpret_cast<LPARAM>(L"粘贴你的 API key"));
        SendDlgItemMessageW(w,210,EM_SETLIMITTEXT,1200,0);
        SetPropW(GetDlgItem(w,210),L"Retongue.Secret",reinterpret_cast<HANDLE>(static_cast<ULONG_PTR>(1)));
        fill(w,current);
        view::status(w);
        return TRUE;
    }
    if(msg==WM_ACTIVATE && LOWORD(wp)==WA_INACTIVE) mask(w,true);
    if(msg==WM_CLOSE) {EndDialog(w,0);return TRUE;}
    if(msg!=WM_COMMAND) return FALSE;
    unsigned id=LOWORD(wp),action=HIWORD(wp);
    if(id==IDCANCEL){EndDialog(w,0);return TRUE;}
    if((id==210 && action==EN_CHANGE) || (id==216 && action==BN_CLICKED) ||
       ((id==201 || id==202) && action==CBN_SELCHANGE)){view::status(w);return TRUE;}
    for(int radio:sceneIds) if(id==static_cast<unsigned>(radio) && action==BN_CLICKED) {
        describe(w,draft->styles);
        return TRUE;
    }
    if(id==212) {
        auto i=selectedScene(w);
        wchar_t preset[501]{};
        if(i>=draft->styles.size() || !rt_scene_preset(i,preset,std::size(preset))) return TRUE;
        SceneDraft d{i,preset,draft->styles[i]};
        if(DialogBoxParamW(GetModuleHandleW(nullptr),MAKEINTRESOURCEW(300),w,editScene,
                          reinterpret_cast<LPARAM>(&d))==IDOK) {
            draft->styles[i]=d.edited;
            describe(w,draft->styles);
        }
        return TRUE;
    }
    if(id==203){auto old=choice(w,201); select(w,201,choice(w,202));select(w,202,old);view::status(w);return TRUE;}
    if(id==206 && action==CBN_SELCHANGE) {
        auto p=choice(w,206); if(p<std::size(providers))fill(w,profile(p));return TRUE;
    }
    if((id==208 && action==EN_CHANGE) || (id==207 && action==CBN_SELCHANGE)) {
        SetDlgItemTextW(w,210,L"");mask(w,true);return TRUE;
    }
    if(id==211){mask(w,!SendDlgItemMessageW(w,210,EM_GETPASSWORDCHAR,0,0));return TRUE;}
    if(id!=IDOK)return FALSE;
    Options o;
    o.styles=draft->styles;
    o.from=choice(w,201);o.to=choice(w,202);o.scene=selectedScene(w);
    o.translationEnabled=IsDlgButtonChecked(w,216)==BST_CHECKED;
    o.provider=choice(w,206); o.format=choice(w,207); o.think=IsDlgButtonChecked(w,205)==BST_CHECKED;
    o.url=field(w,208); o.model=field(w,209);
    auto key=field(w,210);
    for(const auto& style:o.styles) {
        if(key.size()>=8 && style.find(key)!=wstring::npos) {
            SecureZeroMemory(key.data(),key.size()*2);
            MessageBoxW(w,L"场景说明中不能包含 API key。",L"保存失败",MB_ICONWARNING);
            return TRUE;
        }
    }
    auto suffix=std::to_wstring(o.provider);
    bool ok=o.provider<std::size(providers) && o.from<4 && o.to<4 && o.scene<4
        && configure(o,key) && saveKey(o,key)
        && put(L"model"+suffix,o.model) && put(L"think"+suffix,o.think?L"1":L"0")
        && (o.provider!=10 || (put(L"url",o.url) && put(L"format",std::to_wstring(o.format))))
        && put(L"from",std::to_wstring(o.from)) && put(L"to",std::to_wstring(o.to))
        && put(L"translationEnabled",o.translationEnabled?L"1":L"0")
        && put(L"scene",std::to_wstring(o.scene)) && put(L"provider",suffix);
    SecureZeroMemory(key.data(),key.size()*2);
    for(size_t i=0;ok && i<o.styles.size();++i) {
        if(o.styles[i]==current.styles[i]) continue;
        auto name=L"sceneStyle"+std::to_wstring(i);
        if(o.styles[i].empty()) {
            auto rc=RegDeleteKeyValueW(HKEY_CURRENT_USER,path,name.c_str());
            ok=rc==ERROR_SUCCESS || rc==ERROR_FILE_NOT_FOUND;
        } else ok=put(name,o.styles[i]);
    }
    if(ok){apply(o);EndDialog(w,1);}
    else {apply(load()); MessageBoxW(w,L"请检查 HTTPS 地址、模型和凭据管理器。",L"保存失败",MB_ICONWARNING);}
    return TRUE;
} catch(...) {return FALSE;}
}
