#include <initializer_list>
// COM factory adapted from ds-input windows/dllmain.cpp. See LICENSE.ds-input.txt.
#include "Client.h"
#include "Identifiers.h"
#include <initguid.h>
#include <inputscope.h>
#include <wrl/client.h>
using Microsoft::WRL::ComPtr;
namespace {
volatile LONG live=0;
struct Lifetime {
    LONG refs=1;
    Lifetime() { InterlockedIncrement(&live); }
    ~Lifetime() { InterlockedDecrement(&live); }
};
#define REFS \
    ULONG STDMETHODCALLTYPE AddRef() override { return InterlockedIncrement(&refs); } \
    ULONG STDMETHODCALLTYPE Release() override { \
        LONG n=InterlockedDecrement(&refs); if (!n) delete this; return n; \
    }

template<class T> HRESULT one(T* p,REFIID iid,void** out) {
    if (!out) return E_POINTER;
    *out=nullptr;
    if (iid!=IID_IUnknown && iid!=__uuidof(T)) return E_NOINTERFACE;
    *out=p;
    p->AddRef();
    return S_OK;
}

class Edit final : public ITfEditSession, Lifetime {
public:
    using Action=HRESULT(*)(void*,TfEditCookie);
    Action action{};
    void* data{};
    ComPtr<ITfComposition> end;
    REFS
    STDMETHODIMP QueryInterface(REFIID iid,void** out) override {
        return one<ITfEditSession>(this,iid,out);
    }
    STDMETHODIMP DoEditSession(TfEditCookie ec) override {
        if (end) return end->EndComposition(ec);
        return action ? action(data,ec) : E_UNEXPECTED;
    }
};

bool disabled(IUnknown* owner) {
    ComPtr<ITfCompartmentMgr> mgr;
    if (!owner || FAILED(owner->QueryInterface(IID_PPV_ARGS(&mgr)))) return true;
    for (auto key : {&GUID_COMPARTMENT_KEYBOARD_DISABLED,&GUID_COMPARTMENT_EMPTYCONTEXT}) {
        ComPtr<ITfCompartment> c;
        if (FAILED(mgr->GetCompartment(*key,&c))) return true;
        VARIANT v{};
        HRESULT hr=c->GetValue(&v);
        bool stop=FAILED(hr) || (v.vt!=VT_EMPTY && (v.vt!=VT_I4 || v.lVal!=0));
        VariantClear(&v);
        if (stop) return true;
    }
    return false;
}

bool safe(ITfContext* ctx,TfEditCookie ec) {
    TF_STATUS status{};
    if (FAILED(ctx->GetStatus(&status)) || (status.dwDynamicFlags&TF_SD_READONLY)) return false;
    ComPtr<ITfContextView> view;
    HWND window{};
    bool nativeEdit=false;
    if (SUCCEEDED(ctx->GetActiveView(&view)) && view && SUCCEEDED(view->GetWnd(&window)) && window) {
        wchar_t cls[64]{};
        GetClassNameW(window,cls,64);
        nativeEdit=!_wcsicmp(cls,L"Edit") || !_wcsicmp(cls,L"RichEdit20W")
            || !_wcsicmp(cls,L"RichEdit50W") || !_wcsicmp(cls,L"RichEditD2DPT");
        if (!_wcsnicmp(cls,L"RichEdit",8) || nativeEdit) {
            auto style=GetWindowLongPtrW(window,GWL_STYLE);
            if (!style || (style&(ES_PASSWORD|ES_READONLY))) return false;
            nativeEdit=nativeEdit && GetFocus()==window
                && GetWindowThreadProcessId(window,nullptr)==GetCurrentThreadId();
            if (nativeEdit && SendMessageW(window,EM_GETPASSWORDCHAR,0,0)) return false;
        }
    }
    TF_SELECTION sel{};
    ULONG n{};
    if (FAILED(ctx->GetSelection(ec,TF_DEFAULT_SELECTION,1,&sel,&n)) || n!=1 || !sel.range) return false;
    ComPtr<ITfRange> range;
    range.Attach(sel.range);
    ComPtr<ITfReadOnlyProperty> property;
    if (FAILED(ctx->GetAppProperty(GUID_PROP_INPUTSCOPE,&property)) || !property) return false;
    VARIANT value{};
    HRESULT hr=property->GetValue(ec,range.Get(),&value);
    // Some plain Windows edit controls return E_FAIL for an absent attribute.
    // Never infer a safe input scope from a failed query on an opaque host.
    bool allow=value.vt==VT_EMPTY && (SUCCEEDED(hr) || (hr==E_FAIL && nativeEdit));
    if (SUCCEEDED(hr) && value.vt==VT_UNKNOWN && value.punkVal) {
        ComPtr<ITfInputScope> scope;
        if (SUCCEEDED(value.punkVal->QueryInterface(IID_PPV_ARGS(&scope)))) {
            InputScope* modes{};
            UINT count{};
            allow=SUCCEEDED(scope->GetInputScopes(&modes,&count)) && (!count || modes);
            for (UINT i=0;allow && i<count;i++)
                if (modes[i]==IS_PASSWORD || modes[i]==IS_NUMERIC_PASSWORD
                    || modes[i]==IS_NUMERIC_PIN || modes[i]==IS_PRIVATE) allow=false;
            CoTaskMemFree(modes);
        }
    }
    VariantClear(&value);
    return allow;
}

class Service final : public ITfTextInputProcessorEx, public ITfKeyEventSink,
    public ITfThreadMgrEventSink, public ITfThreadFocusSink, public ITfCompositionSink, Lifetime {
    ComPtr<ITfThreadMgr> mgr;
    ComPtr<ITfSource> source;
    ComPtr<ITfKeystrokeMgr> keys;
    TfClientId tid=TF_CLIENTID_NULL;
    DWORD focus=TF_INVALID_COOKIE, docs=TF_INVALID_COOKIE;
    bool advised=false;
    ComPtr<ITfContext> context;
    ComPtr<ITfComposition> comp;
    Request request{};

    void forget(bool notify) {
        Request old=request;
        request={};
        if (notify && old.serial) {
            old.key=discard;
            transport::send(old,nullptr);
        }
    }
    void finish(bool notify=true) {
        auto ctx=context;
        auto current=comp;
        comp.Reset();
        context.Reset();
        forget(notify);
        if (!current || !ctx) return;
        ComPtr<Edit> edit;
        edit.Attach(new(std::nothrow) Edit);
        if (!edit) return;
        edit->end=current;
        HRESULT hr=E_FAIL;
        // End the existing range. Never append a second copy on focus changes.
        if (FAILED(ctx->RequestEditSession(tid,edit.Get(),TF_ES_SYNC|TF_ES_READWRITE,&hr))
            || hr==TF_E_SYNCHRONOUS || hr==TS_E_NOLOCK) {
            ctx->RequestEditSession(tid,edit.Get(),TF_ES_ASYNC|TF_ES_READWRITE,&hr);
        }
    }
    bool update(ITfContext* ctx,TfEditCookie ec,ULONG key) {
        if (!request.serial) {
            GUID id{};
            if (FAILED(CoCreateGuid(&id))) return false;
            memcpy(&request.first,&id,8);
            memcpy(&request.second,reinterpret_cast<BYTE*>(&id)+8,8);
            request.count=1;
        }
        ++request.serial;
        request.key=key;
        W0Reply reply{};
        if (!transport::send(request,&reply)) return false;
        if (!comp) {
            ComPtr<ITfInsertAtSelection> insert;
            ComPtr<ITfContextComposition> manager;
            ComPtr<ITfRange> start;
            if (FAILED(ctx->QueryInterface(IID_PPV_ARGS(&insert)))
                || FAILED(ctx->QueryInterface(IID_PPV_ARGS(&manager)))
                || FAILED(insert->InsertTextAtSelection(ec,TF_IAS_QUERYONLY,L"",0,&start))
                || !start || manager->StartComposition(ec,start.Get(),this,&comp)!=S_OK || !comp)
                return false;
            context=ctx;
        }
        auto current=comp;
        ComPtr<ITfRange> range;
        if (FAILED(current->GetRange(&range)) || !range) return false;
        if (key!=VK_RETURN) {
            if (range->SetText(ec,0,reply.text,static_cast<LONG>(reply.length))!=S_OK) return false;
            // A store can accept SetText but leave the insertion point empty.
            // Check our range before collapsing it, without reading the document.
            BOOL empty{};
            if (reply.length && range->IsEmpty(ec,&empty)==S_OK && empty) return false;
        }
        if (SUCCEEDED(range->Collapse(ec,TF_ANCHOR_END))) {
            TF_SELECTION sel{range.Get(),{TF_AE_NONE,FALSE}};
            ctx->SetSelection(ec,1,&sel);
        }
        if (reply.finished && comp) {
            context.Reset();
            comp.Reset();
            forget(false);
            current->EndComposition(ec);
        }
        return true;
    }
    struct Work { Service* self; ITfContext* ctx; ULONG key; bool test; bool secure=false; bool handled=false; };
    static HRESULT apply(void* arg,TfEditCookie ec) {
        auto& w=*static_cast<Work*>(arg);
        if (!safe(w.ctx,ec)) { w.secure=true; return S_FALSE; }
        w.handled=w.test || w.self->update(w.ctx,ec,w.key);
        return w.handled ? S_OK : S_FALSE;
    }
    HRESULT keyDown(ITfContext* ctx,WPARAM vk,bool test,BOOL* eaten) {
        if (!eaten) return E_POINTER;
        *eaten=FALSE;
        if (!ctx || !mgr || disabled(ctx) || disabled(mgr.Get())) {
            if (!test) finish(false);
            return S_OK;
        }
        const bool active=context.Get()==ctx && comp;
        if (!test && context && !active) finish();
        for (int k : {VK_CONTROL,VK_MENU,VK_LWIN,VK_RWIN})
            if (GetKeyState(k)&0x8000) return S_OK;
        ULONG key=0;
        if (vk>='A' && vk<='Z') key=static_cast<ULONG>(vk-'A'+'a');
        else if (active && (vk==VK_RETURN || vk==VK_BACK || vk==VK_SPACE || vk==VK_ESCAPE))
            key=static_cast<ULONG>(vk);
        if (!key || !transport::available()) {
            if (!test && !transport::available()) finish(false);
            return S_OK;
        }
        ComPtr<Edit> edit;
        edit.Attach(new(std::nothrow) Edit);
        if (!edit) return S_OK;
        Work w{this,ctx,key,test};
        edit->data=&w;
        edit->action=apply;
        HRESULT result=E_FAIL;
        const auto hr=ctx->RequestEditSession(tid,edit.Get(),TF_ES_SYNC|(test? TF_ES_READ:TF_ES_READWRITE),&result);
        edit->action=nullptr;
        *eaten=SUCCEEDED(hr) && result==S_OK && w.handled;
        if (!test && !*eaten) finish(!w.secure);
        return S_OK;
    }
public:
    REFS
    STDMETHODIMP QueryInterface(REFIID iid,void** out) override {
        if (!out) return E_POINTER;
        if (iid==IID_IUnknown || iid==__uuidof(ITfTextInputProcessor) || iid==__uuidof(ITfTextInputProcessorEx))
            *out=static_cast<ITfTextInputProcessorEx*>(this);
        else if (iid==__uuidof(ITfKeyEventSink)) *out=static_cast<ITfKeyEventSink*>(this);
        else if (iid==__uuidof(ITfThreadMgrEventSink)) *out=static_cast<ITfThreadMgrEventSink*>(this);
        else if (iid==__uuidof(ITfThreadFocusSink)) *out=static_cast<ITfThreadFocusSink*>(this);
        else if (iid==__uuidof(ITfCompositionSink)) *out=static_cast<ITfCompositionSink*>(this);
        else { *out=nullptr; return E_NOINTERFACE; }
        AddRef();
        return S_OK;
    }
    STDMETHODIMP Activate(ITfThreadMgr* m,TfClientId id) override { return ActivateEx(m,id,0); }
    STDMETHODIMP ActivateEx(ITfThreadMgr* m,TfClientId id,DWORD flags) override {
        if (!m || mgr || (flags&TF_TMAE_SECUREMODE)) return E_INVALIDARG;
        mgr=m;
        tid=id;
        HRESULT hr=mgr.As(&source);
        if (SUCCEEDED(hr)) hr=mgr.As(&keys);
        if (SUCCEEDED(hr)) hr=source->AdviseSink(__uuidof(ITfThreadMgrEventSink),static_cast<ITfThreadMgrEventSink*>(this),&docs);
        if (SUCCEEDED(hr)) hr=source->AdviseSink(__uuidof(ITfThreadFocusSink),static_cast<ITfThreadFocusSink*>(this),&focus);
        if (SUCCEEDED(hr)) {
            hr=keys->AdviseKeyEventSink(id,this,TRUE);
        }
        if (FAILED(hr)) {
            Deactivate();
            return hr;
        }
        advised=true;
        return S_OK;
    }
    STDMETHODIMP Deactivate() override {
        finish();
        if (advised) keys->UnadviseKeyEventSink(tid);
        if (docs!=TF_INVALID_COOKIE) source->UnadviseSink(docs);
        if (focus!=TF_INVALID_COOKIE) source->UnadviseSink(focus);
        docs=focus=TF_INVALID_COOKIE;
        advised=false;
        source.Reset(); keys.Reset(); mgr.Reset();
        return S_OK;
    }
    STDMETHODIMP OnCompositionTerminated(TfEditCookie,ITfComposition* c) override {
        if (comp.Get()==c) { comp.Reset(); context.Reset(); forget(true); }
        return S_OK;
    }
    STDMETHODIMP OnSetFocus(BOOL on) override { if (!on) finish(); return S_OK; }
    STDMETHODIMP OnSetThreadFocus() override { return S_OK; }
    STDMETHODIMP OnKillThreadFocus() override { finish(); return S_OK; }
    STDMETHODIMP OnInitDocumentMgr(ITfDocumentMgr*) override { return S_OK; }
    STDMETHODIMP OnUninitDocumentMgr(ITfDocumentMgr*) override { return S_OK; }
    STDMETHODIMP OnSetFocus(ITfDocumentMgr* now,ITfDocumentMgr* old) override {
        if (now!=old) finish();
        return S_OK;
    }
    STDMETHODIMP OnPushContext(ITfContext* c) override { if (context && c!=context.Get()) finish(); return S_OK; }
    STDMETHODIMP OnPopContext(ITfContext* c) override { if (context.Get()==c) finish(); return S_OK; }
    STDMETHODIMP OnTestKeyDown(ITfContext* c,WPARAM k,LPARAM,BOOL* e) override { return keyDown(c,k,true,e); }
    STDMETHODIMP OnKeyDown(ITfContext* c,WPARAM k,LPARAM,BOOL* e) override { return keyDown(c,k,false,e); }
    STDMETHODIMP OnTestKeyUp(ITfContext*,WPARAM,LPARAM,BOOL* e) override {
        if (!e) return E_POINTER;
        *e=FALSE;
        return S_OK;
    }
    STDMETHODIMP OnKeyUp(ITfContext* c,WPARAM k,LPARAM l,BOOL* e) override { return OnTestKeyUp(c,k,l,e); }
    STDMETHODIMP OnPreservedKey(ITfContext* c,REFGUID,BOOL* e) override { return OnTestKeyUp(c,0,0,e); }
};

class Factory final : public IClassFactory, Lifetime {
public:
    REFS
    STDMETHODIMP QueryInterface(REFIID iid,void** out) override { return one<IClassFactory>(this,iid,out); }
    STDMETHODIMP CreateInstance(IUnknown* outer,REFIID iid,void** out) override {
        if (!out) return E_POINTER;
        *out=nullptr;
        if (outer) return CLASS_E_NOAGGREGATION;
        auto* service=new(std::nothrow) Service;
        if (!service) return E_OUTOFMEMORY;
        HRESULT hr=service->QueryInterface(iid,out);
        service->Release();
        return hr;
    }
    STDMETHODIMP LockServer(BOOL lock) override {
        if (lock) InterlockedIncrement(&live); else InterlockedDecrement(&live);
        return S_OK;
    }
};
}
STDAPI DllCanUnloadNow() { return live==0 ? S_OK : S_FALSE; }
STDAPI DllGetClassObject(REFCLSID id,REFIID iid,void** out) {
    if (!out) return E_POINTER;
    *out=nullptr;
    if (id!=serviceId) return CLASS_E_CLASSNOTAVAILABLE;
    auto* factory=new(std::nothrow) Factory;
    if (!factory) return E_OUTOFMEMORY;
    HRESULT hr=factory->QueryInterface(iid,out);
    factory->Release();
    return hr;
}
