#define NOMINMAX
#include <windows.h>
#include <cstdio>
#include "Settings.h"
#include "SettingsShots.h"
#include "Anchor.h"
namespace settings {
inline void beforeConfigure() {}
inline void apply(const Options& o){current=o;}
}
using namespace settings;
namespace {
unsigned provider;
bool reopen;
constexpr auto token=L"synthetic-fixture";
#define REQUIRE(x) do {if(!(x)){printf("Settings check failed at line %d\n",__LINE__);EndDialog(w,-2);return TRUE;}}while(false)
INT_PTR CALLBACK exercise(HWND w,UINT msg,WPARAM wp,LPARAM lp) {
    if(msg==WM_INITDIALOG) PostMessageW(w,WM_APP,0,0);
    if(msg!=WM_APP) return dialog(w,msg,wp,lp);
    auto scene=provider%4;
    REQUIRE(GetPropW(GetDlgItem(w,210),L"Retongue.Secret"));
    if(reopen) {
        REQUIRE(current.translationEnabled==(provider!=0));
        REQUIRE(current.to==3 && current.effectiveTo()==(provider?3u:current.from));
        REQUIRE(IsDlgButtonChecked(w,216)==(provider?BST_CHECKED:BST_UNCHECKED));
        if(!provider) {
            REQUIRE(field(w,220)==L"翻译已关闭，仅打字");
            SendDlgItemMessageW(w,216,BM_CLICK,0,0);
        }
        REQUIRE(choice(w,206)==provider && selectedScene(w)==scene);
        REQUIRE(field(w,210)==token && field(w,220)==L"已填写 API key");
        REQUIRE(IsDlgButtonChecked(w,205)==BST_CHECKED);
        REQUIRE(field(w,209)==(provider==10?L"test-model":providers[provider].models[0]));
        if(provider==10) REQUIRE(choice(w,207)==1 && field(w,208)==L"https://example.com/v1");
        SendDlgItemMessageW(w,211,BM_CLICK,0,0);
        REQUIRE(!SendDlgItemMessageW(w,210,EM_GETPASSWORDCHAR,0,0));
        SendMessageW(w,WM_ACTIVATE,WA_INACTIVE,0);
        REQUIRE(SendDlgItemMessageW(w,210,EM_GETPASSWORDCHAR,0,0));
        SetDlgItemTextW(w,210,L"");
        REQUIRE(field(w,220)==L"未填 API key，只能离线打字");
        EndDialog(w,1);
        return TRUE;
    }
    if((IsDlgButtonChecked(w,216)==BST_CHECKED)!=(provider!=0))
        SendDlgItemMessageW(w,216,BM_CLICK,0,0);
    select(w,206,provider);
    SendMessageW(w,WM_COMMAND,MAKEWPARAM(206,CBN_SELCHANGE),0);
    REQUIRE(!!(GetWindowLongPtrW(GetDlgItem(w,208),GWL_STYLE)&ES_READONLY)==(provider!=10));
    if(provider==10) {
        select(w,207,1);
        SetDlgItemTextW(w,208,L"https://example.com/v1");
        SetDlgItemTextW(w,209,L"test-model");
    }
    SendDlgItemMessageW(w,sceneIds[scene],BM_CLICK,0,0);
    REQUIRE(selectedScene(w)==scene && field(w,224)==descriptions[scene]);
    SendDlgItemMessageW(w,205,BM_CLICK,0,0);
    SetDlgItemTextW(w,210,token);
    SendMessageW(w,WM_COMMAND,IDOK,0);
    return TRUE;
}
bool preview() {
    DialogDraft draft{};
    HWND w=CreateDialogParamW(nullptr,MAKEINTRESOURCEW(200),nullptr,dialog,reinterpret_cast<LPARAM>(&draft));
    if(!w)return false;
    select(w,202,0);
    SendMessageW(w,WM_COMMAND,MAKEWPARAM(202,CBN_SELCHANGE),0);
    if(field(w,220)!=L"输入和输出语言相同，仅打字")return false;
    select(w,202,3);
    SendMessageW(w,WM_COMMAND,MAKEWPARAM(202,CBN_SELCHANGE),0);
    ShowWindow(w,SW_SHOW);
    MSG right{};
    right.hwnd=GetDlgItem(w,204);
    right.message=WM_KEYDOWN;
    right.wParam=VK_RIGHT;
    SetFocus(right.hwnd);
    if(!IsDialogMessageW(w,&right) || selectedScene(w)!=1 || field(w,224)!=descriptions[1])return false;
    draft.styles[0]=L"fixture";
    SendDlgItemMessageW(w,204,BM_CLICK,0,0);
    if(field(w,224)!=L"使用自己的风格说明")return false;
    draft.styles[0].clear();
    describe(w,draft.styles);
    SetFocus(GetDlgItem(w,201));
    for(int scale:{100,125,150,200}) {
        view::layout(w,MulDiv(96,scale,100),false);
        if(!captureSettings(w,(L"settings-"+std::to_wstring(scale)).c_str()))return false;
    }
    view::layout(w,96,true);
    if(!captureSettings(w,L"system-colors"))return false;
    view::layout(w,96,false);
    select(w,206,10);fill(w,profile(10));
    view::layout(w,144,false);
    RECT frame{};
    GetWindowRect(w,&frame);
    if(frame.bottom-frame.top>MulDiv(672,144,96))return false;
    view::layout(w,96,false);
    SetDlgItemTextW(w,208,L"https://example.com/v1");
    SetDlgItemTextW(w,209,L"test-model");
    SendDlgItemMessageW(w,205,BM_CLICK,0,0);
    if(!captureSettings(w,L"custom"))return false;
    DestroyWindow(w);
    wchar_t preset[501]{};
    if(!rt_scene_preset(0,preset,501))return false;
    SceneDraft edit{0,preset,L""};
    w=CreateDialogParamW(nullptr,MAKEINTRESOURCEW(300),nullptr,editScene,reinterpret_cast<LPARAM>(&edit));
    if(!w || !GetPropW(GetDlgItem(w,301),L"Retongue.Secret"))return false;
    ShowWindow(w,SW_SHOW);
    bool ok=captureSettings(w,L"editor");
    SetDlgItemTextW(w,301,L"Test");
    SendDlgItemMessageW(w,302,BM_CLICK,0,0);
    ok=ok && preference(w)==preset && !IsWindowEnabled(GetDlgItem(w,302));
    DestroyWindow(w);
    return ok;
}
}
int wmain(int argc,wchar_t** argv) {
    wchar_t ci[16]{};
    if(argc!=2 || !GetEnvironmentVariableW(L"GITHUB_ACTIONS",ci,16) || wcscmp(ci,L"true"))return 1;
    if(!wcscmp(argv[1],L"verify")) {
        auto o=load();
        return o.provider==2 && o.scene==3 && o.styles[3]==L"fixture" && readKey(o)==token?0:2;
    }
    HKEY existing{};
    if(RegOpenKeyExW(HKEY_CURRENT_USER,path,0,KEY_READ,&existing)!=ERROR_FILE_NOT_FOUND)return 3;
    for(unsigned p=0;p<std::size(providers);++p) {
        PCREDENTIALW c{};
        if(CredReadW(target(p).c_str(),CRED_TYPE_GENERIC,0,&c) || GetLastError()!=ERROR_NOT_FOUND)return 4;
    }
    if(!wcscmp(argv[1],L"seed")) {
        wstring key=token;
        return put(L"provider",L"2") && put(L"scene",L"3") && put(L"sceneStyle3",L"fixture") && saveKey(profile(2),key)?0:5;
    }
    current=load();
    if(!anchorChecks() || !current.translationEnabled || !preview())return 6;
    for(provider=0;provider<std::size(providers);++provider) {
        for(bool verify:{false,true}) {
            reopen=verify;
            current=load();
            DialogDraft draft{current.styles};
            if(DialogBoxParamW(nullptr,MAKEINTRESOURCEW(200),nullptr,exercise,reinterpret_cast<LPARAM>(&draft))!=1)return 7;
        }
    }
    eraseSettings();
    puts("W0PASS 11 providers, 4 scenes, reasoning, custom URL, credential round trip and masking");
}
