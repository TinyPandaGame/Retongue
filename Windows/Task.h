#pragma once
#include <taskschd.h>
#include <sddl.h>
#include <wrl/client.h>
#include <string>
using Microsoft::WRL::ComPtr;
namespace startup {
struct B {
    BSTR p;
    explicit B(const wchar_t* s):p(SysAllocString(s)) { if (!p) throw std::bad_alloc(); }
    B(const B&)=delete;
    operator BSTR() const { return p; }
    ~B(){ SysFreeString(p); }
};
inline std::wstring user() {
    alignas(TOKEN_USER) BYTE data[sizeof(TOKEN_USER)+SECURITY_MAX_SID_SIZE]{};
    DWORD bytes{};
    LPWSTR sid{};
    if (!GetTokenInformation(GetCurrentProcessToken(),TokenUser,data,sizeof(data),&bytes)
        || !ConvertSidToStringSidW(reinterpret_cast<TOKEN_USER*>(data)->User.Sid,&sid)) return {};
    std::wstring value(sid);
    LocalFree(sid);
    return value;
}
inline DWORD error=ERROR_GEN_FAILURE;
inline bool success(HRESULT hr) {
    if (SUCCEEDED(hr)) return true;
    error=static_cast<DWORD>(hr);
    return false;
}
inline bool connect(ComPtr<ITaskFolder>& root) {
    VARIANT none{};
    ComPtr<ITaskService> service;
    return success(CoCreateInstance(CLSID_TaskScheduler,nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&service)))
        && success(service->Connect(none,none,none,none)) && success(service->GetFolder(B(L"\\"),&root));
}
inline bool startExisting() {
    auto sid=user();
    if(sid.empty())return false;
    ComPtr<ITaskFolder> root;
    ComPtr<IRegisteredTask> task;
    ComPtr<IRunningTask> running;
    VARIANT none{};
    return connect(root) && success(root->GetTask(B((L"Retongue-W0-"+sid).c_str()),&task))
        && success(task->Run(none,&running));
}
inline bool configure(const std::wstring& exe,bool add) {
    auto sid=user();
    if (sid.empty()) return false;
    B name((L"Retongue-W0-"+sid).c_str());
    VARIANT none{};
    ComPtr<ITaskFolder> root;
    ComPtr<IRegisteredTask> task;
    if (!connect(root)) return false;
    if (!add) {
        auto hr=root->GetTask(name,&task);
        if (hr==HRESULT_FROM_WIN32(ERROR_FILE_NOT_FOUND)) return true;
        if (!success(hr)) return false;
        task->put_Enabled(VARIANT_FALSE);
        task->Stop(0);
        return success(root->DeleteTask(name,0));
    }
    // Periodic recovery covers forced exits not reported as task failures.
    if (exe.find_first_of(L"<>&")!=std::wstring::npos) return false;
    auto xml=std::wstring(L"<Task version='1.3' xmlns='http://schemas.microsoft.com/windows/2004/02/mit/task'>")
        + L"<Triggers><LogonTrigger><UserId>"+sid+
        L"</UserId></LogonTrigger><TimeTrigger><Repetition><Interval>PT1M</Interval></Repetition>"
        L"<StartBoundary>2024-01-01T00:00:00</StartBoundary></TimeTrigger></Triggers>"
        L"<Principals><Principal id='Owner'><UserId>"+sid+L"</UserId>"
        L"<LogonType>InteractiveToken</LogonType><RunLevel>LeastPrivilege</RunLevel></Principal></Principals>"
        L"<Settings><MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>"
        L"<DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>"
        L"<StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>"
        L"<ExecutionTimeLimit>PT0S</ExecutionTimeLimit></Settings>"
        L"<Actions Context='Owner'><Exec><Command>"+exe+L"</Command></Exec></Actions></Task>";
    ComPtr<IRunningTask> running;
    B who(sid.c_str());
    VARIANT account{};
    account.vt=VT_BSTR;
    account.bstrVal=who;
    return success(root->RegisterTask(name,B(xml.c_str()),TASK_CREATE_OR_UPDATE,account,none,
              TASK_LOGON_INTERACTIVE_TOKEN,none,&task)) && success(task->Run(none,&running));
}
}
