#pragma once
#include <shellapi.h>
#include <wincred.h>
#include <array>
#include "Runtime.h"

namespace settings {
using std::wstring;
constexpr auto path=L"Software\\Retongue\\Windows";
struct Provider {const wchar_t* name;const wchar_t* url;int format;const wchar_t* models[4];};
constexpr Provider providers[]={
    {L"DeepSeek",L"https://api.deepseek.com/v1",0,{L"deepseek-flash",L"deepseek-v4-pro"}},
    {L"OpenAI",L"https://api.openai.com/v1",0,{L"gpt-4.1-mini",L"gpt-4.1-nano",L"gpt-4.1",L"gpt-5-mini"}},
    {L"Claude",L"https://api.anthropic.com/v1",2,{L"claude-haiku-4-5",L"claude-sonnet-4-6",L"claude-opus-4-6"}},
    {L"Gemini",L"https://generativelanguage.googleapis.com/v1beta",3,{L"gemini-3.1-flash-lite",L"gemini-3.5-flash"}},
    {L"Kimi",L"https://api.moonshot.cn/v1",0,{L"kimi-k3.1-pro",L"kimi-k2.6"}},
    {L"通义千问",L"https://dashscope.aliyuncs.com/compatible-mode/v1",0,{L"qwen-flash",L"qwen-plus",L"qwen3.5-flash"}},
    {L"GLM",L"https://open.bigmodel.cn/api/paas/v4",0,{L"glm-4.5-flash",L"glm-4.7-flash",L"glm-5.3-flash"}},
    {L"豆包",L"https://ark.cn-beijing.volces.com/api/v3",0,{L"doubao-seed-2-0-mini-260428",L"doubao-seed-2-0-lite-260428",L"doubao-seed-2-0-pro-260215"}},
    {L"硅基流动",L"https://api.siliconflow.cn/v1",0,{L"Qwen/Qwen3.8-27B",L"Qwen/Qwen3.6-27B"}},
    {L"OpenRouter",L"https://openrouter.ai/api/v1",0,{L"openai/gpt-4.1-mini",L"anthropic/claude-haiku-4.5"}},
    {L"自定义",L"",0,{L""}}
};
constexpr const char* formats[]={"chat","responses","messages","gemini"};
constexpr const wchar_t* languages[]={L"简体中文",L"繁體中文",L"粤语（香港）",L"English"};
constexpr const wchar_t* scenes[]={L"日常沟通",L"游戏用语",L"正式场合",L"轻松调侃"};
struct Options {
    unsigned from=0,to=3,scene=0,provider=0,format=0;
    bool cloud=false,think=false;
    wstring url,model;
};
inline Options current;
inline void apply(const Options& options);
inline wstring target(unsigned p){return L"Retongue/Windows/"+std::to_wstring(p);}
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
inline void eraseSettings() {
    for(unsigned p=0;p<std::size(providers);++p) CredDeleteW(target(p).c_str(),CRED_TYPE_GENERIC,0);
    RegDeleteTreeW(HKEY_CURRENT_USER,path);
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
inline bool configure(Options& o,const wstring& key) {
    if(o.format>=4 || o.url.size()>450 || o.model.empty()) return false;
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
    auto key=readKey(o);
    configure(o,key);
    SecureZeroMemory(key.data(),key.size()*2);
    return o;
}
inline void mask(HWND w,bool hide) {
    SendDlgItemMessageW(w,210,EM_SETPASSWORDCHAR,hide?0x25cf:0,0);
    SetDlgItemTextW(w,211,hide?L"显示":L"隐藏");
    InvalidateRect(GetDlgItem(w,210),nullptr,TRUE);
}
inline void select(HWND w,int id,unsigned value){SendDlgItemMessageW(w,id,CB_SETCURSEL,value,0);}
inline unsigned choice(HWND w,int id){return static_cast<unsigned>(SendDlgItemMessageW(w,id,CB_GETCURSEL,0,0));}
inline void add(HWND w,int id,LPCWSTR s){SendDlgItemMessageW(w,id,CB_ADDSTRING,0,reinterpret_cast<LPARAM>(s));}
inline void fill(HWND w,const Options& o) {
    mask(w,true);
    EnableWindow(GetDlgItem(w,207),o.provider==10);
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
inline INT_PTR CALLBACK dialog(HWND w,UINT msg,WPARAM wp,LPARAM) try {
    if(msg==WM_INITDIALOG) {
        for(auto l:languages){add(w,201,l);add(w,202,l);}
        for(auto name:scenes) add(w,204,name);
        for(auto& p:providers) add(w,206,p.name);
        for(auto f:{L"Chat",L"Responses",L"Messages",L"Gemini"}) add(w,207,f);
        select(w,201,current.from); select(w,202,current.to);
        select(w,204,current.scene);select(w,206,current.provider);
        SendDlgItemMessageW(w,210,EM_SETLIMITTEXT,1200,0);
        SetPropW(GetDlgItem(w,210),L"Retongue.Secret",reinterpret_cast<HANDLE>(static_cast<ULONG_PTR>(1)));
        fill(w,current);
        return TRUE;
    }
    if(msg==WM_ACTIVATE && LOWORD(wp)==WA_INACTIVE) mask(w,true);
    if(msg==WM_CLOSE) {EndDialog(w,0);return TRUE;}
    if(msg!=WM_COMMAND) return FALSE;
    unsigned id=LOWORD(wp),action=HIWORD(wp);
    if(id==IDCANCEL){EndDialog(w,0);return TRUE;}
    if(id==203){auto old=choice(w,201); select(w,201,choice(w,202));select(w,202,old);return TRUE;}
    if(id==206 && action==CBN_SELCHANGE) {
        auto p=choice(w,206); if(p<std::size(providers))fill(w,profile(p));return TRUE;
    }
    if((id==208 && action==EN_CHANGE) || (id==207 && action==CBN_SELCHANGE)) {
        SetDlgItemTextW(w,210,L"");mask(w,true);return TRUE;
    }
    if(id==211){mask(w,!SendDlgItemMessageW(w,210,EM_GETPASSWORDCHAR,0,0));return TRUE;}
    if(id!=IDOK)return FALSE;
    Options o;
    o.from=choice(w,201);o.to=choice(w,202);o.scene=choice(w,204);
    o.provider=choice(w,206); o.format=choice(w,207); o.think=IsDlgButtonChecked(w,205)==BST_CHECKED;
    o.url=field(w,208); o.model=field(w,209);
    auto key=field(w,210);
    auto suffix=std::to_wstring(o.provider);
    bool ok=o.provider<std::size(providers) && o.from<4 && o.to<4 && o.scene<4
        && configure(o,key) && saveKey(o,key)
        && put(L"model"+suffix,o.model) && put(L"think"+suffix,o.think?L"1":L"0")
        && (o.provider!=10 || (put(L"url",o.url) && put(L"format",std::to_wstring(o.format))))
        && put(L"from",std::to_wstring(o.from)) && put(L"to",std::to_wstring(o.to))
        && put(L"scene",std::to_wstring(o.scene)) && put(L"provider",suffix);
    SecureZeroMemory(key.data(),key.size()*2);
    if(ok){apply(o);EndDialog(w,1);}
    else {apply(load()); MessageBoxW(w,L"请检查 HTTPS 地址、模型和凭据管理器。",L"保存失败",MB_ICONWARNING);}
    return TRUE;
} catch(...) {return FALSE;}
}
