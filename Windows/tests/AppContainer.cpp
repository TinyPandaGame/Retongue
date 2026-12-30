// Private Windows x64 diagnostic. No TSF registration, keyboard access or network.
// Build with the Windows SDK, or use the small ABI declarations on a non-Windows host.
#ifdef PROBE_PORTABLE
#include "ProbeWin64.h"
using OSVERSIONINFOW = OSVERSIONINFOEXW;
extern "C" __declspec(dllimport) long RtlGetVersion(OSVERSIONINFOW*);
#else
#define WIN32_LEAN_AND_MEAN
#define _WIN32_WINNT 0x0A00
#include <windows.h>
#include <userenv.h>
#include <sddl.h>
#include <shellapi.h>
#include <cstdio>
extern "C" __declspec(dllimport) LONG NTAPI RtlGetVersion(OSVERSIONINFOW*);
#endif
#include "ProbeRpc64.h"

static_assert(sizeof(void*) == 8 && sizeof(STARTUPINFOEXW) == 112 &&
              sizeof(SECURITY_CAPABILITIES) == 24 && sizeof(OSVERSIONINFOEXW) == 284);
namespace {
constexpr DWORD untested = 0xffffffff;
constexpr DWORD pathLimit = 1024;

struct Handle {
    HANDLE h;
    ~Handle() { if (h && h != INVALID_HANDLE_VALUE) CloseHandle(h); }
};
struct Text {
    wchar_t value[2048];
    unsigned len;
    Text& add(const wchar_t* s) {
        while (*s && len < 2047) value[len++] = *s++;
        value[len] = 0;
        return *this;
    }
    Text& number(unsigned long long n) {
        if (n >= 10) number(n / 10);
        wchar_t digit[] = {static_cast<wchar_t>(L'0' + n % 10), 0};
        return add(digit);
    }
};
bool same(const wchar_t* a, const wchar_t* b) {
    while (*a && *a == *b) { ++a; ++b; }
    return *a == *b;
}
// All large buffers live in the zero-initialized data segment of each process.
Text profile, clientPath, command, aclText, display;
wchar_t original[pathLimit], temp[pathLimit];
alignas(16) BYTE attributes[4096];
alignas(TOKEN_USER) BYTE userData[512];
OSVERSIONINFOEXW os;
DWORD desktop = untested, sandbox = untested;
DWORD cleanupError;
const wchar_t* stage = L"启动";

#include "LocalRpc.h"

bool isSandbox(bool expected) {
    DWORD ac = 0, bytes = 0;
    return GetTokenInformation(GetCurrentProcessToken(), TokenIsAppContainer,
                               &ac, sizeof(ac), &bytes) && (ac != 0) == expected;
}
DWORD client(const wchar_t* id, bool isolated) {
    if (!isSandbox(isolated)) return invalidToken;
    unsigned n = 0;
    for (; id[n]; ++n)
        if (n >= 40 || id[n] < L'0' || id[n] > L'9') return ERROR_INVALID_DATA;
    if (!n) return ERROR_INVALID_DATA;
    return probe(id);
}

DWORD attempt(PSID package, const wchar_t* id, bool isolated, bool negative = false) {
    STARTUPINFOEXW si{};
    SECURITY_CAPABILITIES caps{};
    caps.AppContainerSid = package;
    si.StartupInfo.cb = isolated ? sizeof(si) : sizeof(si.StartupInfo);
    if (isolated) {
        SIZE_T size = sizeof(attributes);
        si.lpAttributeList = reinterpret_cast<LPPROC_THREAD_ATTRIBUTE_LIST>(attributes);
        if (!InitializeProcThreadAttributeList(si.lpAttributeList, 1, 0, &size)) return GetLastError();
        if (!UpdateProcThreadAttribute(si.lpAttributeList, 0, PROC_THREAD_ATTRIBUTE_SECURITY_CAPABILITIES,
                                       &caps, sizeof(caps), nullptr, nullptr)) {
            DWORD rc = GetLastError();
            DeleteProcThreadAttributeList(si.lpAttributeList);
            return rc;
        }
    }
    command.len = 0;
    command.add(L"\"").add(clientPath.value).add(isolated ? L"\" /sandbox " : L"\" /desktop ").add(id);
    PROCESS_INFORMATION pi{};
    BOOL ok = CreateProcessW(clientPath.value, command.value, nullptr, nullptr, 0,
        CREATE_SUSPENDED | (isolated ? EXTENDED_STARTUPINFO_PRESENT : 0), nullptr, nullptr, &si.StartupInfo, &pi);
    DWORD last = GetLastError();
    if (isolated) DeleteProcThreadAttributeList(si.lpAttributeList);
    if (!ok) return last;
    Handle process{pi.hProcess}, thread{pi.hThread};
    DWORD rc = exchange(pi, isolated, negative);
    if (rc && WaitForSingleObject(pi.hProcess, 0) == WAIT_TIMEOUT) {
        TerminateProcess(pi.hProcess, ERROR_TIMEOUT);
        WaitForSingleObject(pi.hProcess, 1000);
    }
    return rc;
}

struct Local {
    void* p = nullptr;
    ~Local() { if (p) LocalFree(p); }
};
struct TempClient {
    bool created = false;
    ~TempClient() {
        if (!created) return;
        for (int i = 0; i < 10; ++i) {
            if (DeleteFileW(clientPath.value)) return;
            if (i == 9) {
                cleanupError = GetLastError();
                return;
            }
            Sleep(50);
        }
    }
};
DWORD perform(PSID package, const wchar_t* id) {
    stage = L"准备当前用户和测试容器权限";
    DWORD bytes;
    if (!GetTokenInformation(GetCurrentProcessToken(), TokenUser, userData, sizeof(userData), &bytes))
        return GetLastError();
    LPWSTR owner = nullptr, app = nullptr;
    if (!ConvertSidToStringSidW(reinterpret_cast<TOKEN_USER*>(userData)->User.Sid, &owner)) return GetLastError();
    Local userSid{owner};
    if (!ConvertSidToStringSidW(package, &app)) return GetLastError();
    Local appSid{app};
    // Do not grant access to the user's original executable. Make a temporary child copy.
    aclText.add(L"D:P(A;;FA;;;").add(owner).add(L")(A;;FRFX;;;").add(app).add(L")");
    Local fileAcl;
    if (!ConvertStringSecurityDescriptorToSecurityDescriptorW(aclText.value, SDDL_REVISION_1,
                                                              &fileAcl.p, nullptr)) return GetLastError();
    stage = L"准备临时测试进程";
    TempClient child;
    if (!CopyFileW(original, clientPath.value, 1)) return GetLastError();
    child.created = true;
    if (!SetFileAttributesW(clientPath.value, FILE_ATTRIBUTE_NORMAL)) return GetLastError();
    if (!SetFileSecurityW(clientPath.value, DACL_SECURITY_INFORMATION, fileAcl.p)) return GetLastError();
    aclText.len = 0;
    aclText.add(L"D:P(A;;GA;;;").add(owner).add(L")(A;;GA;;;").add(app).add(L")S:(ML;;NW;;;LW)");
    Local rpcAcl;
    if (!ConvertStringSecurityDescriptorToSecurityDescriptorW(aclText.value, SDDL_REVISION_1,
                                                              &rpcAcl.p, nullptr)) return GetLastError();
    Service service;
    DWORD rc = service.start(id, rpcAcl.p);
    if (rc) return rc;
    stage = L"普通桌面进程";
    desktop = attempt(package, id, false);
    if (desktop) return desktop;
    stage = L"非授权进程对照";
    isolation = attempt(package, id, false, true);
    if (isolation) return isolation;
    stage = L"沙盒进程";
    sandbox = attempt(package, id, true);
    return sandbox;
}
Text identifier;
DWORD run() {
    stage = L"读取本地运行环境";
    if (!isSandbox(false)) return invalidToken;
    DWORD n = GetModuleFileNameW(nullptr, original, pathLimit);
    if (!n || n >= pathLimit) return ERROR_INVALID_DATA;
    n = GetTempPathW(pathLimit, temp);
    if (!n || n > 900) return ERROR_INVALID_DATA;
    identifier.number(GetCurrentProcessId()).number(GetTickCount64());
    profile.add(L"Retongue.RpcProbe.").add(identifier.value);
    clientPath.add(temp).add(profile.value).add(L".exe");
    PSID sid = nullptr;
    stage = L"创建临时沙盒";
    HRESULT hr = CreateAppContainerProfile(profile.value, L"Retongue W0", L"Local RPC test", nullptr, 0, &sid);
    if (hr < 0) return static_cast<DWORD>(hr);
    DWORD rc = perform(sid, identifier.value);
    FreeSid(sid);
    hr = DeleteAppContainerProfile(profile.value);
    if (hr < 0) cleanupError = static_cast<DWORD>(hr);
    return rc;
}
const wchar_t* status(DWORD value) {
    if (value == untested) return L"未运行";
    if (!value) return L"往返成功";
    if ((value >> 16) == 1) return L"RPC 绑定失败";
    if ((value >> 16) == 2) return L"身份校验失败";
    if ((value >> 16) == 3) return L"RPC 调用失败";
    if (value == denied) return L"服务端拒绝";
    if (value == badReply) return L"应答校验失败";
    if (value == invalidToken) return L"进程身份校验失败";
    if (value == ERROR_TIMEOUT) return L"等待超时";
    return L"检测未完成";
}
DWORD execute(int argc, LPWSTR* argv) {
    if (argc == 3 && same(argv[1], L"/sandbox")) return client(argv[2], true);
    if (argc == 3 && same(argv[1], L"/desktop")) return client(argv[2], false);
    bool ci = argc == 2 && same(argv[1], L"/ci");
    if (!ci && argc != 1) return ERROR_INVALID_DATA;
    os.dwOSVersionInfoSize = sizeof(os);
    WORD process, native;
    if (RtlGetVersion(reinterpret_cast<OSVERSIONINFOW*>(&os)) != 0 ||
        !IsWow64Process2(GetCurrentProcess(), &process, &native) || native != 0x8664 ||
        os.dwMajorVersion != 10 || (!ci && (os.wProductType != VER_NT_WORKSTATION ||
        (os.dwBuildNumber != 19045 && os.dwBuildNumber < 22000)))) {
        if (!ci) MessageBoxW(nullptr, L"请在 Windows 11 或 Windows 10 22H2 的 x64 电脑上运行。暂不支持 ARM。",
                             L"Retongue  ·  系统不支持", MB_ICONWARNING);
        return 3;
    }
    DWORD rc = run();
    DWORD code = (rc >> 16) >= 1 && (rc >> 16) <= 3 ? rc & 65535 : rc;
    if (!ci) {
        display.add(L"Windows  ").number(os.dwBuildNumber).add(L"   ·   x64   ·   ncalrpc\n")
            .add(L"每组 100 次往返，耗时单位为微秒（μs）\n\n桌面进程    ").add(status(desktop));
        if (!desktop) showStats(timings[0]);
        display.add(L"\n\n沙盒进程    ").add(status(sandbox));
        if (!sandbox) showStats(timings[1]);
        display.add(L"\n\n未授权进程    ").add(isolation == untested ? L"未运行" : isolation ? L"验证失败" : L"已拒绝");
        if (rc) display.add(L"\n出错步骤    ").add(stage).add(L"\n错误代码    ").number(code);
        if (cleanupError) display.add(L"\n临时资源清理失败    ").number(cleanupError);
        display.add(L"\n\n按 Ctrl+C 可复制本窗口结果。\n本次仅检测通信，未安装输入法。");
        MessageBoxW(nullptr, display.value, L"Retongue 0.0.4  ·  W0 本地 RPC 检测", rc || cleanupError ? MB_ICONWARNING : MB_ICONINFORMATION);
    }
#ifndef PROBE_PORTABLE
    else {
        std::printf("build=%lu desktop=%lu sandbox=%lu isolation=%lu error=%lu cleanup=%lu\n",
                    os.dwBuildNumber, desktop, sandbox, isolation, code, cleanupError);
        for (auto s : timings) std::printf("us: first=%lu median=%lu p95=%lu max=%lu\n",
                                           s.first, s.p50, s.p95, s.largest);
    }
#endif
    if (cleanupError) return 4;
    if (!rc) return 0;
    return 1;
}
}
#ifdef PROBE_PORTABLE
extern "C" void entry() {
    int argc = 0;
    LPWSTR* argv = CommandLineToArgvW(GetCommandLineW(), &argc);
    DWORD result = argv ? execute(argc, argv) : ERROR_INVALID_DATA;
    if (argv) LocalFree(argv);
    ExitProcess(result);
}
#else
int wmain(int argc, LPWSTR* argv) { return static_cast<int>(execute(argc,argv)); }
#endif
