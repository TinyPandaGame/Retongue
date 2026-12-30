#pragma once
#define NOMINMAX
#include <windows.h>
#include <rpc.h>
#include <rpcasync.h>
#include <sddl.h>
#include <strsafe.h>
#include "w0.h"

extern "C" void* __RPC_USER midl_user_allocate(size_t n) { return malloc(n); }
extern "C" void __RPC_USER midl_user_free(void* p) { free(p); }

inline RPC_WSTR wide(const wchar_t* s) {
    return reinterpret_cast<RPC_WSTR>(const_cast<wchar_t*>(s));
}
struct Identity {
    alignas(TOKEN_USER) BYTE data[sizeof(TOKEN_USER)+SECURITY_MAX_SID_SIZE]{};
    DWORD session{};
    PSID sid() { return reinterpret_cast<TOKEN_USER*>(data)->User.Sid; }
    bool load(HANDLE token) {
        DWORD n{};
        return GetTokenInformation(token,TokenUser,data,sizeof(data),&n)
            && GetTokenInformation(token,TokenSessionId,&session,sizeof(session),&n);
    }
    wchar_t endpoint[240]{};
    bool init() {
        LPWSTR s{};
        if (!load(GetCurrentProcessToken()) || !ConvertSidToStringSidW(sid(),&s)) return false;
        auto hr=StringCchPrintfW(endpoint,240,L"Retongue.W0.%s.%lu",s,session);
        LocalFree(s);
        return SUCCEEDED(hr);
    }
};
constexpr ULONG ping = 0, discard = 1;
struct Request {
    ULONG version=2;
    LONGLONG first=0, second=0;
    ULONG serial=0, key=ping, count=0;
    ULONG size=0;
    wchar_t payload[560]{};
};
