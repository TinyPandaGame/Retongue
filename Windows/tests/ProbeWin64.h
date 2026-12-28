// Small x64 Win32 ABI surface for the SDK-free local build of the diagnostic.
// The Windows CI builds and runs both this variant and the Windows SDK variant.
#pragma once
using DWORD = unsigned long;
using BOOL = int;
using WORD = unsigned short;
using BYTE = unsigned char;
using HANDLE = void*;
using PSID = void*;
using LPWSTR = wchar_t*;
using SIZE_T = unsigned long long;
using HRESULT = long;
using PSECURITY_DESCRIPTOR = void*;
using LPPROC_THREAD_ATTRIBUTE_LIST = void*;
struct TOKEN_USER { struct { PSID Sid; DWORD Attributes; } User; };
struct SECURITY_ATTRIBUTES { DWORD nLength; void* lpSecurityDescriptor; BOOL bInheritHandle; };
struct SECURITY_CAPABILITIES { PSID AppContainerSid; void* Capabilities; DWORD CapabilityCount, Reserved; };
struct STARTUPINFOEXW {
    struct { DWORD cb; BYTE unused[100]; } StartupInfo;
    LPPROC_THREAD_ATTRIBUTE_LIST lpAttributeList;
};
struct PROCESS_INFORMATION { HANDLE hProcess, hThread; DWORD dwProcessId, dwThreadId; };
struct OSVERSIONINFOEXW {
    DWORD dwOSVersionInfoSize, dwMajorVersion, dwMinorVersion, dwBuildNumber, dwPlatformId;
    wchar_t szCSDVersion[128];
    WORD wServicePackMajor, wServicePackMinor, wSuiteMask;
    BYTE wProductType, wReserved;
};
#define IMPORT extern "C" __declspec(dllimport)
#define GetCurrentProcessToken() ((HANDLE)-4)
#define INVALID_HANDLE_VALUE ((HANDLE)-1)
constexpr DWORD TokenUser=1, TokenIsAppContainer=29, SDDL_REVISION_1=1, DACL_SECURITY_INFORMATION=4;
constexpr DWORD PIPE_ACCESS_DUPLEX=3, FILE_FLAG_FIRST_PIPE_INSTANCE=0x80000, PIPE_TYPE_MESSAGE=4,
                PIPE_READMODE_MESSAGE=2, PIPE_REJECT_REMOTE_CLIENTS=8;
constexpr DWORD FILE_READ_DATA=1, FILE_WRITE_DATA=2, SYNCHRONIZE=0x100000, OPEN_EXISTING=3,
                SECURITY_SQOS_PRESENT=0x100000, SECURITY_IDENTIFICATION=0x10000;
constexpr DWORD PROC_THREAD_ATTRIBUTE_SECURITY_CAPABILITIES=0x20009, EXTENDED_STARTUPINFO_PRESENT=0x80000,
                WAIT_TIMEOUT=258, WAIT_OBJECT_0=0, ERROR_TIMEOUT=1460, ERROR_INVALID_DATA=13,
                MB_ICONINFORMATION=64, MB_ICONWARNING=48, VER_NT_WORKSTATION=1;
IMPORT DWORD GetLastError();
IMPORT void ExitProcess(DWORD);
IMPORT BOOL CloseHandle(HANDLE);
IMPORT void* LocalFree(void*);
IMPORT DWORD GetCurrentProcessId();
IMPORT unsigned long long GetTickCount64();
IMPORT void Sleep(DWORD);
IMPORT LPWSTR GetCommandLineW();
IMPORT LPWSTR* CommandLineToArgvW(const wchar_t*,int*);
IMPORT DWORD GetModuleFileNameW(HANDLE,LPWSTR,DWORD);
IMPORT DWORD GetTempPathW(DWORD,LPWSTR);
IMPORT BOOL CopyFileW(const wchar_t*,const wchar_t*,BOOL);
IMPORT BOOL DeleteFileW(const wchar_t*);
constexpr DWORD FILE_ATTRIBUTE_NORMAL = 0x80;
IMPORT BOOL SetFileAttributesW(const wchar_t*,DWORD);
IMPORT BOOL SetFileSecurityW(const wchar_t*,DWORD,void*);
IMPORT BOOL GetTokenInformation(HANDLE,DWORD,void*,DWORD,DWORD*);
IMPORT BOOL ConvertSidToStringSidW(PSID,LPWSTR*);
IMPORT BOOL ConvertStringSecurityDescriptorToSecurityDescriptorW(const wchar_t*,DWORD,void**,DWORD*);
IMPORT HRESULT CreateAppContainerProfile(const wchar_t*,const wchar_t*,const wchar_t*,void*,DWORD,PSID*);
IMPORT HRESULT DeleteAppContainerProfile(const wchar_t*);
IMPORT void* FreeSid(PSID);
IMPORT BOOL InitializeProcThreadAttributeList(void*,DWORD,DWORD,SIZE_T*);
IMPORT BOOL UpdateProcThreadAttribute(void*,DWORD,SIZE_T,void*,SIZE_T,void*,SIZE_T*);
IMPORT void DeleteProcThreadAttributeList(void*);
IMPORT BOOL CreateProcessW(const wchar_t*,LPWSTR,void*,void*,BOOL,DWORD,void*,const wchar_t*,void*,PROCESS_INFORMATION*);
IMPORT DWORD WaitForSingleObject(HANDLE,DWORD);
IMPORT BOOL GetExitCodeProcess(HANDLE,DWORD*);
IMPORT BOOL TerminateProcess(HANDLE,DWORD);
IMPORT HANDLE CreateNamedPipeW(const wchar_t*,DWORD,DWORD,DWORD,DWORD,DWORD,DWORD,SECURITY_ATTRIBUTES*);
IMPORT HANDLE CreateFileW(const wchar_t*,DWORD,DWORD,void*,DWORD,DWORD,HANDLE);
IMPORT BOOL PeekNamedPipe(HANDLE,void*,DWORD,DWORD*,DWORD*,DWORD*);
IMPORT BOOL GetNamedPipeClientProcessId(HANDLE,DWORD*);
IMPORT BOOL ReadFile(HANDLE,void*,DWORD,DWORD*,void*);
IMPORT BOOL WriteFile(HANDLE,const void*,DWORD,DWORD*,void*);
IMPORT int MessageBoxW(HANDLE,const wchar_t*,const wchar_t*,unsigned);
IMPORT BOOL IsWow64Process2(HANDLE,WORD*,WORD*);
#define GetCurrentProcess() ((HANDLE)-1)
