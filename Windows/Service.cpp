#include <initializer_list>
// COM factory adapted from ds-input windows/dllmain.cpp. See LICENSE.ds-input.txt.
#include "Client.h"
#include "Panel.h"
#include "PanelAnchor.h"
#include "Profiles.h"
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
        if(GetPropW(window,L"Retongue.Secret")) return false;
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
    Panel panel;
    PanelAnchor<RECT> anchor;
    HWND anchorHost{};
    ULONG lastFlags{};
    bool selection=false;
    bool busy=false;
    static void panelEvent(void* data,ULONG key) {
        auto* self=static_cast<Service*>(data);
        if(!self || self->busy || !self->context || !self->comp || !self->mgr)return;
        self->AddRef();
        auto ctx=self->context;
        ComPtr<ITfDocumentMgr> doc;
        ComPtr<ITfContext> top;
        if(FAILED(self->mgr->GetFocus(&doc)) || !doc || FAILED(doc->GetTop(&top)) ||
            top.Get()!=ctx.Get() || disabled(ctx.Get()) || disabled(self->mgr.Get())) self->finish(false);
        else if(key==Panel::refreshLayout) {
            ComPtr<Edit> edit;
            edit.Attach(new(std::nothrow) Edit);
            if(edit) {
                edit->action=refresh;
                edit->data=self;
                HRESULT result=E_FAIL;
                self->busy=true;
                ctx->RequestEditSession(self->tid,edit.Get(),TF_ES_SYNC|TF_ES_READ,&result);
                self->busy=false;
                edit->action=nullptr;
            }
        } else {BOOL used=FALSE;self->dispatch(ctx.Get(),key,false,&used);}
        self->Release();
    }
    static bool screenRect(HWND host,RECT& r) {
        POINT a{r.left,r.top},b{r.right,r.bottom};
        if(!host || !ClientToScreen(host,&a) || !ClientToScreen(host,&b))return false;
        r={a.x,a.y,b.x,b.y};
        return true;
    }
    RECT locate(ITfContext* ctx,TfEditCookie ec,ITfRange* range,HWND host) {
        if(host!=anchorHost){anchor={};anchorHost=host;}
        ComPtr<ITfContextView> view;
        RECT bounds{},text{},caret{};
        BOOL clipped=FALSE;
        if(SUCCEEDED(ctx->GetActiveView(&view)) && view) {
            if(view->GetScreenExt(&bounds)!=S_OK)bounds={};
            if(view->GetTextExt(ec,range,&text,&clipped)!=S_OK || clipped)text={};
        }
        RECT client{};
        if(host && GetClientRect(host,&client) && screenRect(host,client) && anchor.valid(client)) {
            RECT intersection{};
            if(anchor.valid(bounds) && IntersectRect(&intersection,&bounds,&client))bounds=intersection;
            else bounds=client;
        }
        GUITHREADINFO info{};info.cbSize=sizeof(info);
        if(host && GetGUIThreadInfo(GetCurrentThreadId(),&info) && info.hwndCaret &&
            (host==info.hwndCaret || IsChild(host,info.hwndCaret)) && screenRect(info.hwndCaret,info.rcCaret))
            caret=info.rcCaret;
        return anchor.resolve(bounds,text,caret);
    }
    // A host may finish laying out the newly written range after the write lock is released.
    static HRESULT refresh(void* data,TfEditCookie ec) {
        auto& self=*static_cast<Service*>(data);
        auto ctx=self.context;
        auto current=self.comp;
        ComPtr<ITfRange> range;
        if(!ctx || !current || !safe(ctx.Get(),ec) || current->GetRange(&range)!=S_OK || !range ||
            (!self.selection && FAILED(range->Collapse(ec,TF_ANCHOR_END))))return S_FALSE;
        auto host=GetFocus();
        if(self.comp.Get()==current.Get() && self.anchorHost==host)
            self.panel.moveTo(self.locate(ctx.Get(),ec,range.Get(),host));
        return S_OK;
    }
    static bool paste(Request& req) {
        if(IsClipboardFormatAvailable(CF_HDROP) || !IsClipboardFormatAvailable(CF_UNICODETEXT))return false;
        for(auto tag:{L"ExcludeClipboardContentFromMonitorProcessing",L"Clipboard Viewer Ignore",L"CanIncludeInClipboardHistory"}){
            auto id=RegisterClipboardFormatW(tag);
            if(id && IsClipboardFormatAvailable(id))return false;
        }
        if(!OpenClipboard(nullptr))return false;
        HANDLE data=GetClipboardData(CF_UNICODETEXT);
        auto p=data?static_cast<const wchar_t*>(GlobalLock(data)):nullptr;
        bool ok=false;
        if(p){
            size_t max=std::min<size_t>(GlobalSize(data)/sizeof(wchar_t),561);
            size_t n=wcsnlen_s(p,max);
            if(n>0 && n<max && !wcspbrk(p,L"\t\n\r\u2028\u2029")) {
                req.size=static_cast<ULONG>(n);memcpy(req.payload,p,n*2);ok=true;
            }
            GlobalUnlock(data);
        }
        CloseClipboard();
        return ok;
    }

    void forget(bool notify) {
        panel.close();lastFlags=0;selection=false;
        anchor={};anchorHost=nullptr;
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
        if(selection && comp) {
            TF_SELECTION sel{}; ULONG n=0;
            if(ctx->GetSelection(ec,TF_DEFAULT_SELECTION,1,&sel,&n)!=S_OK || n!=1 || !sel.range)return false;
            ComPtr<ITfRange> current;current.Attach(sel.range);
            ComPtr<ITfRange> marked; LONG left=1,right=1;
            if(comp->GetRange(&marked)!=S_OK || !marked ||
                current->CompareStart(ec,marked.Get(),TF_ANCHOR_START,&left)!=S_OK || left ||
                current->CompareEnd(ec,marked.Get(),TF_ANCHOR_END,&right)!=S_OK || right)return false;
        }
        if (!request.serial) {
            GUID id{};
            if (FAILED(CoCreateGuid(&id))) return false;
            memcpy(&request.first,&id,8);
            memcpy(&request.second,reinterpret_cast<BYTE*>(&id)+8,8);
            request.count=1;
        }
        Request wire=request;
        if(key==256 && !paste(wire)) return false;
        if(key==261 || key==262) {
            TF_SELECTION sel{};ULONG n=0;
            if(FAILED(ctx->GetSelection(ec,TF_DEFAULT_SELECTION,1,&sel,&n)) || !n || !sel.range)return false;
            ComPtr<ITfRange> range;range.Attach(sel.range);
            wchar_t text[561]{};
            if(FAILED(range->GetText(ec,0,text,561,&n)) || !n || n>560)return false;
            wire.size=n;memcpy(wire.payload,text,n*2);
            selection=true;
        }
        wire.serial=++request.serial;
        wire.key=key;
        W0Reply reply{};
        if (!transport::send(wire,&reply)) return false;
        if (key==260 && !comp) return false;
        lastFlags=reply.flags;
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
        const bool write=!(reply.flags&2) && (!selection || (reply.finished && key==VK_RETURN));
        if (write) {
            if (range->SetText(ec,0,reply.text,static_cast<LONG>(reply.length))!=S_OK) return false;
            BOOL empty{};
            if (reply.length && range->IsEmpty(ec,&empty)==S_OK && empty) return false;
        }
        if ((!selection || write) && SUCCEEDED(range->Collapse(ec,TF_ANCHOR_END)) && write) {
            TF_SELECTION sel{range.Get(),{TF_AE_NONE,FALSE}};
            ctx->SetSelection(ec,1,&sel);
        }
        if (!reply.finished && comp) {
            HWND host=GetFocus();
            RECT rect=locate(ctx,ec,range.Get(),host);
            if(selection && (reply.flags&8)){
                wchar_t preview[384]{};
                StringCchPrintfW(preview,384,L"回车替换 · Esc 取消    %.*s",static_cast<int>(std::min<ULONG>(reply.length,340)),reply.text);
                panel.show(host,rect,preview,reply.flags,panelEvent,this);
            }else panel.show(host,rect,reply.panel,reply.flags,panelEvent,this);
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
        if (busy || (GetKeyState(VK_LWIN)&0x8000) || (GetKeyState(VK_RWIN)&0x8000)) return S_OK;
        bool ctrl=(GetKeyState(VK_CONTROL)&0x8000)!=0;
        bool alt=(GetKeyState(VK_MENU)&0x8000)!=0;
        bool shift=(GetKeyState(VK_SHIFT)&0x8000)!=0;
        ULONG key=0;
        if (ctrl || alt) {
            if(ctrl && !shift && vk=='V' && (active || alt) && !selection)key=256;
            else if(ctrl && alt && !shift && !active && (vk=='T'||vk=='P'))key=vk=='T'?261:262;
            else return S_OK;
            if(!settings::translationEnabled()) {
                if(active && !test)finish();
                return S_OK;
            }
        } else if(active && selection && vk==VK_ESCAPE){if(!test)finish();*eaten=TRUE;return S_OK;}
        else if(active && vk==VK_ESCAPE)key=27;
        else if(active && vk==VK_RETURN)key=shift?259:13;
        else if(active && (vk==VK_DOWN || vk==VK_NEXT))key=(vk==VK_DOWN && (lastFlags&4))?263:257;
        else if(active && (vk==VK_UP || vk==VK_PRIOR))key=(vk==VK_UP && (lastFlags&4))?264:258;
        else if(active && selection){if(!test)finish();return S_OK;}
        else if(vk>='A' && vk<='Z'){
            bool upper=shift!=((GetKeyState(VK_CAPITAL)&1)!=0);
            key=static_cast<ULONG>(vk-'A'+(upper?'A':'a'));
        } else if(active && vk==VK_TAB && (lastFlags&4)) key=9;
        else if(active && (vk==VK_SPACE || vk==VK_BACK)) key=static_cast<ULONG>(vk);
        else if(active && vk>='0' && vk<='9')key=shift?static_cast<ULONG>(")!@#$%^&*("[vk-'0']):static_cast<ULONG>(vk);
        else if(active) {
            switch(vk){
            case VK_OEM_COMMA:key=shift?'<':',';break;
            case VK_OEM_PERIOD:key=shift?'>':'.';break;
            case VK_OEM_1:key=shift?':':';';break;
            case VK_OEM_2:key=shift?'?':'/';break;
            case VK_OEM_7:key=shift?'"':39;break;
            case VK_OEM_MINUS:key=shift?'_':'-';break;
            case VK_OEM_PLUS:key=shift?'+':'=';break;
            }
        }
        return dispatch(ctx,key,test,eaten);
    }
    HRESULT dispatch(ITfContext* ctx,ULONG key,bool test,BOOL* eaten) {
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
        busy=true;
        const auto hr=ctx->RequestEditSession(tid,edit.Get(),TF_ES_SYNC|(test? TF_ES_READ:TF_ES_READWRITE),&result);
        busy=false;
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
