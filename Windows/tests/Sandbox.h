#pragma once
#include <userenv.h>
#include <string>

// Run the actual generated RPC client under a disposable AppContainer token.
inline int sandbox() {
    auto name=L"Retongue.W0.Test."+std::to_wstring(GetCurrentProcessId());
    PSID sid{};
    if (FAILED(CreateAppContainerProfile(name.c_str(),L"Retongue W0",L"CI",nullptr,0,&sid))) return 1;
    wchar_t src[MAX_PATH]{},tmp[MAX_PATH]{};
    assert(GetModuleFileNameW(nullptr,src,MAX_PATH) && GetTempPathW(MAX_PATH,tmp));
    auto dst=tmp+name+L".exe";
    assert(CopyFileW(src,dst.c_str(),TRUE));
    LPWSTR str{};
    assert(ConvertSidToStringSidW(sid,&str));
    auto permissions=std::wstring(L"D:P(A;;FA;;;OW)(A;;FRFX;;;")+str+L")";
    LocalFree(str);
    PSECURITY_DESCRIPTOR acl{};
    assert(ConvertStringSecurityDescriptorToSecurityDescriptorW(permissions.c_str(),SDDL_REVISION_1,&acl,nullptr));
    assert(SetFileSecurityW(dst.c_str(),DACL_SECURITY_INFORMATION,acl));
    LocalFree(acl);
    SIZE_T bytes{};
    InitializeProcThreadAttributeList(nullptr,1,0,&bytes);
    STARTUPINFOEXW si{};
    si.StartupInfo.cb=sizeof(si);
    si.lpAttributeList=static_cast<LPPROC_THREAD_ATTRIBUTE_LIST>(malloc(bytes));
    SECURITY_CAPABILITIES caps{};
    caps.AppContainerSid=sid;
    assert(si.lpAttributeList && InitializeProcThreadAttributeList(si.lpAttributeList,1,0,&bytes));
    assert(UpdateProcThreadAttribute(si.lpAttributeList,0,PROC_THREAD_ATTRIBUTE_SECURITY_CAPABILITIES,
        &caps,sizeof(caps),nullptr,nullptr));
    PROCESS_INFORMATION pi{};
    auto cmd=L"\""+dst+L"\" sandbox";
    BOOL ok=CreateProcessW(dst.c_str(),cmd.data(),nullptr,nullptr,FALSE,EXTENDED_STARTUPINFO_PRESENT,
        nullptr,nullptr,&si.StartupInfo,&pi);
    DWORD status=GetLastError();
    if (ok) {
        if (WaitForSingleObject(pi.hProcess,10000)==WAIT_TIMEOUT) TerminateProcess(pi.hProcess,ERROR_TIMEOUT);
        WaitForSingleObject(pi.hProcess,2000);
        GetExitCodeProcess(pi.hProcess,&status);
        CloseHandle(pi.hProcess);
        CloseHandle(pi.hThread);
    }
    DeleteProcThreadAttributeList(si.lpAttributeList);
    free(si.lpAttributeList);
    FreeSid(sid);
    assert(SUCCEEDED(DeleteAppContainerProfile(name.c_str())));
    assert(DeleteFileW(dst.c_str()));
    printf("W0 sandbox %zu-bit code %lu\n",8*sizeof(void*),status);
    return static_cast<int>(status);
}
