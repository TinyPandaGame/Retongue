#include "Common.h"
#include "Settings.h"
#include "Dictionary.h"
#include <map>
#include <tuple>
#include <mutex>

namespace {
Identity owner;
using Id = std::tuple<ULONG_PTR,LONGLONG,LONGLONG>;
struct Item {
    Editor* state=rt_create(settings::current.from,settings::current.effectiveTo(),settings::current.scene,
                            settings::current.translationEnabled && settings::current.cloud,dictionary::lookup,
                            utf8(settings::current.styles[settings::current.scene]).c_str());
    ~Item(){rt_drop(state);}
    Item()=default;
    Item(const Item&)=delete;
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
                             ULONG serial, ULONG key, ULONG count, ULONG size, wchar_t* payload, W0Reply* reply) try {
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
    if (version!=2) return ERROR_REVISION_MISMATCH;
    if(size>560 || ((size!=0)!=(key==256 || key==261 || key==262)))return ERROR_INVALID_DATA;
    if (!key) return (serial || count || a || b) ? ERROR_INVALID_DATA : ERROR_SUCCESS;
    if (!serial || (!a && !b) || count!=1) return ERROR_INVALID_DATA;

    const Id id{reinterpret_cast<ULONG_PTR>(attrs.ClientPID),a,b};
    std::lock_guard<std::mutex> lock(gate);
    if (key==discard) { items.erase(id); return ERROR_SUCCESS; }
    if (serial==1 && items.size()<512) items.try_emplace(id);
    auto it=items.find(id);
    if (it==items.end()) return ERROR_INVALID_HANDLE;
    Item& item=it->second;
    if (item.next!=serial || !rt_step(item.state,key,size?payload:L"",size,reply)) {
        items.erase(it);
        return ERROR_INVALID_DATA;
    }
    if(reply->flags&128u) {
        reply->flags&=~128u;
        wchar_t result[1024]{};
        int n=LCMapStringEx(L"zh-CN",settings::current.to?LCMAP_TRADITIONAL_CHINESE:LCMAP_SIMPLIFIED_CHINESE,
            reply->text,static_cast<int>(reply->length),result,1024,nullptr,nullptr,0);
        if(n<=0){items.erase(it);return ERROR_INVALID_DATA;}
        memcpy(reply->text,result,static_cast<size_t>(n)*2);reply->length=static_cast<ULONG>(n);
    }
    ++item.next;
    item.touched=GetTickCount64();
    if (reply->finished) items.erase(it);
    return ERROR_SUCCESS;
} catch (...) { return ERROR_NOT_ENOUGH_MEMORY; }

inline void settings::beforeConfigure() {
    std::lock_guard<std::mutex> lock(gate);
    items.clear();
    current.cloud=false;
}
inline void settings::apply(const Options& o) {
    std::lock_guard<std::mutex> lock(gate);
    items.clear();
    current=o;
}
void expire() {
    std::lock_guard<std::mutex> lock(gate);
    for(auto it=items.begin();it!=items.end();) {
        if(GetTickCount64()-it->second.touched>120000) it=items.erase(it);
        else ++it;
    }
}
#include "Tray.h"

int WINAPI wWinMain(HINSTANCE h,HINSTANCE,PWSTR args,int) try {
    wchar_t path[MAX_PATH]{};
    auto n=GetModuleFileNameW(nullptr,path,MAX_PATH);
    if(!n || n>=MAX_PATH) return 1;
    auto base=std::wstring(path).substr(0,std::wstring(path).find_last_of(L"\\"));
    if(!SetCurrentDirectoryW(base.c_str())) return 1;
    if(!wcscmp(args,L"/prepare")) {
        if(!dictionary::init("data","data",true)) return 11;
        char results[5][256]{};
        bool ok=dictionary::lookup(0,"nihao",0,results[0]) &&
            dictionary::lookup(1,"ceshi",0,results[0]) && dictionary::lookup(2,"neihou",0,results[0]);
        dictionary::close();
        return ok?0:12;
    }
    if(!wcscmp(args,launcher::arguments)) {
        if(FAILED(CoInitializeEx(nullptr,COINIT_APARTMENTTHREADED)))return 9;
        bool opened=launcher::show(path);
        CoUninitialize();
        return opened?0:9;
    }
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
    if(!dictionary::init("data","data",false)) return 10;
    settings::apply(settings::load());
    if (RpcServerRegisterIf3(RetongueLocal_v2_0_s_ifspec,nullptr,nullptr,
            RPC_IF_ALLOW_LOCAL_ONLY,16,4096,nullptr,acl) || RpcServerListen(1,16,TRUE)) return 5;
    return tray::run(h);
} catch (...) { return 6; }
