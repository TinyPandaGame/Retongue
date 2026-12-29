#pragma once
#include "Common.h"
#include <new>
extern "C" IMAGE_DOS_HEADER __ImageBase;

inline ULONG exchangeRaw(handle_t binding, const Request* r, W0Reply* reply) {
    ULONG status=ERROR_INVALID_DATA;
    RpcTryExcept {
        status=W0Exchange(binding,r->version,r->first,r->second,r->serial,r->key,r->count,r->size,const_cast<wchar_t*>(r->payload),reply);
    } RpcExcept(RpcExceptionFilter(RpcExceptionCode())) {
        status=RpcExceptionCode();
    } RpcEndExcept
    return status;
}

inline ULONG exchangeLocal(const Request& r,W0Reply& reply) {
    Identity id;
    if (!id.init()) return ERROR_NO_TOKEN;
    RPC_WSTR addr{};
    RPC_BINDING_HANDLE h{};
    auto rc=RpcStringBindingComposeW(nullptr,wide(L"ncalrpc"),nullptr,wide(id.endpoint),nullptr,&addr);
    if (rc) return rc;
    rc=RpcBindingFromStringBindingW(addr,&h);
    RpcStringFreeW(&addr);
    if (rc) return rc;
    RPC_SECURITY_QOS_V3_W qos{};
    qos.Version=3;
    qos.ImpersonationType=RPC_C_IMP_LEVEL_IDENTIFY;
    qos.IdentityTracking=RPC_C_QOS_IDENTITY_STATIC;
    qos.Sid=id.sid();
    rc=RpcBindingSetAuthInfoExW(h,nullptr,RPC_C_AUTHN_LEVEL_PKT_PRIVACY,RPC_C_AUTHN_WINNT,
        nullptr,RPC_C_AUTHZ_NONE,reinterpret_cast<RPC_SECURITY_QOS*>(&qos));
    if (!rc) rc=RpcBindingSetOption(h,RPC_C_OPT_CALL_TIMEOUT,50);
    ULONG status=rc ? static_cast<ULONG>(rc) : exchangeRaw(h,&r,&reply);
    RpcBindingFree(&h);
    return status;
}

// The worker owns a copy. A timed-out edit can never write to the TSF thread.
namespace transport {
inline volatile LONG offline=0;
inline bool available() { return InterlockedCompareExchange(&offline,0,0)==0; }
struct Call {
    HANDLE ready=CreateEventW(nullptr,TRUE,FALSE,nullptr);
    LONG refs=1;
    Request request{};
    W0Reply result{};
    bool ok=false;
    void release() {
        if (!InterlockedDecrement(&refs)) {
            if (ready) CloseHandle(ready);
            delete this;
        }
    }
};
inline void CALLBACK worker(PTP_CALLBACK_INSTANCE,void* arg) {
    auto* job=static_cast<Call*>(arg);
    W0Reply& out=job->result;
    ULONG rc=exchangeLocal(job->request,out);
    job->ok=!rc && out.length<=1024 && out.finished<=1 && (out.flags>>4)<=5 && out.panel[383]==0 && (out.length || out.finished);
    const bool retry=rc && rc!=ERROR_INVALID_DATA && rc!=ERROR_INVALID_HANDLE
        && !InterlockedCompareExchange(&offline,1,0);
    SetEvent(job->ready);
    job->release();
    if (retry) {
        // Bound the lifetime of a pinned module after uninstall.
        for (int i=0;i<120;++i) {
            Sleep(250);
            W0Reply probe{};
            if (!exchangeLocal(Request{},probe)) break;
        }
        InterlockedExchange(&offline,0);
    }
}
inline bool send(Request r, W0Reply* out) {
    if (!available()) return false;
    const auto start=GetTickCount64();
    Call* job=new(std::nothrow) Call;
    if (!job) return false;
    job->request=r;
    TP_CALLBACK_ENVIRON env;
    InitializeThreadpoolEnvironment(&env);
    SetThreadpoolCallbackLibrary(&env,reinterpret_cast<HMODULE>(&__ImageBase));
    InterlockedIncrement(&job->refs);
    bool sent=job->ready && TrySubmitThreadpoolCallback(worker,job,&env);
    DestroyThreadpoolEnvironment(&env);
    bool ok=false;
    if (!sent) job->release();
    else if (out) {
        auto elapsed=GetTickCount64()-start;
        if (elapsed<50 && WaitForSingleObject(job->ready,50-static_cast<DWORD>(elapsed))==WAIT_OBJECT_0
            && job->ok) {
            *out=job->result;
            ok=true;
        }
    }
    job->release();
    return ok;
}
}
