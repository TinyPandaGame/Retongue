#define NOMINMAX
#include <windows.h>
#include "../Identifiers.h"
#include "Store.h"
#include <chrono>
#include <cstdio>
#include <array>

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
int main(int argc,char**) {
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
    if (lang!=language) {
        LoadKeyboardLayoutW(L"00000804",KLF_ACTIVATE);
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
    ComPtr<ITfTextInputProcessor> service;
    ComPtr<ITfKeyEventSink> direct;
    BOOL canRoute=FALSE;
    HR(keys->TestKeyDown('A',1,&canRoute));
    if (active!=serviceId || !canRoute) {
        ComPtr<ITfClientId> ids;
        HR(mgr.As(&ids));
        TfClientId tip{};
        HR(ids->GetClientId(serviceId,&tip));
        HR(CoCreateInstance(serviceId,nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&service)));
        HR(service.As(&direct));
        if (active==serviceId) HR(keys->UnadviseKeyEventSink(tip));
        HR(service->Activate(mgr.Get(),tip));
        puts("W0 direct TSF callbacks; desktop selection not tested");
    }
    auto press=[&](Box& box,UINT vk,BOOL expect=TRUE) {
        BOOL test{},again{},actual{};
        ComPtr<ITfDocumentMgr> focused;
        HR(mgr->GetFocus(&focused));
        CHECK(focused.Get()==box.doc.Get());
        HR(direct ? direct->OnTestKeyDown(box.ctx.Get(),vk,1,&test) : keys->TestKeyDown(vk,1,&test));
        HR(direct ? direct->OnTestKeyDown(box.ctx.Get(),vk,1,&again) : keys->TestKeyDown(vk,1,&again));
        if (test!=again || test!=expect) printf("W0FAIL decision %d %d %d\n",expect,test,again);
        CHECK(test==again && test==expect);
        HR(direct ? direct->OnKeyDown(box.ctx.Get(),vk,1,&actual) : keys->KeyDown(vk,1,&actual));
        CHECK(actual==expect);
    };
    pw.focus(mgr.Get());
    auto signal=CreateEventW(nullptr,TRUE,FALSE,L"Local\\Retongue.W0.CI.Request");
    CHECK(signal && ResetEvent(signal));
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
        HR(direct ? direct->OnKeyDown(a.ctx.Get(),'B',1,&taken) : keys->KeyDown('B',1,&taken));
        CHECK(!taken && a.store->text==L"n");
        if (!taken) SendMessageW(a.store->hwnd,WM_CHAR,'b',0);
        CHECK(GetWindowTextLengthW(a.store->hwnd)==2);
        puts("W0FALLBACK");
        CHECK(getchar()!=EOF);
        b.focus(mgr.Get());
        press(b,'A');
        press(b,VK_RETURN);
        CHECK(b.store->text==L"a");
        puts("W0PASS restart and passthrough");
    } else {
        for (UINT ch : {'I','H','A','O'}) press(a,ch);
        CHECK(a.store->text==L"nihao" && !a.store->ends);
        press(a,VK_SPACE);
        CHECK(a.store->text==L"你好（测试）");
        press(a,VK_RETURN);
        CHECK(a.store->text==L"你好（测试）" && a.store->ends==1);
        press(a,'X');
        b.focus(mgr.Get());
        CHECK(a.store->text==L"你好（测试）x" && a.store->ends==2);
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
        CHECK(a.store->text==L"你好（测试）x"+std::wstring(1000,L'z') && a.store->ends==3);
        std::sort(latency.begin(),latency.end());
        printf("W0PASS TSF %zu-bit 1000/1000 median=%.1f us p95=%.1f us\n",
            sizeof(void*)*8,(latency[499]+latency[500])/2,latency[949]);
    }
    if (service) HR(service->Deactivate());
    else HR(profiles->DeactivateProfile(TF_PROFILETYPE_INPUTPROCESSOR,language,serviceId,profileId,nullptr,0));
    HR(mgr->Deactivate());
}
