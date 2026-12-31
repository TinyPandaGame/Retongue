#define NOMINMAX
#include <windows.h>
#include "../Identifiers.h"
#include "Store.h"
#include <chrono>
#include <cstdio>
#include <array>
#include <richedit.h>

#define CHECK(x) do { if (!(x)) { printf("W0FAIL line %d\n",__LINE__); exit(1); } } while (0)
#define HR(x) do { HRESULT code=(x); if (FAILED(code)) { printf("W0FAIL line %d code %08lx\n",__LINE__,code); exit(1); } } while (0)

struct Box {
    ComPtr<ITfDocumentMgr> doc;
    ComPtr<ITfContext> ctx;
    ComPtr<Store> store;
    Box(ITfThreadMgr* mgr,TfClientId id,bool secret=false) {
        HR(mgr->CreateDocumentMgr(&doc));
        TfEditCookie ec{};
        store.Attach(new Store(secret));
        CHECK(store->hwnd);
        HR(doc->CreateContext(id,0,static_cast<ITextStoreACP*>(store.Get()),&ctx,&ec));
        HR(doc->Push(ctx.Get()));
    }
    void focus(ITfThreadMgr* mgr) {
        ComPtr<ITfDocumentMgr> old;
        HR(mgr->AssociateFocus(store->hwnd,doc.Get(),&old));
        ShowWindow(store->hwnd,SW_SHOW);
        SetActiveWindow(store->hwnd);
        SetFocus(store->hwnd);
        MSG msg{};
        while (PeekMessageW(&msg,nullptr,0,0,PM_REMOVE)) DispatchMessageW(&msg);
        HR(mgr->SetFocus(doc.Get()));
        CHECK(GetFocus()==store->hwnd);
    }
    ~Box(){ doc->Pop(TF_POPF_ALL); }
};
BOOL CALLBACK checkPanel(HWND w, LPARAM p) {
        if(GetPropW(w,L"Retongue.Candidates") && IsWindowVisible(w)) {
            *reinterpret_cast<HWND*>(p)=w;
            return FALSE;
        }
        return TRUE;
}
HWND visiblePanel(){
    HWND found{};
    EnumThreadWindows(GetCurrentThreadId(),checkPanel,reinterpret_cast<LPARAM>(&found));
    return found;
}
// No Store, SetWindowText, WM_CHAR injection or custom drawing in this test.
void nativeEdit(ITfThreadMgr* mgr,ITfKeystrokeMgr* keys) {
    CHECK(LoadLibraryW(L"msftedit.dll"));
    HWND parent=CreateWindowW(L"STATIC",L"",WS_OVERLAPPEDWINDOW,0,0,480,180,
                              nullptr,nullptr,GetModuleHandleW(nullptr),nullptr);
    HWND field=CreateWindowW(MSFTEDIT_CLASS,L"",WS_CHILD|WS_VISIBLE|ES_AUTOHSCROLL,5,5,400,70,
                             parent,nullptr,GetModuleHandleW(nullptr),nullptr);
    CHECK(parent && field);
    SendMessageW(field,EM_SETEDITSTYLE,SES_USECTF,SES_USECTF);
    ShowWindow(parent,SW_SHOW);
    SetActiveWindow(parent);
    SetFocus(field);
    auto pump=[] {
        MSG msg{};
        while (PeekMessageW(&msg,nullptr,0,0,PM_REMOVE)) {
            TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
    };
    pump();
    CHECK(GetFocus()==field);
    ComPtr<ITfDocumentMgr> doc;
    ComPtr<ITfContext> ctx;
    HR(mgr->GetFocus(&doc));
    CHECK(doc);
    HR(doc->GetTop(&ctx));
    CHECK(ctx);
    auto press=[&](UINT key,const wchar_t* expected) {
        BOOL test{},actual{};
        LPARAM flags=1|(static_cast<LPARAM>(MapVirtualKeyW(key,MAPVK_VK_TO_VSC))<<16);
        HR(keys->TestKeyDown(key,flags,&test));
        CHECK(test);
        HR(keys->KeyDown(key,flags,&actual));
        CHECK(actual);
        pump();
        wchar_t text[32]{};
        GetWindowTextW(field,text,32);
        CHECK(!wcscmp(text,expected));
    };
    press('N',L"n"); press('I',L"ni"); press('H',L"nih"); press('A',L"niha"); press('O',L"nihao");
    CHECK(visiblePanel() && GetFocus()==field);
    press(VK_SPACE,L"你好");
    press(VK_RETURN,L"你好");
    CHECK(!visiblePanel());
    DestroyWindow(parent);
    puts("W0PASS native RichEdit preedit and commit");
}
int main(int argc,char** argv) {
    setvbuf(stdout,nullptr,_IONBF,0);
    HR(CoInitializeEx(nullptr,COINIT_APARTMENTTHREADED));
    ComPtr<ITfThreadMgr> mgr;
    HR(CoCreateInstance(CLSID_TF_ThreadMgr,nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&mgr)));
    TfClientId owner{};
    HR(mgr->Activate(&owner));
    Box a(mgr.Get(),owner),b(mgr.Get(),owner),pw(mgr.Get(),owner,true);
    a.focus(mgr.Get());
    ComPtr<ITfInputProcessorProfileMgr> profiles;
    HR(CoCreateInstance(CLSID_TF_InputProcessorProfiles,nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&profiles)));
    ComPtr<ITfInputProcessorProfiles> languages;
    HR(profiles.As(&languages));
    LANGID lang{};
    HR(languages->GetCurrentLanguage(&lang));
    const auto previous=lang;
    if (lang!=language) {
        LoadKeyboardLayoutW(L"00000804",0);
        HRESULT changed=languages->ChangeCurrentLanguage(language);
        HR(languages->GetCurrentLanguage(&lang));
        printf("W0 language %04x change %08lx\n",lang,changed);
    }
    auto hr=profiles->ActivateProfile(TF_PROFILETYPE_INPUTPROCESSOR,language,serviceId,profileId,nullptr,
            TF_IPPMF_FORPROCESS|TF_IPPMF_ENABLEPROFILE);
    ComPtr<ITfKeystrokeMgr> keys;
    HR(mgr.As(&keys));
    CLSID active{};
    auto fg=keys->GetForeground(&active);
    printf("W0 activation %08lx foreground %08lx selected %d\n",hr,fg,active==serviceId);
    HR(hr);
    CHECK(active==serviceId);
    auto press=[&](Box& box,UINT vk,BOOL expect=TRUE) {
        BOOL test{},again{},actual{};
        ComPtr<ITfDocumentMgr> focused;
        HR(mgr->GetFocus(&focused));
        CHECK(focused.Get()==box.doc.Get());
        HR(keys->TestKeyDown(vk,1,&test));
        HR(keys->TestKeyDown(vk,1,&again));
        if (test!=again || test!=expect) printf("W0FAIL decision %d %d %d\n",expect,test,again);
        CHECK(test==again && test==expect);
        HR(keys->KeyDown(vk,1,&actual));
        CHECK(actual==expect);
    };
    if (argc>1 && !strcmp(argv[1],"native")) {
        nativeEdit(mgr.Get(),keys.Get());
    } else if (argc>1 && !strcmp(argv[1],"mixed-ci")) {
        // Only on the disposable Windows runner. Never read an existing clipboard.
        a.focus(mgr.Get());
        constexpr wchar_t sample[]=L"TinyBox";
        CHECK(OpenClipboard(a.store->hwnd));
        CHECK(EmptyClipboard());
        HGLOBAL data=GlobalAlloc(GMEM_MOVEABLE,sizeof(sample));
        CHECK(data);
        void* dest=GlobalLock(data);
        CHECK(dest);
        memcpy(dest,sample,sizeof(sample));
        GlobalUnlock(data);
        CHECK(SetClipboardData(CF_UNICODETEXT,data));
        CHECK(CloseClipboard());
        auto paste=[&](BOOL expect){
            BYTE previous[256]{},down[256]{};
            CHECK(GetKeyboardState(previous));
            down[VK_CONTROL]=down[VK_LCONTROL]=0x80;
            CHECK(SetKeyboardState(down));
            press(a,'V',expect);
            CHECK(SetKeyboardState(previous));
        };
        paste(FALSE);
        a.store->layoutPending=true;
        press(a,'N');
        a.store->textExt={86,12,86,30};
        a.store->layoutPending=false;
        RECT popup{};
        for(int i=0;i<100;++i) {
            MSG msg{};
            while(PeekMessageW(&msg,nullptr,0,0,PM_REMOVE))DispatchMessageW(&msg);
            auto panel=visiblePanel();
            if(panel && GetWindowRect(panel,&popup) && popup.left==86 && popup.top==34)break;
            Sleep(10);
        }
        CHECK(popup.left==86 && popup.top==34);
        CHECK(a.store->text==L"n" && a.store->ends==0 && GetFocus()==a.store->hwnd);
        puts("W0PASS TSF delayed layout repositions candidates without editing");
        for(UINT ch:{'I','H','A','O'})press(a,ch);
        press(a,VK_SPACE);
        CHECK(a.store->text==L"你好");
        press(a,'A');press(a,'P');press(a,'I');press(a,VK_TAB);
        CHECK(a.store->text==L"你好api");
        paste(TRUE);
        CHECK(a.store->text==L"你好apiTinyBox");
        for(UINT ch:{'C','E','S','H','I'})press(a,ch);
        press(a,VK_RETURN);
        CHECK(a.store->text==L"你好apiTinyBox测试" && a.store->ends==1);
        puts("W0PASS TSF mixed candidate, Tab, Ctrl+V, resume, one commit");
    } else if (argc>1 && !strcmp(argv[1],"reject")) {
        a.store->ignoreWrite=true;
        BOOL taken{};
        HR(keys->TestKeyDown('N',1,&taken));
        CHECK(taken);
        HR(keys->KeyDown('N',1,&taken));
        CHECK(!taken && a.store->text.empty());
        puts("W0PASS ignored write returned to host");
        a.store->ignoreWrite=false;
        press(a,'B');
        press(a,VK_TAB);
        press(a,VK_RETURN);
        CHECK(a.store->text==L"b");
    } else if (argc>1 && !strcmp(argv[1],"missing")) {
        a.store->provideScope=false;
        pw.store->provideScope=false;
        pw.focus(mgr.Get());
        auto signal=CreateEventW(nullptr,TRUE,FALSE,L"Local\\Retongue.W0.CI.Request");
        CHECK(signal && ResetEvent(signal));
        press(pw,'A',FALSE);
        SendMessageW(b.store->hwnd,EM_SETPASSWORDCHAR,'*',0);
        b.store->provideScope=false;
        b.focus(mgr.Get());
        CHECK(SendMessageW(b.store->hwnd,EM_GETPASSWORDCHAR,0,0));
        press(b,'A',FALSE);
        CHECK(WaitForSingleObject(signal,100)==WAIT_TIMEOUT);
        a.focus(mgr.Get());
        press(a,'N');
        press(a,VK_TAB);
        press(a,VK_RETURN);
        CHECK(a.store->text==L"n");
        CHECK(WaitForSingleObject(signal,100)==WAIT_OBJECT_0);
        CloseHandle(signal);
        puts("W0PASS native EDIT without input scope");
    } else {
        pw.focus(mgr.Get());
        auto signal=CreateEventW(nullptr,TRUE,FALSE,L"Local\\Retongue.W0.CI.Request");
        CHECK(signal && ResetEvent(signal));
        press(pw,'A',FALSE);
        SetWindowLongPtrW(pw.store->hwnd,GWL_STYLE,GetWindowLongPtrW(pw.store->hwnd,GWL_STYLE)&~ES_PASSWORD);
        press(pw,'A',FALSE);
        CHECK(pw.store->text.empty() && WaitForSingleObject(signal,100)==WAIT_TIMEOUT);
        a.focus(mgr.Get());
        press(a,'N');
        CHECK(WaitForSingleObject(signal,100)==WAIT_OBJECT_0);
        CloseHandle(signal);
        puts("W0PASS password zero RPC, positive control received");
        if (argc>1) {
            puts("W0READY");
            CHECK(getchar()!=EOF);
            BOOL taken=TRUE;
            HR(keys->KeyDown('B',1,&taken));
            CHECK(!taken && a.store->text==L"n");
            if (!taken) SendMessageW(a.store->hwnd,WM_CHAR,'b',0);
            CHECK(GetWindowTextLengthW(a.store->hwnd)==2);
            puts("W0FALLBACK");
            CHECK(getchar()!=EOF);
            b.focus(mgr.Get());
            press(b,'A');
            press(b,VK_TAB);
            press(b,VK_RETURN);
            CHECK(b.store->text==L"a");
            puts("W0PASS restart and passthrough");
        } else {
            for (UINT ch : {'I','H','A','O'}) press(a,ch);
            CHECK(a.store->text==L"nihao" && !a.store->ends);
            press(a,VK_SPACE);
            CHECK(a.store->text==L"你好");
            press(a,VK_RETURN);
            CHECK(a.store->text==L"你好" && a.store->ends==1);
            press(a,'X');
            b.focus(mgr.Get());
            CHECK(a.store->text==L"你好x" && a.store->ends==2);
            press(b,'Y');
            a.focus(mgr.Get());
            CHECK(b.store->text==L"y" && b.store->ends==1);
            using namespace std::chrono;
            std::array<double,1000> latency{};
            for (auto& us : latency) {
                auto t=steady_clock::now();
                press(a,'Z');
                us=duration<double,std::micro>(steady_clock::now()-t).count();
            }
            press(a,VK_RETURN);
            CHECK(a.store->text==L"你好x"+std::wstring(1000,L'z') && a.store->ends==3);
            std::sort(latency.begin(),latency.end());
            printf("W0PASS TSF %zu-bit 1000/1000 median=%.1f us p95=%.1f us\n",
                sizeof(void*)*8,(latency[499]+latency[500])/2,latency[949]);
        }
    }
    HR(profiles->DeactivateProfile(TF_PROFILETYPE_INPUTPROCESSOR,language,serviceId,profileId,nullptr,0));
    languages->ChangeCurrentLanguage(previous);
    HR(mgr->Deactivate());
}
