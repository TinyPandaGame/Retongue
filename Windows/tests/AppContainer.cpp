// Windows SDK only. No TSF registration, keystrokes, desktop or package dependencies.
// Test a desktop pipe server and an AppContainer with no network capabilities.
#define WIN32_LEAN_AND_MEAN
#define _WIN32_WINNT 0x0A00
#include <windows.h>
#include <userenv.h>
#include <sddl.h>
#include <aclapi.h>
#include <cstdio>
#include <string>
#include <vector>

namespace {
int error(const char* event, DWORD code = GetLastError()) {
    std::printf("%s error=%lu\n", event, code);
    return 1;
}
struct Handle {
    HANDLE h;
    ~Handle() { if (h && h != INVALID_HANDLE_VALUE) CloseHandle(h); }
};
struct Profile {
    std::wstring name;
    PSID sid{};
    ~Profile() {
        if (sid) {
            FreeSid(sid);
            DeleteAppContainerProfile(name.c_str());
        }
    }
};
int client(const wchar_t* name, bool sandbox) {
    DWORD ac = 0, n = 0;
    if (!GetTokenInformation(GetCurrentProcessToken(), TokenIsAppContainer, &ac,
                             sizeof(ac), &n) || (ac != 0) != sandbox) return 20;
    Handle pipe{CreateFileW(name, FILE_READ_DATA | FILE_WRITE_DATA | SYNCHRONIZE,
        0, nullptr, OPEN_EXISTING, SECURITY_SQOS_PRESENT | SECURITY_IDENTIFICATION, nullptr)};
    if (pipe.h == INVALID_HANDLE_VALUE) return 1000 + static_cast<int>(GetLastError());
    BYTE ping = 1;
    if (!WriteFile(pipe.h, &ping, 1, &n, nullptr) || n != 1) return 21;
    return 0;
}
int run(const wchar_t* executable) {
    const auto suffix = std::to_wstring(GetCurrentProcessId()) + L"." + std::to_wstring(GetTickCount64());
    Profile profile{L"Retongue.W0." + suffix};
    HRESULT hr = CreateAppContainerProfile(profile.name.c_str(), L"Retongue W0", L"IPC test",
                                           nullptr, 0, &profile.sid);
    if (FAILED(hr)) return error("profile", static_cast<DWORD>(hr));
    // Give the disposable profile read/execute rights only to this disposable probe binary.
    EXPLICIT_ACCESSW grant{};
    grant.grfAccessPermissions = FILE_GENERIC_READ | FILE_GENERIC_EXECUTE;
    grant.grfAccessMode = GRANT_ACCESS;
    grant.Trustee.TrusteeForm = TRUSTEE_IS_SID;
    grant.Trustee.ptstrName = static_cast<LPWSTR>(profile.sid);
    PACL oldAcl{}, acl{};
    PSECURITY_DESCRIPTOR descriptor{};
    std::wstring path(executable);
    DWORD rc = GetNamedSecurityInfoW(path.data(), SE_FILE_OBJECT, DACL_SECURITY_INFORMATION,
        nullptr, nullptr, &oldAcl, nullptr, &descriptor);
    if (rc != ERROR_SUCCESS) return error("get-acl",rc);
    rc = SetEntriesInAclW(1, &grant, oldAcl, &acl);
    if (rc == ERROR_SUCCESS)
        rc = SetNamedSecurityInfoW(path.data(), SE_FILE_OBJECT, DACL_SECURITY_INFORMATION,
                                     nullptr, nullptr, acl, nullptr);
    LocalFree(acl);
    LocalFree(descriptor);
    if (rc != ERROR_SUCCESS) return error("grant-execute",rc);
    std::wstring name = L"\\\\.\\pipe\\LOCAL\\Retongue.W0." + suffix;
    // The normal user's SID and the restricted package SID must both pass the access check.
    alignas(TOKEN_USER) BYTE buffer[512]{};
    DWORD size{};
    if (!GetTokenInformation(GetCurrentProcessToken(),TokenUser,buffer,sizeof(buffer),&size))
        return error("user");
    LPWSTR sid{};
    if (!ConvertSidToStringSidW(reinterpret_cast<TOKEN_USER*>(buffer)->User.Sid,&sid))
        return error("sid");
    LPWSTR package{};
    if (!ConvertSidToStringSidW(profile.sid, &package)) {
        LocalFree(sid);
        return error("package-sid");
    }
    std::wstring sddl = std::wstring(L"D:P(A;;GA;;;") + sid +
        L")(A;;0x00100003;;;" + package + L")S:(ML;;NW;;;LW)";
    LocalFree(package);
    LocalFree(sid);
    if (!ConvertStringSecurityDescriptorToSecurityDescriptorW(sddl.c_str(),SDDL_REVISION_1,
                                                             &descriptor,nullptr))
        return error("descriptor");
    SECURITY_ATTRIBUTES security{sizeof(SECURITY_ATTRIBUTES),descriptor,FALSE};
    Handle server{CreateNamedPipeW(name.c_str(),PIPE_ACCESS_DUPLEX | FILE_FLAG_FIRST_PIPE_INSTANCE,
        PIPE_TYPE_MESSAGE | PIPE_READMODE_MESSAGE | PIPE_REJECT_REMOTE_CLIENTS,1,128,128,0,&security)};
    DWORD last=GetLastError();
    LocalFree(descriptor);
    if (server.h == INVALID_HANDLE_VALUE) return error("create-pipe",last);
    // Positive control. Use the same path, API and access flags before starting
    // the isolated process. The control owns its own server instance.
    if (int rcControl = client(name.c_str(), false)) return error("desktop-client", static_cast<DWORD>(rcControl));
    DWORD count{};
    BYTE control{};
    if (!ReadFile(server.h,&control,1,&count,nullptr) || count!=1 || control!=1)
        return error("desktop-read");
    if (!DisconnectNamedPipe(server.h)) return error("disconnect");
    CloseHandle(server.h);
    server.h = INVALID_HANDLE_VALUE;
    if (!ConvertStringSecurityDescriptorToSecurityDescriptorW(sddl.c_str(),SDDL_REVISION_1,
                                                             &descriptor,nullptr))
        return error("new-descriptor");
    security.lpSecurityDescriptor = descriptor;
    server.h=CreateNamedPipeW(name.c_str(),PIPE_ACCESS_DUPLEX | FILE_FLAG_FIRST_PIPE_INSTANCE,
        PIPE_TYPE_MESSAGE | PIPE_READMODE_MESSAGE | PIPE_REJECT_REMOTE_CLIENTS,1,128,128,0,&security);
    last=GetLastError();
    LocalFree(descriptor);
    if (server.h == INVALID_HANDLE_VALUE) return error("recreate-pipe",last);
    std::puts("PASS desktop local pipe, same name and access");
    SECURITY_CAPABILITIES capabilities{};
    capabilities.AppContainerSid = profile.sid;
    SIZE_T bytes{};
    InitializeProcThreadAttributeList(nullptr,1,0,&bytes);
    std::vector<BYTE> storage(bytes);
    STARTUPINFOEXW si{};
    si.StartupInfo.cb = sizeof(si);
    si.lpAttributeList = reinterpret_cast<PPROC_THREAD_ATTRIBUTE_LIST>(storage.data());
    if (!InitializeProcThreadAttributeList(si.lpAttributeList,1,0,&bytes)) return error("attributes");
    PROCESS_INFORMATION pi{};
    std::wstring command = L"\"" + path + L"\" " + name;
    BOOL ok=UpdateProcThreadAttribute(si.lpAttributeList,0,PROC_THREAD_ATTRIBUTE_SECURITY_CAPABILITIES,
         &capabilities,sizeof(capabilities),nullptr,nullptr) &&
         CreateProcessW(path.c_str(),command.data(),nullptr,nullptr,FALSE,
            EXTENDED_STARTUPINFO_PRESENT,nullptr,L"C:\\Windows\\System32",&si.StartupInfo,&pi);
    last=GetLastError();
    DeleteProcThreadAttributeList(si.lpAttributeList);
    if (!ok) return error("create-sandbox",last);
    Handle process{pi.hProcess}, thread{pi.hThread};
    if (WaitForSingleObject(process.h,5000)!=WAIT_OBJECT_0) {
        TerminateProcess(process.h,1);
        WaitForSingleObject(process.h,1000);
        return error("child-timeout",WAIT_TIMEOUT);
    }
    DWORD result{};
    if (!GetExitCodeProcess(process.h,&result)) return error("exit");
    if (result >= 1000 && result <= 66535) return error("sandbox-open-pipe",result-1000);
    if (result) return error("sandbox-child",result);
    DWORD available{};
    if (!PeekNamedPipe(server.h,nullptr,0,nullptr,&available,nullptr) || available!=1)
        return error("server-peek");
    BYTE ping{};
    if (!ReadFile(server.h,&ping,1,&size,nullptr) || size!=1 || ping!=1)
        return error("server-read");
    std::puts("PASS AppContainer -> desktop local pipe, fixed byte, no capabilities");
    return 0;
}
}
int wmain(int argc,wchar_t** argv) try {
    if (argc==2) return client(argv[1], true);
    wchar_t path[MAX_PATH]{};
    DWORD n=GetModuleFileNameW(nullptr,path,MAX_PATH);
    if (!n || n>=MAX_PATH) return error("probe-path");
    return run(path);
} catch (...) {return error("probe-exception",ERROR_UNHANDLED_EXCEPTION);}
