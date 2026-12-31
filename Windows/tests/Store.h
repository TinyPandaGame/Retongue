#pragma once
#include <textstor.h>
#include <initguid.h>
#include <inputscope.h>
#include <wrl/client.h>
#include <string>
#include <algorithm>
using Microsoft::WRL::ComPtr;

// Minimal in-memory host. Windows owns the TSF context, lock and ranges.
struct Store final : ITextStoreACP, ITfContextOwnerCompositionSink, ITfInputScope {
    bool sensitive=false, requested=false;
    bool provideScope=true, ignoreWrite=false;
    bool layoutPending=false;
    RECT textExt{0,0,12,18};
    STDMETHODIMP GetInputScopes(InputScope** scopes,UINT* n) override {
        *scopes=static_cast<InputScope*>(CoTaskMemAlloc(sizeof(InputScope)));
        if (!*scopes) return E_OUTOFMEMORY;
        **scopes=sensitive ? IS_PASSWORD:IS_DEFAULT;
        *n=1;
        return S_OK;
    }
    STDMETHODIMP GetPhrase(BSTR**,UINT*) override { return E_NOTIMPL; }
    STDMETHODIMP GetRegularExpression(BSTR*) override { return E_NOTIMPL; }
    STDMETHODIMP GetSRGS(BSTR*) override { return E_NOTIMPL; }
    STDMETHODIMP GetXML(BSTR*) override { return E_NOTIMPL; }

