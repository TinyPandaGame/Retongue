#include "Common.h"
#include "Composition.h"
#include <map>
#include <tuple>
#include <mutex>

namespace {
Identity owner;
using Id = std::tuple<ULONG_PTR,LONGLONG,LONGLONG>;
struct Item {
    w0::State state;
    ULONG next=1;
    ULONGLONG touched=GetTickCount64();
};
std::map<Id,Item> items;
std::mutex gate;

bool authorized(HANDLE binding) {
    if (RpcImpersonateClient(binding)) return false;
    HANDLE token{};
    Identity client;
    bool ok=OpenThreadToken(GetCurrentThread(),TOKEN_QUERY,TRUE,&token)
        && client.load(token) && EqualSid(owner.sid(),client.sid()) && owner.session==client.session;
    if (token) CloseHandle(token);
    if (RpcRevertToSelf()) ExitProcess(ERROR_ACCESS_DENIED);
    return ok;
}
}
extern "C" ULONG W0Exchange(handle_t binding, ULONG version, LONGLONG a, LONGLONG b,
                             ULONG serial, ULONG key, ULONG count, W0Reply* reply) try {
#ifdef W0_COUNTER
    // Only the CI executable has this anonymous-data counter.
    static HANDLE event=CreateEventW(nullptr,TRUE,FALSE,L"Local\\Retongue.W0.CI.Request");
    if (event) SetEvent(event);
#endif
    *reply={};
    RPC_CALL_ATTRIBUTES_V2_W attrs{};
    attrs.Version=2;
    attrs.Flags=RPC_QUERY_CLIENT_PID;
    if (!authorized(binding) || RpcServerInqCallAttributesW(binding,&attrs) || !attrs.ClientPID)
        return ERROR_ACCESS_DENIED;
    if (version!=1) return ERROR_REVISION_MISMATCH;
    if (!key) return (serial || count || a || b) ? ERROR_INVALID_DATA : ERROR_SUCCESS;
    if (!serial || (!a && !b) || count!=1) return ERROR_INVALID_DATA;

    const Id id{reinterpret_cast<ULONG_PTR>(attrs.ClientPID),a,b};
    std::lock_guard<std::mutex> lock(gate);
    if (key==discard) { items.erase(id); return ERROR_SUCCESS; }
    if (serial==1 && items.size()<512) items.try_emplace(id);
    auto it=items.find(id);
    if (it==items.end()) return ERROR_INVALID_HANDLE;
    Item& item=it->second;
    if (item.next!=serial || !item.state.step(key)) {
        items.erase(it);
        return ERROR_INVALID_DATA;
    }
    ++item.next;
    item.touched=GetTickCount64();
    reply->length=static_cast<ULONG>(item.state.text.size());
    memcpy(reply->text,item.state.text.data(),reply->length*sizeof(wchar_t));
    reply->finished=item.state.done;
    if (item.state.done) items.erase(it);
    return ERROR_SUCCESS;
} catch (...) { return ERROR_NOT_ENOUGH_MEMORY; }

int WINAPI wWinMain(HINSTANCE,HINSTANCE,PWSTR,int) try {
    if (!owner.init()) return 1;
    LPWSTR sid{};
    if (!ConvertSidToStringSidW(owner.sid(),&sid)) return 2;
    std::wstring dacl=std::wstring(L"D:P(A;;GA;;;")+sid+L")(A;;GA;;;AC)S:(ML;;NW;;;LW)";
    LocalFree(sid);
    PSECURITY_DESCRIPTOR acl{};
    if (!ConvertStringSecurityDescriptorToSecurityDescriptorW(dacl.c_str(),SDDL_REVISION_1,&acl,nullptr)) return 3;
    // The endpoint itself is exclusive. A second launch cannot take it over.
    auto rc=RpcServerUseProtseqEpW(wide(L"ncalrpc"),16,wide(owner.endpoint),acl);
    if (rc) return rc==RPC_S_DUPLICATE_ENDPOINT ? 0 : 4;
    if (RpcServerRegisterIf3(RetongueLocal_v1_0_s_ifspec,nullptr,nullptr,
            RPC_IF_ALLOW_LOCAL_ONLY,16,4096,nullptr,acl) || RpcServerListen(1,16,TRUE)) return 5;
    for (;;) {
        Sleep(5000);
        std::lock_guard<std::mutex> lock(gate);
        for (auto it=items.begin();it!=items.end();) {
            if (GetTickCount64()-it->second.touched>120000) it=items.erase(it);
            else ++it;
        }
    }
} catch (...) { return 6; }