    LONG refs=1;
    ComPtr<ITextStoreACPSink> sink;
    TS_SELECTION_ACP sel{0,0,{TS_AE_NONE,FALSE}};
    std::wstring text;
    int ends=0;
    bool locked=false;
    HWND hwnd{};
    explicit Store(bool secret=false) {
        sensitive=secret;
        hwnd=CreateWindowW(L"EDIT",L"",WS_POPUP|(secret?ES_PASSWORD:0),0,0,300,50,nullptr,nullptr,GetModuleHandle(nullptr),nullptr);
    }
    ~Store(){ DestroyWindow(hwnd); }
    ULONG STDMETHODCALLTYPE AddRef() override { return ++refs; }
    ULONG STDMETHODCALLTYPE Release() override { auto n=--refs; if (!n) delete this; return n; }
    STDMETHODIMP QueryInterface(REFIID iid,void** p) override {
        *p=nullptr;
        if (iid==IID_IUnknown || iid==__uuidof(ITextStoreACP)) *p=static_cast<ITextStoreACP*>(this);
        else if (iid==__uuidof(ITfContextOwnerCompositionSink)) *p=static_cast<ITfContextOwnerCompositionSink*>(this);
        else if (iid==__uuidof(ITfInputScope)) *p=static_cast<ITfInputScope*>(this);
        else return E_NOINTERFACE;
        AddRef();
        return S_OK;
    }
    STDMETHODIMP OnStartComposition(ITfCompositionView*,BOOL* ok) override { *ok=TRUE; return S_OK; }
    STDMETHODIMP OnUpdateComposition(ITfCompositionView*,ITfRange*) override { return S_OK; }
    STDMETHODIMP OnEndComposition(ITfCompositionView*) override { ++ends; return S_OK; }
    STDMETHODIMP AdviseSink(REFIID,IUnknown* p,DWORD) override { return p->QueryInterface(IID_PPV_ARGS(sink.ReleaseAndGetAddressOf())); }
    STDMETHODIMP UnadviseSink(IUnknown*) override { sink.Reset(); return S_OK; }
    STDMETHODIMP RequestLock(DWORD flags,HRESULT* out) override {
        if (locked || !sink) { *out=TS_E_SYNCHRONOUS; return S_OK; }
        locked=true;
        *out=sink->OnLockGranted(flags);
        locked=false;
        return S_OK;
    }
    STDMETHODIMP GetStatus(TS_STATUS* s) override { *s={0,TS_SS_NOHIDDENTEXT}; return S_OK; }
    STDMETHODIMP QueryInsert(LONG a,LONG b,ULONG,LONG* x,LONG* y) override { *x=a; *y=b; return S_OK; }
    STDMETHODIMP GetSelection(ULONG,ULONG n,TS_SELECTION_ACP* s,ULONG* count) override {
        *count=n?1:0; if (n) *s=sel; return S_OK;
    }
    STDMETHODIMP SetSelection(ULONG,const TS_SELECTION_ACP* s) override { sel=*s; return S_OK; }
    STDMETHODIMP GetText(LONG a,LONG b,WCHAR* buf,ULONG cap,ULONG* got,TS_RUNINFO* run,
                        ULONG runs,ULONG* used,LONG* next) override {
        if (b<0) b=static_cast<LONG>(text.size());
        if (a<0 || b<a || static_cast<size_t>(b)>text.size()) return TS_E_INVALIDPOS;
        ULONG n=static_cast<ULONG>(b-a);
        if (cap) n=std::min(n,cap);
        if (got) *got=cap?n:0;
        if (cap && n) text.copy(buf,n,a);
        if (used) *used=runs && n ? 1:0;
        if (runs && n) *run={n,TS_RT_PLAIN};
        *next=a+static_cast<LONG>(n);
        return S_OK;
    }
    STDMETHODIMP SetText(DWORD,LONG a,LONG b,const WCHAR* p,ULONG n,TS_TEXTCHANGE* change) override {
        if (a<0 || b<a || static_cast<size_t>(b)>text.size()) return TS_E_INVALIDPOS;
        if (ignoreWrite) {
            if (change) *change={a,b,b};
            return S_OK;
        }
        text.replace(a,b-a,p?p:L"",n);
        SetWindowTextW(hwnd,text.c_str());
        sel.acpStart=sel.acpEnd=a+static_cast<LONG>(n);
        if (change) *change={a,b,sel.acpEnd};
        return S_OK;
    }
    STDMETHODIMP InsertTextAtSelection(DWORD flags,const WCHAR* p,ULONG n,LONG* a,LONG* b,TS_TEXTCHANGE* change) override {
        if (a) *a=sel.acpStart;
        if (b) *b=sel.acpEnd;
        if (flags&TS_IAS_QUERYONLY) return S_OK;
        auto hr=SetText(0,sel.acpStart,sel.acpEnd,p,n,change);
        if (b) *b=sel.acpEnd;
        return hr;
    }
    STDMETHODIMP GetFormattedText(LONG,LONG,IDataObject**) override { return E_NOTIMPL; }
    STDMETHODIMP GetEmbedded(LONG,REFGUID,REFIID,IUnknown**) override { return E_NOTIMPL; }
    STDMETHODIMP QueryInsertEmbedded(const GUID*,const FORMATETC*,BOOL* ok) override { *ok=FALSE; return S_OK; }
    STDMETHODIMP InsertEmbedded(DWORD,LONG,LONG,IDataObject*,TS_TEXTCHANGE*) override { return E_NOTIMPL; }
    STDMETHODIMP InsertEmbeddedAtSelection(DWORD,IDataObject*,LONG*,LONG*,TS_TEXTCHANGE*) override { return E_NOTIMPL; }
    STDMETHODIMP RequestSupportedAttrs(DWORD,ULONG n,const TS_ATTRID* ids) override {
        requested=!n;
        for (ULONG i=0;i<n;++i) if (ids[i]==GUID_PROP_INPUTSCOPE) requested=true;
        return S_OK;
    }
    STDMETHODIMP RequestAttrsAtPosition(LONG,ULONG n,const TS_ATTRID* ids,DWORD f) override { return RequestSupportedAttrs(f,n,ids); }
    STDMETHODIMP RequestAttrsTransitioningAtPosition(LONG,ULONG,const TS_ATTRID*,DWORD) override { return S_OK; }
    STDMETHODIMP FindNextAttrTransition(LONG,LONG b,ULONG,const TS_ATTRID*,DWORD,LONG* next,BOOL* found,LONG* offset) override {
        *next=b; *found=FALSE; *offset=0; return S_OK;
    }
    STDMETHODIMP RetrieveRequestedAttrs(ULONG cap,TS_ATTRVAL* val,ULONG* n) override {
        *n=cap && requested && provideScope ? 1:0;
        if (*n) {
            *val={};
            val->idAttr=GUID_PROP_INPUTSCOPE;
            val->varValue.vt=VT_UNKNOWN;
            val->varValue.punkVal=static_cast<ITfInputScope*>(this);
            AddRef();
            requested=false;
        }
        return S_OK;
    }
    STDMETHODIMP GetEndACP(LONG* n) override { *n=static_cast<LONG>(text.size()); return S_OK; }
    STDMETHODIMP GetActiveView(TsViewCookie* v) override { *v=1; return S_OK; }
    STDMETHODIMP GetACPFromPoint(TsViewCookie,const POINT*,DWORD,LONG*) override { return E_NOTIMPL; }
    STDMETHODIMP GetTextExt(TsViewCookie,LONG,LONG,RECT* r,BOOL* clipped) override {
        if(layoutPending)return TS_E_NOLAYOUT;
        *clipped=FALSE; *r=textExt; return S_OK;
    }
    STDMETHODIMP GetScreenExt(TsViewCookie,RECT* r) override { *r={0,0,300,50}; return S_OK; }
    STDMETHODIMP GetWnd(TsViewCookie,HWND* p) override { *p=hwnd; return S_OK; }
};
